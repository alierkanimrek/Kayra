#!/usr/bin/env bash
#
# kayra-xbps-build.sh - build Kayra xbps packages with the shared build tree.
#
# The packages and their source archives are declared in PKGS and SOURCES
# below. To add a package:
#   1. create packaging/xbps/<pkg>/template
#   2. add <pkg> to PKGS
#   3. map <pkg> to its repository-relative source archive in SOURCES
#   4. keep the source archive base name equal to the template distfiles name
#
# A version bump only changes version/checksum in the template.
#
# kayra-base is special: its source archive is generated from the
# kayra-os/rootfs subtree of the current git HEAD. Its template checksum must
# be updated when that subtree changes.
#
# Repository coordinates (owner/repo, branch, raw URL) live in
# packaging/kayra-repo.conf. When templates are copied into the xbps-src tree,
# their homepage and distfiles lines are rendered from that file, so a
# repository move only changes one configuration file.
#
# Usage:
#   sudo utils/kayra-xbps-build.sh            # build
#   sudo utils/kayra-xbps-build.sh --upload   # build and upload to the release
#
# The build runs as BUILDER_USER because xbps-src refuses to run as root.
# The upload runs gh as the user that invoked sudo.
#
# Used commands: install, runuser, sed, awk, sha256sum, find, getent, mktemp,
#                chown, chmod, git, rm, stat, grep, sort, tr, gh
#
set -euo pipefail
export LC_ALL=C.UTF-8

REPO_ROOT=$(cd -- "$(dirname -- "$0")/.." && pwd -P)
REPO_OWNER=$(stat -c '%U' "$REPO_ROOT")
TEMPLATE_DIR=$REPO_ROOT/packaging/xbps
REPO_CONFIG=${KAYRA_REPO_CONFIG:-$REPO_ROOT/packaging/kayra-repo.conf}

if [[ -r $REPO_CONFIG ]]; then
	# shellcheck disable=SC1090,SC1091 # path is configurable via KAYRA_REPO_CONFIG.
	. "$REPO_CONFIG"
fi

REPO_SLUG=${KAYRA_REPO_SLUG:-${REPO_SLUG:-alierkanimrek/Kayra}}
REPO_BRANCH=${KAYRA_REPO_BRANCH:-master}
REPO_URL=${KAYRA_REPO_URL:-https://github.com/$REPO_SLUG}
REPO_RAW=${KAYRA_REPO_RAW:-https://raw.githubusercontent.com/$REPO_SLUG/$REPO_BRANCH}
PACKAGE_REPO_URL=${KAYRA_PACKAGE_REPO_URL:-https://repo.kayraos.org/current}

PACKAGES_DIR=${PACKAGES_DIR:-/var/spool/void-packages}
XBPS_HOSTDIR=${XBPS_HOSTDIR:-/var/lib/kayra/xbps/hostdir}
XBPS_MASTERDIR=${XBPS_MASTERDIR:-/var/lib/kayra/xbps/masterdir-x86_64}
BUILDER_USER=${BUILDER_USER:-kayra-builder}
BUILDER_HOME=${BUILDER_HOME:-/var/lib/kayra-builder}
LOCAL_REPO=$XBPS_HOSTDIR/binpkgs/kayra
RELEASE_TAG=${RELEASE_TAG:-kayra-packages}

PKGS=(
	kayra-base
	kayra-gtk-theme
	kayra-gtk-theme-light
	kayra-artwork
	kayra-nerd-font
	kayra-repo
	kayra-desktop
)

declare -A SOURCES=(
	[kayra-gtk-theme]=assets/themes/kayra-gtk-theme.zip
	[kayra-gtk-theme-light]=assets/themes/kayra-gtk-theme-light.zip
	[kayra-artwork]=assets/kayra-artwork.tar.gz
	[kayra-nerd-font]=assets/fonts/NerdFontsSymbolsOnly.tar.xz
)

usage() {
	cat <<-EOF
	usage: ${0##*/} [--upload]

	  --upload   upload the built packages to the GitHub release
	             '${RELEASE_TAG}' as the invoking user (needs gh auth)
	EOF
}

UPLOAD=0
case ${1:-} in
"") ;;
--upload) UPLOAD=1 ;;
-h | --help)
	usage
	exit 0
	;;
*)
	usage >&2
	exit 1
	;;
esac

((EUID == 0)) || {
	echo "run as root: sudo $0" >&2
	exit 1
}

[[ -x $PACKAGES_DIR/xbps-src ]] || {
	echo "missing $PACKAGES_DIR/xbps-src" >&2
	exit 1
}
[[ -f $XBPS_MASTERDIR/.xbps_chroot_init ]] || {
	echo "build masterdir is not bootstrapped: $XBPS_MASTERDIR" >&2
	exit 1
}

if ((UPLOAD)); then
	owner=${SUDO_USER:-}
	[[ -n $owner && $owner != root ]] || {
		echo "--upload must be run through sudo from a user account" >&2
		exit 1
	}
	owner_home=$(getent passwd "$owner" | cut -d: -f6)
	[[ -n $owner_home ]] || {
		echo "cannot resolve home directory for $owner" >&2
		exit 1
	}
	if ! runuser -u "$owner" -- env HOME="$owner_home" \
		PATH=/usr/bin:/bin:/usr/local/sbin:/usr/sbin:/sbin \
		sh -c 'command -v gh >/dev/null 2>&1'; then
		echo "gh is not installed for $owner: install github-cli and run 'gh auth login'" >&2
		exit 1
	fi
fi

# Print the dependency list of the kayra-desktop meta package. packages.txt
# is the single source of truth; kayra-base is always required.
desktop_depends() {
	{
		printf '%s\n' kayra-base kayra-repo
		grep -vE '^[[:space:]]*(#|$)' "$REPO_ROOT/kayra-os/packages.txt"
	} | sed 's/^[[:space:]]*//; s/[[:space:]]*$//' |
		grep -vE '^$|^kayra-desktop$' |
		LC_ALL=C sort -u | tr '\n' ' ' | sed 's/ $//'
}

for pkg in "${PKGS[@]}"; do
	template=$TEMPLATE_DIR/$pkg/template
	[[ -f $template ]] || {
		echo "missing template: $template" >&2
		exit 1
	}

	version=$(sed -n 's/^version=//p' "$template" | head -n1)
	[[ -n $version ]] || {
		echo "no version in $template" >&2
		exit 1
	}

	if [[ $pkg == kayra-desktop ]]; then
		echo "==> preparing $pkg $version"
		install -d -o "$BUILDER_USER" -g "$BUILDER_USER" -m 0755 \
			"$PACKAGES_DIR/srcpkgs/$pkg"
		deps=$(desktop_depends)
		sed -e "s|^homepage=.*|homepage=\"$REPO_URL\"|" \
			-e "s|^depends=.*|depends=\"$deps\"|" \
			"$template" >"$PACKAGES_DIR/srcpkgs/$pkg/template"
		chown "$BUILDER_USER:$BUILDER_USER" \
			"$PACKAGES_DIR/srcpkgs/$pkg/template"
		chmod 0644 "$PACKAGES_DIR/srcpkgs/$pkg/template"
		continue
	fi

	if [[ $pkg == kayra-repo ]]; then
		echo "==> preparing $pkg $version"
		install -d -o "$BUILDER_USER" -g "$BUILDER_USER" -m 0755 \
			"$PACKAGES_DIR/srcpkgs/$pkg"
		sed -e "s|^homepage=.*|homepage=\"$REPO_URL\"|" \
			"$template" >"$PACKAGES_DIR/srcpkgs/$pkg/template"
		chown "$BUILDER_USER:$BUILDER_USER" \
			"$PACKAGES_DIR/srcpkgs/$pkg/template"
		chmod 0644 "$PACKAGES_DIR/srcpkgs/$pkg/template"
		install -d -o "$BUILDER_USER" -g "$BUILDER_USER" -m 0755 \
			"$PACKAGES_DIR/srcpkgs/$pkg/files"
		cp -a "$TEMPLATE_DIR/$pkg/files/." \
			"$PACKAGES_DIR/srcpkgs/$pkg/files/"
		sed -i "s|^repository=.*|repository=$PACKAGE_REPO_URL|" \
			"$PACKAGES_DIR/srcpkgs/$pkg/files/10-kayra.conf"
		chown -R "$BUILDER_USER:$BUILDER_USER" \
			"$PACKAGES_DIR/srcpkgs/$pkg/files"
		continue
	fi

	distfile=$(sed -n 's/^distfiles="\(.*\)"$/\1/p' "$template" |
		awk '{print $NF}')
	distfile=${distfile##*/}
	[[ -n $distfile ]] || {
		echo "no distfiles in $template" >&2
		exit 1
	}

	base_tmp=
	base_checksum=
	if [[ $pkg == kayra-base ]]; then
		source_rel=
		base_tmp=$(mktemp -d "${TMPDIR:-/tmp}/kayra-base-src.XXXXXX")
		source_file=$base_tmp/$distfile
		base_ref=HEAD
		if [[ -n $(git -c safe.directory="$REPO_ROOT" -C "$REPO_ROOT" \
			status --porcelain -- kayra-os/rootfs) ]]; then
			# Include uncommitted rootfs changes without creating objects as
			# root in the developer's repository.
			base_ref=$(runuser -u "$REPO_OWNER" -- git \
				-c safe.directory="$REPO_ROOT" -C "$REPO_ROOT" \
				stash create 2>/dev/null || true)
			[[ -n $base_ref ]] || base_ref=HEAD
		fi
		base_tree=$(git -c safe.directory="$REPO_ROOT" -C "$REPO_ROOT" \
			rev-parse "$base_ref^{tree}" 2>/dev/null || echo HEAD)
		git -c safe.directory="$REPO_ROOT" -C "$REPO_ROOT" archive \
			--format=tar.gz --mtime='2026-12-13 00:00:00 UTC' \
			--prefix="Kayra-$version/" "$base_tree" kayra-os/rootfs \
			-o "$source_file" || {
			rm -rf "$base_tmp"
			echo "cannot generate kayra-base source archive" >&2
			exit 1
		}
		base_checksum=$(sha256sum "$source_file" | awk '{print $1}')
	else
		source_rel=${SOURCES[$pkg]:-}
		[[ -n $source_rel ]] || {
			echo "no source mapping for $pkg" >&2
			exit 1
		}
		source_file=$REPO_ROOT/$source_rel
	fi
	[[ -f $source_file ]] || {
		echo "missing source archive: $source_file" >&2
		exit 1
	}
	[[ ${source_file##*/} == "$distfile" ]] || {
		echo "$pkg: source name '${source_file##*/}' does not match distfile '$distfile'" >&2
		exit 1
	}

	checksum=$(sed -n 's/^checksum=//p' "$template" | head -n1)
	if [[ $pkg != kayra-base && -n $checksum && $checksum != *" "* ]]; then
		actual=$(sha256sum "$source_file" | awk '{print $1}')
		[[ $actual == "$checksum" ]] || {
			echo "$pkg: checksum mismatch" >&2
			echo "  template: $checksum" >&2
			echo "  source  : $actual" >&2
			exit 1
		}
	fi

	echo "==> preparing $pkg $version"
	install -d -o "$BUILDER_USER" -g "$BUILDER_USER" -m 0755 \
		"$PACKAGES_DIR/srcpkgs/$pkg"
	# Render the repository URLs from the central configuration. The source
	# archive is seeded under its template distfile name, so only the base
	# URL changes here.
	sed_args=(-e "s|^homepage=.*|homepage=\"$REPO_URL\"|")
	if [[ $pkg == kayra-base ]]; then
		distfiles_url="$REPO_URL/releases/download/v$version/$distfile"
		sed_args+=(-e "s|^checksum=.*|checksum=$base_checksum|")
	else
		distfiles_url="$REPO_RAW/$source_rel"
	fi
	sed_args+=(-e "s|^distfiles=.*|distfiles=\"$distfiles_url\"|")
	sed "${sed_args[@]}" "$template" >"$PACKAGES_DIR/srcpkgs/$pkg/template"
	chown "$BUILDER_USER:$BUILDER_USER" \
		"$PACKAGES_DIR/srcpkgs/$pkg/template"
	chmod 0644 "$PACKAGES_DIR/srcpkgs/$pkg/template"

	for script in INSTALL REMOVE; do
		[[ -f $TEMPLATE_DIR/$pkg/$script ]] || continue
		install -o "$BUILDER_USER" -g "$BUILDER_USER" -m 0755 \
			"$TEMPLATE_DIR/$pkg/$script" "$PACKAGES_DIR/srcpkgs/$pkg/$script"
	done

	install -d -o "$BUILDER_USER" -g "$BUILDER_USER" -m 0750 \
		"$XBPS_HOSTDIR/sources/$pkg-$version"
	install -o "$BUILDER_USER" -g "$BUILDER_USER" -m 0644 \
		"$source_file" "$XBPS_HOSTDIR/sources/$pkg-$version/$distfile"
	[[ -z $base_tmp ]] || rm -rf "$base_tmp"
done

echo "==> building ${PKGS[*]}"
for pkg in "${PKGS[@]}"; do
	echo "--> $pkg"
	xbps_args=(-H "$XBPS_HOSTDIR" -m "$XBPS_MASTERDIR" -r kayra -j"$(nproc)")
	if [[ $pkg == kayra-base || $pkg == kayra-desktop || $pkg == kayra-repo ]]; then
		# The base package installs scripts and data; the desktop package is
		# a meta package. Their runtime dependencies do not need to be built
		# inside the masterdir for packaging.
		# dependencies are already part of the target system and do not need
		# to be built inside the masterdir for packaging.
		xbps_args+=(-I)
	fi
	runuser -u "$BUILDER_USER" -- env HOME="$BUILDER_HOME" \
		"$PACKAGES_DIR/xbps-src" "${xbps_args[@]}" pkg "$pkg"
done

echo
echo "==> built packages"
for pkg in "${PKGS[@]}"; do
	if ! compgen -G "$LOCAL_REPO/$pkg-[0-9]*.xbps" >/dev/null; then
		echo "no package produced for $pkg" >&2
		exit 1
	fi
	find "$LOCAL_REPO" -maxdepth 1 -type f \
		-name "$pkg-[0-9]*.xbps" -printf '  %p\n' | sort
done

"$REPO_ROOT/utils/kayra-check-desktop-depends.sh" || exit 1

if ((UPLOAD)); then
	files=()
	for pkg in "${PKGS[@]}"; do
		while IFS= read -r file; do
			files+=("$file")
		done < <(find "$LOCAL_REPO" -maxdepth 1 -type f \
			-name "$pkg-[0-9]*.xbps" -print)
	done
	((${#files[@]} > 0)) || {
		echo "no built packages to upload" >&2
		exit 1
	}

	# The build tree is private to the builder user. Copy the packages to a
	# root-owned, world-readable staging directory so the invoking user can
	# read them for the upload.
	upload_dir=$(mktemp -d "${TMPDIR:-/tmp}/kayra-xbps-upload.XXXXXX")
	trap 'rm -rf "$upload_dir"' EXIT
	chmod 0755 "$upload_dir"
	install -m 0644 "${files[@]}" "$upload_dir"/
	upload_files=()
	for file in "${files[@]}"; do
		upload_files+=("$upload_dir/${file##*/}")
	done
	files=("${upload_files[@]}")

	echo "==> uploading to $RELEASE_TAG"
	if ! runuser -u "$owner" -- env HOME="$owner_home" \
		PATH=/usr/bin:/bin:/usr/local/sbin:/usr/sbin:/sbin \
		gh release view "$RELEASE_TAG" --repo "$REPO_SLUG" >/dev/null 2>&1; then
		runuser -u "$owner" -- env HOME="$owner_home" \
			PATH=/usr/bin:/bin:/usr/local/sbin:/usr/sbin:/sbin \
			gh release create "$RELEASE_TAG" --repo "$REPO_SLUG" \
			--title "Kayra packages" \
			--notes "Kayra OS binary packages"
	fi
	runuser -u "$owner" -- env HOME="$owner_home" \
		PATH=/usr/bin:/bin:/usr/local/sbin:/usr/sbin:/sbin \
		gh release upload "$RELEASE_TAG" "${files[@]}" \
		--repo "$REPO_SLUG" --clobber
fi
