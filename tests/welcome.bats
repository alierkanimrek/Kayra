#!/usr/bin/env bats
#
# Unit tests for the first-login welcome guide.

setup() {
    REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
    ROOTFS="$REPO_ROOT/kayra-os/rootfs"
}

@test "welcome desktop entry launches the guide from the application menu" {
    desktop="$ROOTFS/usr/share/applications/kayra-welcome.desktop"

    [ -f "$desktop" ]
    grep -qx 'Type=Application' "$desktop"
    grep -qx 'Exec=/usr/bin/kayra-welcome.gjs' "$desktop"
    grep -qx 'Icon=kayra' "$desktop"
    grep -qx 'Name\[tr\]=Kayra Hoş Geldiniz' "$desktop"
    grep -qx 'Terminal=false' "$desktop"
}

@test "welcome guide is started once on the first login" {
    marker="$ROOTFS/etc/skel/.config/kayra/.welcome"
    autostart="$ROOTFS/etc/skel/.config/kayra/autostart.list"

    [ -f "$marker" ]
    [ ! -s "$marker" ]
    grep -qx '/usr/bin/kayra-welcome.gjs --first-login' "$autostart"
}

@test "welcome guide is executable and documents its dependencies" {
    app="$ROOTFS/usr/bin/kayra-welcome.gjs"

    [ -x "$app" ]
    head -n1 "$app" | grep -q '^#!/usr/bin/env -S gjs -m$'
    grep -q '^// Used libraries:' "$app"
    grep -q '^// Used commands:' "$app"
}

@test "welcome guide keeps default shortcuts embedded instead of reading them" {
    app="$ROOTFS/usr/bin/kayra-welcome.gjs"

    grep -q 'const SHORTCUTS = {' "$app"
    grep -q "APP_MENU: 'Super+D'" "$app"
    ! grep -q '/usr/lib/kayra/keybindings.sh' "$app"
    ! grep -q 'keybindings-catalog.json' "$app"
    ! grep -q 'keybindings.json' "$app"
}

@test "welcome translations exist in English and Turkish" {
    for lang in en tr; do
        file="$ROOTFS/usr/share/kayra/lang/$lang.sh"
        grep -q 'declare -A i18n_WELCOME=(' "$file"
        grep -q '\[SEARCH_BOX_TEXT\]=' "$file"
        grep -q '\[ACTIONS_3\]=' "$file"
        grep -q '\[NAV_TOOLS\]=' "$file"
    done
}

@test "welcome page has no terminal command examples" {
    app="$ROOTFS/usr/bin/kayra-welcome.gjs"
    lang="$ROOTFS/usr/share/kayra/lang/tr.sh"

    ! grep -q 'Tıklayarak' "$lang"
    ! grep -q 'Exec=' "$lang"
    ! grep -q 'kayra-welcome.gjs --' "$lang"
    grep -q 'Kayra; sade, anlaşılır, hızlı ve kullanıcıyı merkeze alan' "$lang"
}
