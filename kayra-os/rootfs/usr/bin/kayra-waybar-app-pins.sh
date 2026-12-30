#!/usr/bin/env bash
#
# kayra-waybar-app-pins.sh - Pinned application icons for the Waybar "group/app-pins".
#
# The bar exposes a fixed set of slots (image#app-pin-N modules defined in
# ~/.config/waybar/app-pins.conf). Each slot runs this script with its own slot
# index, so this single script serves every slot:
#
#   menu        Fuzzel picker with the installed applications; the chosen
#               application is appended to the state file (adds a pin).
#   command     Fuzzel prompt; the typed shell command is appended to the state
#               file as a "cmd:" pin and shown with a fixed terminal icon.
#               Command pins always run inside a terminal (see TERMINAL) using
#               the user's interactive shell (bash -ic), so PATH and aliases
#               from ~/.bashrc apply; a TUI like "htop" or "opencode" does not
#               need to name a terminal.
#   manage      Fuzzel submenu opened from the system menu: add an application,
#               add a command, or list pinned applications.
#   list        Fuzzel picker with the pinned applications and commands;
#               selecting an entry asks for confirmation and removes it.
#   icon N      Print the icon file path and the tooltip of slot N. The image
#               module shows the icon; for an empty slot a non-existent path is
#               printed so the module hides it. The tooltip also carries the
#               current shortcut of the slot.
#   launch N    Launch the application (action pin) stored in slot N, or run
#               the command (cmd: pin) inside a terminal. The fixed shortcuts
#               in the Sway config map Super+Ctrl+1..9 to slots 0..8 and
#               Super+Ctrl+0 to slot 9.
#   remove N    Fuzzel menu with a single "Remove" entry that unpins slot N.
#
# Adding or removing a pin only rewrites the state file, then sends
# SIGRTMIN+5 to Waybar so the image slots redraw (no config reload).
#
# State file (one pin per line, line order = slot order):
#   ~/.config/kayra/app-pins.list
#   * An absolute .desktop path is an application pin.
#   * A line beginning with "cmd:" is a shell command pin.
#
# Slot management (adding slot modules) is a different script:
#   kayra-waybar-app-pins-slot.sh
#
# Commands used: awk, find, sort, cut, sed, head, grep, printf, mktemp, pkill, swaymsg,
#   setsid, fuzzel, gio, jq.
#
# Usage: kayra-waybar-app-pins.sh {menu|command|manage|list|icon N|launch N|remove N}
#

set -uo pipefail
export LC_ALL=C.UTF-8

SCRIPT_DIR="$(cd -- "$(dirname -- "$0")" && pwd)"

source /usr/lib/kayra/klog.sh
source /usr/lib/kayra/settings-conf.sh
source /usr/lib/kayra/i18n.sh
declare -n MSG=i18n_APP_PINS
source /usr/lib/kayra/notify.sh
source /usr/lib/kayra/keybindings.sh
source /usr/lib/kayra/kayra-lib.sh

STATE="$HOME/.config/kayra/app-pins.list"
INCLUDE="$HOME/.config/waybar/app-pins.conf"

# Real-time signal number; must match "signal" in app-pins.conf (SIGRTMIN + 5).
SIGNAL=5

# Icon file used for pins whose value is a shell command (state line "cmd:...").
CMD_ICON_NAME="terminal-app"

# Symbols Nerd Font Mono (MDI) icons for the management menus.
ICON_PIN=$(printf '%b' '\U000F0403')  # md-pin
ICON_ADD=$(printf '%b' '\U000F0415')  # md-plus_box
ICON_CMD=$(printf '%b' '\U000F018D')  # md-console
ICON_LIST=$(printf '%b' '\U000F0129') # md-format_list_bulleted

# Terminal command prefix used to run command pins (they always open in a
# terminal). Read from settings.conf (key "terminal"), e.g. "alacritty -e";
# falls back to "alacritty -e".
TERMINAL="$(conf_get terminal | head -n1)"
[ -n "$TERMINAL" ] || TERMINAL="alacritty -e"

# Temporary file used by the add menu (removed on exit).
TMP_DATA=""
cleanup() { [ -n "$TMP_DATA" ] && rm -f "$TMP_DATA"; }
trap cleanup EXIT

# --- Helpers -------------------------------------------------------------

# locale_score <locale>
# Rank a .desktop key locale suffix against the interface language. A key
# without a suffix (default) scores 0, the exact language scores highest, and
# a language-country/modifier variant still counts as a match.
locale_score_awk='
    function locale_score(loc) {
        if (loc == "") return 0
        if (lang == "") return -1
        if (loc == lang) return 3
        if (index(loc, lang "_") == 1) return 2
        if (index(loc, lang "@") == 1) return 1
        return -1
    }
'

# desktop_field <file> <key>
# Print the best value of <key> inside the [Desktop Entry] group of a .desktop
# file: the localized <key>[<lang>] variant when present, else <key>.
desktop_field() {
    awk -v key="$2" -v lang="$I18N_LANG_CODE" "$locale_score_awk"'
        BEGIN { best = -1 }
        /^\[/ { in_de = ($0 == "[Desktop Entry]"); next }
        !in_de { next }
        {
            eq = index($0, "=")
            if (eq == 0) next
            k = substr($0, 1, eq - 1)
            loc = ""
            if (substr(k, length(k)) == "]") {
                b = index(k, "[")
                if (b > 0) {
                    loc = substr(k, b + 1, length(k) - b - 1)
                    k = substr(k, 1, b - 1)
                }
            }
            if (k != key) next
            s = locale_score(loc)
            if (s > best) { best = s; value = substr($0, eq + 1) }
        }
        END { print value }
    ' "$1"
}

# resolve_icon <name-or-path>
# Turn an icon theme name (or an absolute path) into an image file path.
resolve_icon() {
    local name="$1" hit
    [ -n "$name" ] || return 0
    case "$name" in
        /*) [ -f "$name" ] && { printf '%s\n' "$name"; return 0; } ;;
    esac
    # Prefer a large or scalable icon.
    hit=$(find /usr/share/icons /usr/share/pixmaps "$HOME/.local/share/icons" \
              -type f \( -name "$name.png" -o -name "$name.svg" -o -name "$name.xpm" \) \
              2>/dev/null | grep -E '/(scalable|256x256|192x192|128x128|96x96|64x64|48x48)/' | head -n1)
    [ -n "$hit" ] || hit=$(find /usr/share/icons /usr/share/pixmaps "$HOME/.local/share/icons" \
              -type f \( -name "$name.png" -o -name "$name.svg" -o -name "$name.xpm" \) \
              2>/dev/null | head -n1)
    printf '%s\n' "$hit"
}

# list_desktops
# Print every visible application as "name<TAB>icon<TAB>desktop_path".
# Directories are scanned in XDG order; the first entry for an id wins.
list_desktops() {
    local dirs
    local -a files xdg_dirs
    # Split XDG_DATA_DIRS on ':' without word splitting, so paths with spaces survive.
    IFS=: read -ra xdg_dirs <<<"${XDG_DATA_DIRS:-/usr/local/share:/usr/share}"
    mapfile -t dirs < <(printf '%s/applications\n' "$HOME/.local/share" "${xdg_dirs[@]}")
    mapfile -t files < <(find "${dirs[@]}" -maxdepth 1 \( -type f -o -type l \) -name '*.desktop' 2>/dev/null)
    [ "${#files[@]}" -gt 0 ] || return 0
    awk -v lang="$I18N_LANG_CODE" "$locale_score_awk"'
        function flush() {
            if (have_de && name != "" && exec != "" && type == "Application" &&
                nodisplay != "true" && hidden != "true") {
                base = file; sub(/^.*\//, "", base); sub(/\.desktop$/, "", base)
                if (!(base in seen)) {
                    seen[base] = 1
                    printf "%s\t%s\t%s\n", name, icon, file
                }
            }
        }
        FNR == 1 {
            if (NR > 1) flush()
            file = FILENAME
            in_de = 0; have_de = 0; name = ""; name_score = -1
            icon = ""; exec = ""; type = ""; nodisplay = ""; hidden = ""
        }
        /^\[/ { in_de = ($0 == "[Desktop Entry]"); if (in_de) have_de = 1; next }
        in_de {
            if ($0 ~ /^Name(=|\[)/) {
                eq = index($0, "=")
                if (eq == 0) next
                k = substr($0, 1, eq - 1)
                loc = ""
                if (substr(k, length(k)) == "]") {
                    b = index(k, "[")
                    if (b > 0) {
                        loc = substr(k, b + 1, length(k) - b - 1)
                        k = substr(k, 1, b - 1)
                    }
                }
                if (k == "Name") {
                    s = locale_score(loc)
                    if (s > name_score) {
                        name_score = s
                        name = substr($0, eq + 1)
                    }
                }
            }
        }
        in_de && /^Icon=/      { if (icon == "") icon = substr($0, 6) }
        in_de && /^Exec=/      { if (exec == "") exec = substr($0, 6) }
        in_de && /^Type=/      { type = substr($0, 6) }
        in_de && /^NoDisplay=/ { nodisplay = substr($0, 11) }
        in_de && /^Hidden=/    { hidden = substr($0, 8) }
        END { flush() }
    ' "${files[@]}"
}

# Number of slots defined in the include file.
slot_count() {
    [ -f "$INCLUDE" ] || { echo 0; return; }
    jq -r '[keys[] | select(test("^image#app-pin-[0-9]+$"))] | length' "$INCLUDE" 2>/dev/null || echo 0
}

# Redraw the image slots of the bar.
signal_waybar() {
    pkill -SIGRTMIN+"$SIGNAL" -x waybar 2>/dev/null || true
}

# pin_name <state-line>
# Print the user-facing label of a pinned application or command.
pin_name() {
    local line="$1" name
    if [ "${line#cmd:}" != "$line" ]; then
        printf '%s' "${line#cmd:}"
        return 0
    fi
    name=$(desktop_field "$line" Name)
    [ -n "$name" ] || name="${line##*/}"
    printf '%s' "$name"
}

# confirm_remove <label>
# Ask for confirmation with fuzzel; return 0 only when the user picks Remove.
confirm_remove() {
    local label="$1" remove_option cancel_option width sel
    remove_option="${MSG[REMOVE_ACTION]} $label"
    cancel_option="${MSG[ACTION_CANCEL]}"
    width=$(menu_width "" 0 "$remove_option" "$cancel_option")

    menu_dismiss
    sel=$(printf '%s\n%s\n' "$remove_option" "$cancel_option" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog --hide-prompt \
            --minimal-lines --lines=2 --width="$width") || return 1
    unset KAYRA_MOVE_POINTER
    [ "$sel" = "$remove_option" ]
}

# delete_pin_line <line-number> <state-line> <label>
# Remove one state line, redraw the bar and notify the user.
delete_pin_line() {
    local n="$1" line="$2" label="$3"
    sed -i "${n}d" "$STATE"
    signal_waybar
    log INFO "Pin removed: $line"
    notify_ok "${MSG[NOTIFY_TITLE]}" "$(i18n_template "${MSG[MSG_REMOVED]}" APP="$label")"
}

# --- Subcommands ---------------------------------------------------------

cmd_menu() {
    local width sel idx path name used total
    TMP_DATA=$(mktemp "${TMPDIR:-/tmp}/app-pins.XXXXXX") || exit 1

    list_desktops | sort -s -t$'\t' -k1,1 > "$TMP_DATA"
    if [ ! -s "$TMP_DATA" ]; then
        notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_APPS]}"
        exit 0
    fi

    local -a paths
    mapfile -t paths < <(cut -f3 "$TMP_DATA")

    width=$(cut -f1 "$TMP_DATA" |
        menu_width_stdin "" 1)

    pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true
    # Name in column 1, the icon is appended with Rofi's dmenu icon protocol.
    sel=$(awk -F'\t' '{ if ($2 == "") print $1; else printf "%s%cicon\x1f%s\n", $1, 0, $2 }' "$TMP_DATA" |
        fuzzel --dmenu --anchor=top-left --log-no-syslog --no-sort --index --only-match \
            --width="$width" \
            --prompt="${MSG[MENU_PROMPT]}: ") || exit 0
    unset KAYRA_MOVE_POINTER
    [ -n "$sel" ] || exit 0

    idx="$sel"
    path="${paths[$idx]:-}"
    [ -n "$path" ] || exit 0
    name=$(desktop_field "$path" Name)

    if grep -qxF -- "$path" "$STATE" 2>/dev/null; then
        log INFO "Pin is already on the bar: $path"
        exit 0
    fi

    used=$(wc -l < "$STATE" 2>/dev/null || echo 0)
    total=$(slot_count)
    if [ "$used" -ge "$total" ]; then
        notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FULL]}"
        exit 0
    fi

    mkdir -p "$(dirname "$STATE")"
    printf '%s\n' "$path" >> "$STATE"
    signal_waybar
    log INFO "Pin added: $path"
    notify_ok "${MSG[NOTIFY_TITLE]}" "$(i18n_template "${MSG[MSG_ADDED]}" APP="$name")"
}

cmd_command() {
    local cmd used total
    pkill -x fuzzel 2>/dev/null || true; [[ ${KAYRA_MOVE_POINTER:-0} == 1 ]] && swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true
    cmd=$(fuzzel --dmenu --anchor=top-left --prompt-only="${MSG[COMMAND_PROMPT]}: " --log-no-syslog) || exit 0
    unset KAYRA_MOVE_POINTER
    [ -n "$cmd" ] || exit 0

    if grep -qxF -- "cmd:$cmd" "$STATE" 2>/dev/null; then
        log INFO "Command pin is already in the list: $cmd"
        exit 0
    fi

    used=$(wc -l < "$STATE" 2>/dev/null || echo 0)
    total=$(slot_count)
    if [ "$used" -ge "$total" ]; then
        notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_FULL]}"
        exit 0
    fi

    mkdir -p "$(dirname "$STATE")"
    printf 'cmd:%s\n' "$cmd" >> "$STATE"
    signal_waybar
    log INFO "Command pin added: $cmd"
    notify_ok "${MSG[NOTIFY_TITLE]}" "$(i18n_template "${MSG[MSG_CMD_ADDED]}" CMD="$cmd")"
}

cmd_manage() {
    local -a lines=()
    local width sel

    lines=(
        "$ICON_ADD ${MSG[MENU_ADD_APP]}"
        "$ICON_CMD ${MSG[MENU_ADD_COMMAND]}"
        "$ICON_LIST ${MSG[MENU_LIST]}"
    )
    width=$(printf '%s\n' "${lines[@]}" | menu_width_stdin "" 1)

    menu_dismiss
    sel=$(printf '%s\n' "${lines[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog --hide-prompt \
            --minimal-lines --lines="${#lines[@]}" --width="$width") || exit 0
    unset KAYRA_MOVE_POINTER
    [ -n "$sel" ] || exit 0

    case "${sel#* }" in
        "${MSG[MENU_ADD_APP]}")     cmd_menu ;;
        "${MSG[MENU_ADD_COMMAND]}") cmd_command ;;
        "${MSG[MENU_LIST]}")        cmd_list ;;
    esac
}

cmd_list() {
    local -a display=() raw_lines=() names=() line_numbers=()
    local line label n=0 width sel idx nline raw

    if [ -f "$STATE" ]; then
        while IFS= read -r line || [ -n "$line" ]; do
            n=$((n + 1))
            [ -n "$line" ] || continue
            label=$(pin_name "$line")
            if [ "${line#cmd:}" != "$line" ]; then
                display+=("$ICON_CMD $(i18n_template "${MSG[LIST_COMMAND]}" CMD="$label")")
            else
                display+=("$ICON_PIN $label")
            fi
            raw_lines+=("$line")
            names+=("$label")
            line_numbers+=("$n")
        done < "$STATE"
    fi

    if [ "${#display[@]}" -eq 0 ]; then
        notify_warn "${MSG[NOTIFY_TITLE]}" "${MSG[MSG_NO_PINS]}"
        exit 0
    fi

    width=$(printf '%s\n' "${display[@]}" |
        menu_width_stdin "${MSG[LIST_PROMPT]}: " 1)

    menu_dismiss
    sel=$(printf '%s\n' "${display[@]}" |
        fuzzel --dmenu --anchor=top-right --log-no-syslog --no-sort --index \
            --only-match --width="$width" --prompt="${MSG[LIST_PROMPT]}: ") || exit 0
    unset KAYRA_MOVE_POINTER
    [ -n "$sel" ] || exit 0

    idx="$sel"
    raw="${raw_lines[$idx]:-}"
    label="${names[$idx]:-}"
    nline="${line_numbers[$idx]:-}"
    [ -n "$raw" ] && [ -n "$nline" ] || exit 0

    if confirm_remove "$label"; then
        delete_pin_line "$nline" "$raw" "$label"
    fi
}

# tooltip_with_shortcut <slot> <label>
# Print the label and the current shortcut of the slot on two tooltip lines.
# Waybar reads only the second output line as Pango markup, so the line break
# is encoded as the numeric entity &#10; instead of a real newline.
# The shortcut comes from the keybinding state, so remapping it in the
# keyboard shortcut manager is reflected on the next Waybar refresh.
tooltip_with_shortcut() {
    local n="$1" label="$2" binding display tpl
    binding=$(keybind_get "APP_PIN_$(( n + 1 ))")
    [ -n "$binding" ] || { printf '%s' "$label"; return 0; }
    display=$(keybind_display "$binding")
    tpl=${MSG[TOOLTIP_SHORTCUT]:-}
    [ -n "$tpl" ] || tpl='Shortcut: {SHORTCUT}'
    printf '%s&#10;%s' "$label" "$(i18n_template "$tpl" "SHORTCUT=$display")"
}

cmd_icon() {
    local n="$1" line path icon name resolved
    line=$(sed -n "$(( n + 1 ))p" "$STATE" 2>/dev/null)
    if [ -z "$line" ]; then
        # Waybar strips one trailing newline, so empty output would keep the
        # previous icon. Print a non-existent path instead: loading it fails and
        # the image module hides the slot.
        printf '%s\n' "$HOME/.config/kayra/app-pins.none" 2>/dev/null
        exit 0
    fi

    # Command pin: fixed terminal icon, the command itself is the tooltip.
    if [ "${line#cmd:}" != "$line" ]; then
        resolved=$(resolve_icon "$CMD_ICON_NAME")
        [ -n "$resolved" ] || resolved=$(resolve_icon application-x-executable)
        [ -n "$resolved" ] || exit 0
        printf '%s\n%s\n' "$resolved" "$(tooltip_with_shortcut "$n" "${line#cmd:}")" 2>/dev/null
        exit 0
    fi

    path="$line"
    if [ ! -f "$path" ]; then
        printf '%s\n' "$HOME/.config/kayra/app-pins.none" 2>/dev/null
        exit 0
    fi
    icon=$(desktop_field "$path" Icon)
    name=$(desktop_field "$path" Name)
    resolved=$(resolve_icon "$icon")
    [ -n "$resolved" ] || resolved=$(resolve_icon application-x-executable)
    [ -n "$resolved" ] || exit 0
    printf '%s\n%s\n' "$resolved" "$(tooltip_with_shortcut "$n" "$name")" 2>/dev/null
}

cmd_launch() {
    local n="$1" line
    line=$(sed -n "$(( n + 1 ))p" "$STATE" 2>/dev/null)
    [ -n "$line" ] || exit 0

    # Command pin: always open the command in a terminal. An interactive shell
    # is used so the user's PATH and aliases from ~/.bashrc are available
    # (non-interactive shells do not read it).
    if [ "${line#cmd:}" != "$line" ]; then
        # $TERMINAL may carry extra arguments (e.g. "alacritty -e"), so it is
        # intentionally word-split here.
        # shellcheck disable=SC2086
        setsid -f $TERMINAL bash -ic "${line#cmd:}" >/dev/null 2>&1 ||
            log WARN "Failed to run command: ${line#cmd:}"
        exit 0
    fi

    gio launch "$line" >/dev/null 2>&1 || log WARN "Failed to launch: $line"
}

cmd_remove() {
    local n="$1" line label option width sel
    line=$(sed -n "$(( n + 1 ))p" "$STATE" 2>/dev/null)
    [ -n "$line" ] || exit 0

    label=$(pin_name "$line")

    option="${MSG[REMOVE_ACTION]} $label"
    width=$(printf '%s\n' "$option" |
        menu_width_stdin "" 1)

    # remove is only called from the Waybar slot right-click, so nudge
    # unconditionally instead of relying on KAYRA_MOVE_POINTER.
    pkill -x fuzzel 2>/dev/null || true; swaymsg seat - cursor move 0 50 >/dev/null 2>&1 || true
    sel=$(printf '%s\n' "$option" |
        fuzzel --dmenu --anchor=top-left --log-no-syslog --hide-prompt --minimal-lines \
            --lines=1 --width="$width") || exit 0
    unset KAYRA_MOVE_POINTER
    [ -n "$sel" ] || exit 0

    delete_pin_line "$(( n + 1 ))" "$line" "$label"
}

# --- Entry point ---------------------------------------------------------

case "${1:-}" in
    menu)    cmd_menu ;;
    command) cmd_command ;;
    manage)  cmd_manage ;;
    list)    cmd_list ;;
    icon)    cmd_icon "${2:?missing slot index}" ;;
    launch)  cmd_launch "${2:?missing slot index}" ;;
    remove)  cmd_remove "${2:?missing slot index}" ;;
    *)
        printf 'Usage: %s {menu|command|manage|list|icon N|launch N|remove N}\n' "$(basename "$0")" >&2
        exit 2
        ;;
esac

exit 0
