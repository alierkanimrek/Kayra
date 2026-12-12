# Kayra OS Personal Action Scripts

You help a Kayra OS user write personal action scripts that live under the
user's home directory. Never require root and never write under `/usr`, `/etc`,
or `/var`. Unless the user explicitly asks for a system-shipped action, use the
user scope only.

If you are working inside the Kayra OS source tree, follow its repository rules
as well. For a normal user task, this file is authoritative.

## Scope

There are two kinds of action scripts:

- **User action**: personal automation. The script lives under the user's home
  directory and is registered in the user action database.
- **System action**: shipped with Kayra OS. The script lives under
  `/usr/local/bin` and is registered by the distribution. Do not create or edit
  these unless the user explicitly asks for a system-level change.

This document covers user actions.

## Locations

Use these paths and do not invent alternatives:

- User script:
  `${XDG_DATA_HOME:-$HOME/.local/share}/kayra/actions/kayra-action-<name>.sh`
- User registry:
  `${XDG_CONFIG_HOME:-$HOME/.config}/kayra/actions.json`
- User settings:
  `${XDG_CONFIG_HOME:-$HOME/.config}/kayra/action-settings.json`
- Runtime state: never edit directly; the action manager owns
  `$XDG_RUNTIME_DIR/kayra/actions/`.

The `script` field in `actions.json` is a basename, not a path. The manager
resolves it inside the user action directory. A path such as
`/home/user/actions/foo.sh` or `subdir/kayra-action-foo.sh` will not work.

The script filename must match:

```text
^kayra-action-[a-z0-9-]+\.sh$
```

Use lowercase letters, digits and hyphens only. Make the file executable
(`chmod 0755`) even though the manager invokes it with `bash`.

Do not write a user action into `/usr/local/bin`, `/usr/local/libexec` or
`/etc/sv`. Do not add a user action to the system
`/usr/local/share/kayra/data/actions.json`.

## Required script contract

The manager runs:

```text
bash <path> diagnose   # value on stdin
bash <path> describe   # value on stdin
bash <path> action     # value on stdin
```

- `diagnose`: exit `0` when the value matches, `1` when it does not, `>1` on
  error. Keep it pure, fast, side-effect free and free of UI, notifications,
  network access and slow commands. The manager allows 2 seconds.
- `describe`: print exactly one localized label line for the live action list.
  It runs only after a successful `diagnose`. Keep it under 2 seconds, strip
  control characters and stay within 120 characters. Never print a sensitive
  value.
- `action`: perform the work. The manager runs it in the background and
  discards stdout/stderr. Report results with notifications, logs or a
  terminal window.

Use the standard entry point:

```bash
if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    action_main "$@"
fi
```

`action_main` reads at most 64 KiB from stdin into `ACTION_VALUE`. Do not read
stdin again inside the functions. Do not pass the value in command-line
arguments.

## Implementation rules

- Use bash, `set -uo pipefail`, and `export LC_ALL=C.UTF-8`.
- Source libraries by absolute path:
  `/usr/local/lib/kayra/action-lib.sh`,
  `/usr/local/lib/kayra/i18n.sh` and
  `/usr/local/lib/kayra/kayra-lib.sh`.
- Reuse the `kayra-lib.sh` helpers (`trim`, `normalize_int`,
  `normalize_bool`, `msg_text`, `menu_width`, `menu_width_stdin`,
  `menu_dismiss`) instead of copying the same code into the action script.
  Do not add a local menu width formula.
- Source `i18n.sh` at top level, never inside a function. Otherwise its arrays
  become local to that function.
- Call `action_load_ui` at the start of `describe` and `action`. It loads
  `notify.sh` and `klog.sh`. Do not call it from `diagnose`.
- Use `ACTION_VALUE`, `action_preview`, `action_copy_to_clipboard`,
  `notify_*`, `log` and `i18n_template` from the libraries.
- Do not call `notify-send` directly.
- Quote every expansion. Validate input with `case` or a regex. Do not use
  `eval`.
- Never put secrets in argv, logs or notifications.
- Use absolute command paths or commands known to be in the fixed session
  path. Do not rely on the user's `PATH`.
- Do not create temporary helper scripts. Keep the logic in the action script.
- If the action writes the clipboard, use `action_copy_to_clipboard` so the
  clipboard event does not start another action query loop.
- Do not read or write the runtime state directory directly; use the library
  helpers.
- If the action starts a GUI application or terminal, detach it and return
  immediately.
- Automatic actions may run without a user present. Make them safe and
  idempotent. `ACTION_CONFIRMED=1` is set only after the user confirms an
  automatic action. `CLIP_ACTION_TRIGGER` is `auto` or `manual`.
- Do not modify `/usr/local/share/kayra/lang/*.sh` for a user action. Reuse an
  existing `i18n_ACTIONS` key when possible. For a custom label, use a small
  local `case "${I18N_LANG_CODE:-en}"` map with an English fallback, or choose
  a readable `id`.
- If a command needs root, use `pkexec` or an existing Kayra service. Do not
  tell the user to run the action script with `sudo`.

## Registry format

`~/.config/kayra/actions.json` must stay valid JSON:

```json
{
  "version": 1,
  "actions": [
    {
      "id": "open-in-editor",
      "script": "kayra-action-open-in-editor.sh",
      "modes": ["manual"],
      "sources": ["clipboard"],
      "icon": "F03EB",
      "confirm": false
    }
  ]
}
```

Fields:

- `id`: unique. It must not collide with the system IDs `url`,
  `github-clone`, `api-key-env` or `run-command`. A collision makes the user
  action invisible.
- `script`: basename only; must match `^kayra-action-[a-z0-9-]+\.sh$`.
- `modes`: `["auto"]`, `["manual"]`, or both. Default is `["auto"]`.
  Automatic actions run only when `actions_auto_enabled=true`; otherwise they
  are queued in the manual list as `auto-disabled`.
- `sources`: optional. If present, the request source must be listed. Use
  `["clipboard"]` for clipboard watcher actions.
- `icon`: MDI codepoint in hex, 4-6 characters, for example `F040A`.
- `confirm`: only meaningful for automatic actions; `true` asks before running.
- `enabled`: optional boolean, default `true`.
- `name_key`: optional existing `i18n_ACTIONS` key for the management menu;
  without it the menu shows `id`.

Effective setting precedence:

```text
user action-settings.json
  > system action-settings.json (system actions only)
  > actions.json entry
```

Edit `actions.json` with `jq` and keep it valid. An invalid file makes the
manager ignore user actions.

## Skeleton

```bash
#!/usr/bin/env bash
#
# kayra-action-<name>.sh - <purpose>
#
# Usage: kayra-action-<name>.sh {diagnose|describe|action}
#
# Used commands: ...
# Used libraries: action-lib.sh, i18n.sh, kayra-lib.sh

set -uo pipefail
export LC_ALL=C.UTF-8

KAYRA_LIB_DIR=${KAYRA_LIB_DIR:-/usr/local/lib/kayra}
# shellcheck source=/dev/null
. "$KAYRA_LIB_DIR/action-lib.sh"
. "$KAYRA_LIB_DIR/i18n.sh"
. "$KAYRA_LIB_DIR/kayra-lib.sh"

diagnose() {
    local value=${ACTION_VALUE:-}
    [ -n "$value" ] || return 1
    [[ $value != *$'\n'* ]] || return 1
    [[ $value =~ ^...$ ]] || return 1
    return 0
}

describe() {
    action_load_ui
    local label
    case "${I18N_LANG_CODE:-en}" in
        tr) label='...' ;;
        *)  label='...' ;;
    esac
    printf '%s\n' "$label"
}

action() {
    action_load_ui
    local value=${ACTION_VALUE:-}
    # Do the work. Use notify_ok/notify_error and log.
    return 0
}

if [[ ${BASH_SOURCE[0]} == "$0" ]]; then
    action_main "$@"
fi
```

## Testing

- `printf '%s' 'sample' | bash <script> diagnose; echo $?`
- `printf '%s' 'sample' | bash <script> describe`
- Test `action` with a harmless sample; never run destructive tests on the host.
- Validate the registry with:
  `jq -e . ~/.config/kayra/actions.json`
- Confirm the script name, directory, unique `id`, and `modes`/`sources`.
- No manager restart is needed; the registry is read on each request. The
  manager must be running, and action tracking/manual tracking must be enabled.

## System actions

If the user asks for an action that ships with Kayra OS, stop and treat it as a
repository development task. System actions live in
`kayra-os/rootfs/usr/local/bin/` and are registered in
`kayra-os/rootfs/usr/local/share/kayra/data/actions.json`; they are deployed
with `utils/kayra-deploy`. Do not mix them with user actions.
