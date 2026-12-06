#!/bin/bash
#
# setup-builder.sh - prepare the Kayra package builder account and directories.
#
# The package service runs as root and builds source packages as an
# unprivileged system user because xbps-src refuses to run as root. This
# helper is idempotent and is called by the service run script before the
# job socket starts:
#   * create the kayra-builder group and system user when missing
#   * add the builder to the xbuilder group used by xbps-uchroot
#   * create the build home, source tree, hostdir and masterdir
#   * move an existing source tree/build directory to kayra-builder ownership
#   * keep the local staging repository, cache and job log root owned
#   * enable restricted packages in the xbps-src configuration
#   * mark the source tree as a safe git directory for the builder
#
# The helper never clones void-packages and never starts a build. Those are
# package service jobs (source-init/source-refresh/pkg).
#
# Used commands: getent, groupadd, useradd, usermod, id, tr, install, chown,
#                chmod, stat, grep, printf, runuser, git, command, logger
#

set -uo pipefail

export LC_ALL=C.UTF-8
PATH=/usr/bin:/usr/sbin:/bin:/sbin
umask 027

BUILDER_USER=${BUILDER_USER:-kayra-builder}
BUILDER_GROUP=${BUILDER_GROUP:-kayra-builder}
XBPS_BUILDER_GROUP=${XBPS_BUILDER_GROUP:-xbuilder}
BUILD_HOME=${BUILD_HOME:-/var/lib/kayra-builder}
PACKAGES_DIR=${PACKAGES_DIR:-/var/spool/void-packages}
XBPS_HOSTDIR=${XBPS_HOSTDIR:-/var/lib/kayra/xbps/hostdir}
XBPS_MASTERDIR=${XBPS_MASTERDIR:-/var/lib/kayra/xbps/masterdir-x86_64}
STAGING_REPO=${STAGING_REPO:-/var/lib/kayra/xbps/repo}
CACHE_DIR=${CACHE_DIR:-/var/cache/kayra}
JOB_LOG_DIR=${JOB_LOG_DIR:-/var/log/kayra-package-services/jobs}
ADMIN_GROUP=${ADMIN_GROUP:-kayra-admin}
NOLOGIN=$(command -v nologin 2>/dev/null || echo /usr/sbin/nologin)

log_msg() {
    logger -t kayra-package-services -p "user.$1" -- "$2" 2>/dev/null || true
}

die() {
    log_msg err "$1"
    printf 'setup-builder: %s\n' "$1" >&2
    exit 1
}

# The administrator group is the socket authorization boundary.
if ! getent group "$ADMIN_GROUP" >/dev/null 2>&1; then
    groupadd -r "$ADMIN_GROUP" 2>/dev/null ||
        getent group "$ADMIN_GROUP" >/dev/null 2>&1 ||
        die "cannot create group: $ADMIN_GROUP"
fi

if ! getent group "$BUILDER_GROUP" >/dev/null 2>&1; then
    groupadd -r "$BUILDER_GROUP" 2>/dev/null ||
        getent group "$BUILDER_GROUP" >/dev/null 2>&1 ||
        die "cannot create group: $BUILDER_GROUP"
fi

if ! getent passwd "$BUILDER_USER" >/dev/null 2>&1; then
    useradd -r -g "$BUILDER_GROUP" -d "$BUILD_HOME" -s "$NOLOGIN" \
        -c "Kayra package builder" "$BUILDER_USER" 2>/dev/null ||
        getent passwd "$BUILDER_USER" >/dev/null 2>&1 ||
        die "cannot create user: $BUILDER_USER"
fi

# xbps-uchroot is setuid root and restricted to the xbuilder group. A source
# build run as the builder needs this group for chroot-based builds.
if ! getent group "$XBPS_BUILDER_GROUP" >/dev/null 2>&1; then
    groupadd -r "$XBPS_BUILDER_GROUP" 2>/dev/null ||
        getent group "$XBPS_BUILDER_GROUP" >/dev/null 2>&1 ||
        die "cannot create group: $XBPS_BUILDER_GROUP"
fi

if ! grep -qxF "$XBPS_BUILDER_GROUP" <<<"$(id -Gn "$BUILDER_USER" 2>/dev/null | tr ' ' '\n')"; then
    usermod -aG "$XBPS_BUILDER_GROUP" "$BUILDER_USER" ||
        die "cannot add $BUILDER_USER to group: $XBPS_BUILDER_GROUP"
fi

install -d -m 0700 -o "$BUILDER_USER" -g "$BUILDER_GROUP" "$BUILD_HOME" ||
    die "cannot create build home: $BUILD_HOME"

# One-time ownership migration for a tree created by the old user-side
# scripts. The source tree is service-managed, so the builder must own it.
migrate_owner() {  # migrate_owner <path>
    local path=$1 owner

    install -d -m 0750 -o "$BUILDER_USER" -g "$BUILDER_GROUP" "$path" ||
        die "cannot create directory: $path"

    owner=$(stat -c '%U' "$path" 2>/dev/null || true)
    if [[ "$owner" != "$BUILDER_USER" ]]; then
        chown -R "$BUILDER_USER:$BUILDER_GROUP" "$path" ||
            die "cannot change ownership: $path"
    fi
}

migrate_owner "$PACKAGES_DIR"
migrate_owner "$XBPS_HOSTDIR"
migrate_owner "$XBPS_MASTERDIR"

install -d -m 0755 -o root -g root "$STAGING_REPO" ||
    die "cannot create staging repository: $STAGING_REPO"
install -d -m 0755 -o root -g root "$CACHE_DIR" ||
    die "cannot create cache directory: $CACHE_DIR"
install -d -m 0750 -o root -g "$ADMIN_GROUP" "$JOB_LOG_DIR" ||
    die "cannot create job log directory: $JOB_LOG_DIR"

# Keep the builder source tree readable only by the service account and root.
chmod 0750 "$PACKAGES_DIR" "$XBPS_HOSTDIR" "$XBPS_MASTERDIR" 2>/dev/null || true

# Restricted packages are built from source. The option belongs to the xbps-src
# configuration, not to a user's shell environment.
if [[ -f "$PACKAGES_DIR/xbps-src" ]]; then
    if ! grep -qxF 'XBPS_ALLOW_RESTRICTED=yes' "$PACKAGES_DIR/etc/conf" 2>/dev/null; then
        printf '%s\n' 'XBPS_ALLOW_RESTRICTED=yes' >>"$PACKAGES_DIR/etc/conf" ||
            die "cannot update xbps-src configuration"
    fi
    chown root:"$BUILDER_GROUP" "$PACKAGES_DIR/etc/conf" 2>/dev/null || true
    chmod 0644 "$PACKAGES_DIR/etc/conf" 2>/dev/null || true
fi

# A git repository owned by the builder can otherwise be rejected as an
# unsafe directory when it is used through runuser.
runuser -u "$BUILDER_USER" -- env HOME="$BUILD_HOME" \
    git config --global --add safe.directory "$PACKAGES_DIR" \
    >/dev/null 2>&1 || true

log_msg info "Package builder ready: $BUILDER_USER"
exit 0
