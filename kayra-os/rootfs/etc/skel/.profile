# User profile - non-locale session variables.
#
# POSIX sh only: kayra-session (#!/bin/sh) sources this file, and bash/sh
# login shells read it through ~/.bash_profile. Do not use bash-only syntax.
#
# In the graphical session, LANG, LANGUAGE and LC_ALL are managed by
# kayra-session-env.sh and applied by kayra-session. Login shells use
# /etc/locale.conf instead. Do not set them here.
#
# Wayland-only variables belong to kayra-session. QT_QPA_PLATFORM and
# SDL_VIDEODRIVER are not forced here, so TTY/SSH sessions and XWayland
# applications keep working; Qt and SDL detect Wayland from WAYLAND_DISPLAY.
# If an EFL application needs ELM_DISPLAY=wl, set it in kayra-session.
#
# User-managed variables (for example KAYRA_SCREENSHOT_DIR,
# KAYRA_SCREEN_RECORD_DIR and QT_SCALE_FACTOR) live in
# ~/.config/kayra/env.json and are exported by the generated
# ~/.config/kayra/env.sh. kayra-env-settings.sh maintains that file.

export QT_QPA_PLATFORMTHEME=gtk3

# >>> kayra-env >>>
if [ -r "$HOME/.config/kayra/env.sh" ]; then . "$HOME/.config/kayra/env.sh"; fi
# <<< kayra-env <<<
