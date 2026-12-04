#!/bin/bash

# User menu labels (icons and commands are defined in user-menu.sh)
declare -A user_menu=(
  [ADD_TO_GROUP]="Add to Group"
  [REMOVE_FROM_GROUP]="Remove from Group"
  [CHANGE_PASSWORD]="Change Password"
  [ENV_VARS]="Environment Variables"
  [HOME_USAGE]="Home Directory Usage"
)

# System menu labels (icons and commands are defined in system-menu.sh)
declare -A system_menu=(
  [APPEARANCE_THEME]="Appearance & Theme"
  [LANGUAGE]="Language"
  [KEYBOARD]="Keyboard"
  [TOUCH_MOUSE]="Touch & Mouse"
  [DISPLAY]="Display"
  [DATETIME]="Date & Time"
  [PRINTING]="Manage Printers"
  [POWER_MODE]="Power Mode"
  [DEVICES]="Devices"
  [LOCK_SUSPEND]="Lock & Suspend"
  [SERVICES]="Services"
  [SETTINGS]="Settings"
  [STARTUP]="Startup Commands"
  [UPDATES]="Check for Updates"
  [KEYBINDINGS]="Keyboard Shortcuts"
)

# Appearance menu labels (icons and commands are defined in appearance-settings.sh)
declare -A appearance_menu=(
  [FONT]="Font"
  [FONT_SIZE]="Font Size"
  [CHANGE_THEME]="Change Theme"
  [WALLPAPER]="Wallpaper"
)

# Keyboard menu labels (icons and commands are defined in keyboard-menu.sh)
declare -A keyboard_menu=(
  [LAYOUT]="Keyboard Layout"
  [REPEAT_DELAY]="Key Repeat Delay"
  [REPEAT_RATE]="Key Repeat Rate"
  [XKB_OPTIONS]="XKB Options"
  [NUMLOCK]="NumLock at Startup"
  [APPLY_SYSTEM]="Apply Layout to System"
)

# Common XKB options shown in the keyboard menu
declare -A keyboard_xkb_options=(
  [caps:escape]="Caps Lock as Escape"
  [caps:swapescape]="Swap Escape and Caps Lock"
  [ctrl:nocaps]="Caps Lock as Ctrl"
  [ctrl:swapcaps]="Swap Ctrl and Caps Lock"
  [grp:alt_shift_toggle]="Switch layout with Alt+Shift"
  [grp:win_space_toggle]="Switch layout with Super+Space"
  [grp:ctrl_shift_toggle]="Switch layout with Ctrl+Shift"
  [compose:ralt]="Right Alt as Compose"
  [compose:menu]="Menu key as Compose"
  [lv3:ralt_switch]="Right Alt as AltGr"
  [terminate:ctrl_alt_bksp]="Terminate X with Ctrl+Alt+Backspace"
  [shift:both_capslock]="Both Shift keys toggle Caps Lock"
)

declare -A i18n_HOME_USAGE=(
  [NOTIFY_TITLE]="Home directory size"
  [NOTIFY_MSG]="{HOME} directory uses {USAGE} of storage."
  [NOTIFY_BUTTON]="Open Baobab"
)

declare -A i18n_CHANGE_PASSWD=(
  [WINDOW_TITLE]="Change password"
  [NOTIFY_TITLE]="Password change"
  [MSG_NOT_INSTALLED]="{BIN} is not installed (xbps-install -S {BIN})"
  [MSG_TERMINAL_FAILED]="The terminal could not be opened. Password change was not started."
  [MSG_CANCELLED]="Operation cancelled"
  [MSG_SUCCESS]="Password changed successfully."
  [MSG_FAILED]="Password change failed. The current password may be incorrect or the new password was rejected."
)

declare -A i18n_WIFI_MENU=(
  [NOTIFY_TITLE]="Wi-Fi"
  [NOTIFY_DEVICE_NOT_FOUND]="Wi-Fi device not found"
  [NOTIFY_NO_NETWORKS]="No networks found nearby"
  [NOTIFY_COMMAND_NOT_FOUND]="Required command not found: {COMMAND}"
  [PROMPT_SELECT]="Select a Wi-Fi network"
  [PROMPT_PASSWORD]="Password: {SSID}"
  [PROMPT_LABEL]="wifi> "
  [PROMPT_PASSWORD_LABEL]="password> "
  [MSG_DISCONNECTED]="Disconnected from {SSID}"
  [MSG_DISCONNECT_FAILED]="Failed to disconnect from {SSID}"
  [MSG_CONNECTED]="Connected to {SSID}"
  [MSG_CONNECT_FAILED]="Failed to connect to {SSID} (the password may be incorrect)"
  [MSG_HIDDEN]="<Hidden Network>"
)

declare -A i18n_GROUP_MANAGEMENT=(
  [TITLE]="Group Management"
  [NO_GROUPS_AVAILABLE]="No groups available to add."
  [GROUP_ADDED]="{USER} user added to '{GROUP}' group."
  [ADD_FAILED]="Failed to add to '{GROUP}' group."
  [NO_GROUPS_TO_REMOVE]="No groups available to remove."
  [GROUP_REMOVED]="{USER} user removed from '{GROUP}' group."
  [REMOVE_FAILED]="Failed to remove from '{GROUP}' group."
  [WHEEL_REMOVE_CONFIRM]="The 'wheel' group grants sudo/polkit access. Removing {USER} from '{GROUP}' removes this access. Continue?"
  [ACTION_REMOVE]="Remove"
  [ACTION_CANCEL]="Cancel"
  [RELOGIN_REQUIRED]="Log out and sign in again for the change to take effect."
  [MSG_MANAGER_UNAVAILABLE]="Group service is not running."
)

declare -A i18n_USER_MENU=(
  [NOTIFY_TITLE]="User Menu"
  [MSG_SCRIPT_MISSING]="Menu command not found: {SCRIPT}"
)

declare -A i18n_ENV_SETTINGS=(
  [NOTIFY_TITLE]="Environment Variables"
  [MENU_PROMPT]="Search environment variables"
  [ACTION_ADD]="Add Variable..."
  [ACTION_EDIT]="Edit"
  [ACTION_DELETE]="Delete"
  [ACTION_BACK]="Back"
  [ACTION_CANCEL]="Cancel"
  [ACTION_CONFIRM]="Continue"
  [PROMPT_NAME]="Variable name> "
  [PROMPT_VALUE]="Value for {NAME}> "
  [MSG_INVALID_NAME]="Invalid variable name: {NAME}. Use letters, digits and underscores; the first character must not be a digit."
  [MSG_RESERVED_NAME]="'{NAME}' is managed by the session and cannot be changed here."
  [MSG_DUPLICATE]="'{NAME}' is already defined."
  [MSG_INVALID_VALUE]="The value must be a single line and at most {LIMIT} characters."
  [MSG_CONFIRM_PATH]="Changing PATH can break commands in the session. Continue?"
  [MSG_SAVED]="Environment variable '{NAME}' saved."
  [MSG_MANUAL_OVERRIDE]="The existing definition of '{NAME}' outside the Kayra block will be overridden."
  [MSG_DELETED]="Environment variable '{NAME}' deleted."
  [MSG_WRITE_FAILED]="Could not save the environment variables."
  [MSG_RELOGIN_REQUIRED]="Log out and sign in again for the change to take effect in all applications."
)

declare -A i18n_CONNECTION_CHECK=(
  [TOOLTIP_NO_WIFI_NO_INTERNET]="Wi-Fi device not found\nInternet connection status: {CONNECTIVITY}\nClick: Open Network Manager"
)

declare -A i18n_NET_MONITOR=(
  [USAGE_ERROR]="Usage: {SCRIPT} --ethernet <pattern1,pattern2,...> --other <pattern1,pattern2,...>"
  [UNKNOWN_PARAMETER]="Unknown parameter: {PARAM}"
  [LABEL_ETHERNET]="Ethernet:"
  [LABEL_OTHER]="Other:"
)

declare -A i18n_WIFI_MONITOR=(
  [DEVICE_DISCONNECTED]=$'Device: {DEVICE}\nStatus: Not connected'
  [DEVICE_CONNECTED]=$'Device: {DEVICE}\nSSID: {SSID}\nIP: {IP}\nSignal: {SIGNAL}'
)

declare -A i18n_AIRPLANE_MONITOR=(
  [ON]="Airplane mode: On"
  [OFF]="Airplane mode: Off"
)

declare -A i18n_MEMORY_MONITOR=(
  [MEMORY_AVAILABLE]=$'Available memory: {RATIO}%'
  [TOP_PROCESSES]="Top memory processes:"
  [NOTIFY_TITLE]="Low memory"
  [NOTIFY_LOW_MEMORY]=$'Available memory dropped to {RATIO}%.'
)

declare -A i18n_TEMP_MONITOR=(
  [TEMP_ALERT]=$'CPU temperature: {TEMP}°C'
  [WARNING]=$'Warning: CPU temperature is above {WARN_TEMP}°C'
  [NOTIFY_TITLE]="CPU overheating"
  [NOTIFY_CRITICAL]=$'CPU temperature stayed above {CRIT}°C for {SECONDS}s. Please check the cooling system.'
)

declare -A i18n_CUPS_MONITOR=(
  [JOBS_HEADER]="Pending print jobs:"
  [JOB_LINE]="  {JOB}  {OWNER}  {SIZE}"
  [PRINTERS_HEADER]="Printers:"
  [PRINTER_LINE]="  {PRINTER}: {STATE}"
  [STATE_IDLE]="idle"
  [STATE_PRINTING]="printing"
  [STATE_DISABLED]="disabled"
  [STATE_UNAVAILABLE]="unavailable"
  [DEFAULT_PRINTER]="Default printer: {PRINTER}"
  [DEFAULT_NONE]="No default printer"
  [NOTIFY_TITLE]="Print job error"
  [NOTIFY_ERROR]="Job {JOB} on {PRINTER} stopped: {STATE}"
)

declare -A i18n_CUPS_MENU=(
  [MENU_PROMPT]="Print queue"
  [CANCEL_TITLE]="Cancel print job"
  [CANCEL_CONFIRM]="Cancel job {JOB} on {PRINTER}?"
  [CANCEL_YES]="Cancel job"
  [CANCEL_NO]="Keep"
  [CANCEL_FAIL_TITLE]="Cancel failed"
  [CANCEL_FAIL]="Job {JOB} on {PRINTER} could not be canceled."
)

declare -A i18n_APPEARANCE_MENU=(
  [MSG_NO_ITEMS]="No items found"
  [NOTIFY_TITLE]="Appearance Settings"
  [MSG_SCRIPT_MISSING]="Menu command not found: {SCRIPT}"
)

declare -A i18n_SETTINGS_MENU=(
  [MSG_NO_ITEMS]="No settings found"
  [LABEL_auto_theme]="Automatic Theme Switching"
  [LABEL_auto_update]="Track Updates"
  [LABEL_auto_download]="Download Updates in Background"
  [LABEL_plane_mode_icon]="Airplane Mode Icon"
  [LABEL_hide_setup_items]="Hide Initial Setup Items"
  [NOTIFY_TITLE]="System Settings"
  [MSG_TOGGLED]="{LABEL}: {STATE}"
  [STATE_ON]="enabled"
  [STATE_OFF]="disabled"
  [ACTION_UNDO]="Undo"
)

declare -A i18n_LOCK_SUSPEND=(
  [NOTIFY_TITLE]="Lock & Suspend"
  [ITEM_LOCK]="Lock after: {VALUE}"
  [ITEM_DISPLAY]="Screen off after: {VALUE}"
  [ITEM_SUSPEND_BATTERY]="Suspend on battery after: {VALUE}"
  [ITEM_SUSPEND_AC]="Suspend on AC after: {VALUE}"
  [ITEM_BATTERY_LOW]="Low battery warning: {VALUE}"
  [ITEM_BATTERY_CRITICAL]="Critical battery suspend: {VALUE}"
  [ITEM_STATUS]="Automatic suspend: {STATE}"
  [ITEM_RESET_USER]="Restore user defaults"
  [ITEM_RESET_SYSTEM]="Restore system defaults"
  [NAME_LOCK]="Lock after"
  [NAME_DISPLAY]="Screen off after"
  [VALUE_NEVER]="Never"
  [VALUE_MINUTES]="{MINUTES} min"
  [VALUE_PERCENT]="{PERCENT}%"
  [STATE_ACTIVE]="active"
  [STATE_DEFERRED]="deferred"
  [STATE_DISABLED]="disabled"
  [STATE_FAILED]="failed"
  [STATE_UNKNOWN]="unknown"
  [REASON_NONE]="none"
  [REASON_PACKAGE]="package operation"
  [REASON_CRITICAL]="critical battery"
  [REASON_IDLE]="idle timeout"
  [REASON_SUSPEND]="suspend request"
  [MSG_SAVED]="{LABEL}: {VALUE}"
  [MSG_SYSTEM_SAVED]="System suspend policy updated"
  [MSG_INVALID_ORDER]="The lock timeout must not be greater than the screen timeout"
  [MSG_INVALID_CRITICAL]="Critical battery must be below the low battery warning"
  [MSG_NOT_ADMIN]="This setting is managed by the system administrator"
  [MSG_SERVICE_DOWN]="Power service is not running"
  [MSG_FAILED]="Could not save the setting"
  [MSG_NO_SETTINGS]="User settings file is not available"
  [MSG_RESET_USER]="User lock and screen settings restored"
  [MSG_RESET_SYSTEM]="System suspend and battery settings restored"
  [MSG_STATUS_DETAIL]=$'Automatic suspend: {STATE}\nThreshold: {THRESHOLD}\nReason: {REASON}'
  [PROMPT_LOCK]="Lock after"
  [PROMPT_DISPLAY]="Screen off after"
  [PROMPT_SUSPEND_BATTERY]="Suspend on battery after"
  [PROMPT_SUSPEND_AC]="Suspend on AC after"
  [PROMPT_BATTERY_LOW]="Low battery warning"
  [PROMPT_BATTERY_CRITICAL]="Critical battery suspend"
  [PROMPT_STATUS]="Automatic suspend status"
  [MSG_SWAYIDLE_MISSING]="swayidle is not installed"
  [NOTIFY_LOW_BATTERY]="Battery low: {PERCENT}%"
  [NOTIFY_CRITICAL_BATTERY]="Battery critically low: {PERCENT}%"
)

declare -A i18n_SYSTEM_MENU=(
  [NOTIFY_TITLE]="System Menu"
  [MSG_NO_ITEMS]="No items found"
)

declare -A i18n_DATETIME_SETTINGS=(
  [NOTIFY_TITLE]="Date & Time"
  [MSG_NO_ZONES]="No time zones found"
  [MSG_NO_ITEMS]="No items found"
  [MSG_SERVICE_UNAVAILABLE]="Time service is not running"
  [MSG_TIMEZONE_FAILED]="Could not set the time zone to {ZONE}"
  [MSG_TIMEZONE_CHANGED]="Time zone set to {ZONE}"
  [MSG_TIMEZONE_PARTIAL]="Time zone set to {ZONE}, but the TIMEZONE override in /etc/rc.conf could not be removed."
  [MSG_RC_CONF_OVERRIDE]="/etc/rc.conf still sets TIMEZONE; it will override the selection at boot."
  [MSG_NTP_ENABLED]="Automatic time (NTP) enabled"
  [MSG_NTP_DISABLED]="Automatic time (NTP) disabled"
  [MSG_NTP_FAILED]="Could not change the NTP setting"
  [MSG_CHRONY_MISSING]="chronyc is not installed; NTP status is unavailable"
  [MSG_NTP_UNAVAILABLE]="NTP status is not available"
  [MSG_STATUS]="Current time: {TIME}  |  {ZONE}  |  NTP: {NTP}"
  [LABEL_TIMEZONE]="Time zone: {ZONE}"
  [LABEL_NTP]="Automatic time (NTP): {STATE}"
  [LABEL_NTP_DETAILS]="NTP details"
  [STATE_ON_SYNCED]="on, synchronized"
  [STATE_ON_NOT_SYNCED]="on, not synchronized"
  [STATE_ON_UNAVAILABLE]="on, status unavailable"
  [STATE_OFF]="off"
  [ZONE_UNKNOWN]="unknown"
  [PROMPT_TIMEZONE]="Time zone: "
  [MSG_NTP_DETAILS]=$'Reference: {REFERENCE}\nStratum: {STRATUM}\nSystem offset: {OFFSET} s\nSources online: {SOURCES}\nLeap status: {LEAP}'
)

declare -A i18n_DISPLAY_SETTINGS=(
  [NOTIFY_TITLE]="Display Settings"
  [MSG_MISSING_CMD]="Required command not found: {CMD}"
  [MSG_NO_SWAY]="Could not read the display information."
  [MSG_NO_OUTPUTS]="No display outputs found."
  [MSG_OUTPUT_INFO]="{MODE} @{REFRESH}Hz  x{SCALE}"
  [PROMPT_OUTPUT]="Select a display"
  [PROMPT_ACTION]="Select an action"
  [RESOLUTION]="Resolution"
  [SCALE]="Scale"
  [ENABLE]="Enable"
  [DISABLE]="Disable"
  [STATE_DISABLED]="(disabled)"
  [MSG_APPLIED]="Display updated and saved: {NAME}"
  [MSG_SAVE_FAILED]="Display updated but could not be saved: {NAME}"
  [MSG_FAILED]="Failed to update display: {NAME}"
)

declare -A i18n_SHOW_DEVICES=(
  [PROMPT_DEVICE]="Device: "
  [MSG_NO_DEVICES]="No devices found"
  [MSG_NO_DATA]="No device data found"
)

declare -A i18n_SHOW_DEVICE_MODS=(
  [MSG_MESG]="Modules"
  [PROMPT_MODULE]="Module: "
  [MSG_NO_MODULES]="No modules found for this device"
  [MSG_NO_DATA]="No device data found"
  [MSG_DEVICE_NOT_FOUND]="Device not found: "
  [MSG_BAD_DEVICE]="Unknown device: "
  [MSG_ALREADY_IN_USE]="Module {MODULE} is already in use."
  [ITEM_NVIDIA_DETECT]="Detect the matching NVIDIA driver"
  [MSG_USAGE]="Usage: show-device-mods.sh <device-key>"
)

declare -A i18n_SHOW_SERVICES=(
  [NOTIFY_TITLE]="Services"
  [MSG_MESG]="Services"
  [PROMPT_SERVICE]="Service: "
  [MSG_NO_SERVICES]="No services found"
  [LABEL_DISABLED]="disabled"
  [LABEL_FAILED]="failed"
  [LABEL_BOOT_OFF]="does not start at boot"
  [MSG_MANAGER_UNAVAILABLE]="Service manager is not running"
)

declare -A i18n_TOGGLE_SERVICE=(
  [NOTIFY_TITLE]="Services"
  [MSG_STARTED]="Service {SERVICE} started"
  [MSG_STOPPED]="Service {SERVICE} stopped now; it still starts at boot"
  [MSG_STOPPED_MANUAL]="Service {SERVICE} stopped; it does not start at boot"
  [MSG_RESTARTED]="Service {SERVICE} restarted"
  [MSG_ENABLED]="Service {SERVICE} enabled and started"
  [MSG_DISABLED]="Service {SERVICE} disabled"
  [MSG_BOOT_OFF]="Service {SERVICE} will not start at boot"
  [MSG_BOOT_ON]="Service {SERVICE} will start at boot"
  [MSG_ONCE]="Service {SERVICE} run once"
  [MSG_PROTECTED]="Service {SERVICE} can not be stopped"
  [MSG_FAILED]="Failed to change service {SERVICE}"
  [MSG_NOT_FOUND]="Service not found: {SERVICE}"
  [MSG_MANAGER_UNAVAILABLE]="Service manager is not running"
  [MSG_USAGE]="Usage: toggle-service.sh <service-name>"
  [MSG_DETAIL_TITLE]="Service {SERVICE}"
  [MSG_NO_TERMINAL]="Could not open a terminal window"
  [ACTION_START]="Start now"
  [ACTION_STOP]="Stop now"
  [ACTION_RESTART]="Restart"
  [ACTION_ENABLE]="Enable and start"
  [ACTION_DISABLE]="Disable service"
  [ACTION_BOOT_OFF]="Do not start at boot"
  [ACTION_BOOT_ON]="Start at boot"
  [ACTION_DETAIL]="Details"
  [ACTION_ONCE]="Run once"
  [ACTION_SHOW_LOGS]="Show log records"
  [ACTION_CLOSE]="Close"
  [LABEL_STATE]="State"
  [LABEL_PID]="PID"
  [LABEL_BOOT]="At boot"
  [LABEL_CHECK]="Check"
  [LABEL_PROTECTED]="protected"
  [STATE_RUNNING]="running"
  [STATE_DOWN]="stopped"
  [STATE_DISABLED]="disabled"
  [STATE_FAILED]="failed"
  [STATE_UNKNOWN]="unknown"
  [BOOT_AUTO]="starts"
  [BOOT_MANUAL]="does not start"
  [CHECK_OK]="ready"
  [CHECK_FAILED]="not ready"
  [CHECK_UNDEFINED]="not defined"
)

declare -A i18n_SHOW_SERVICE_LOGS=(
  [LABEL_SERVICE]="Service"
  [MSG_FOLLOWING]="Showing the last 20 log lines and following new ones. Press Ctrl+C to close."
  [MSG_LOG_UNAVAILABLE]="Log service is not running"
  [MSG_NOT_FOUND]="Service not found"
  [MSG_INVALID_SERVICE]="Invalid service name"
  [MSG_USAGE]="Usage: kayra-show-service-logs.sh <service-name>"
)

declare -A i18n_FONT_SETTINGS=(
  [NOTIFY_TITLE]="Font Settings"
  [MSG_FONT_CHANGED]="Font changed to {FONT}"
  [MSG_FONT_FAILED]="Failed to change font to {FONT}"
  [MSG_NO_SETTINGS]="The settings file is missing."
  [MSG_NO_FONTS]="No monospace fonts were found."
  [PROMPT_SELECT]="Select font: "
  [PROMPT_FONT_SIZE]="Select font size: "
  [MSG_SIZE_CHANGED]="Font size changed to {SIZE} px"
  [MSG_SIZE_FAILED]="Failed to change font size to {SIZE} px"
)

declare -A i18n_SET_LANGUAGE=(
  [NOTIFY_TITLE]="Language"
  [MSG_CHANGED]="Changed to: {LANG}. Log out and back in to apply it to all applications."
  [MSG_FAILED]="Failed to change language to: {LANG}"
  [MSG_PREPARING]="Preparing the language data for {LANG}..."
  [MSG_NO_LOCALE_DATA]="The interface language is set to {LANG}, but the system locale data {LOCALE} is not generated. An administrator can generate it; formatting and some applications stay in the system language. Log out and back in to apply the change."
  [MSG_NO_UI_DATA]="The Kayra interface has no translation for {LANG}. English is used; the system locale is set to {LOCALE}. Log out and back in to apply the change."
  [MSG_NO_UI_AND_LOCALE]="The Kayra interface has no translation for {LANG}; English is used. The system locale data {LOCALE} is not generated either; an administrator can generate it. Log out and back in to apply the change."
)

declare -A i18n_LANGUAGE_SETTINGS=(
  [MSG_NO_LANGUAGES]="No language data files were found."
  [NOTIFY_TITLE]="Language"
  [MSG_FAILED]="Failed to change language to: {LANG}"
  [MSG_SYSTEM_DATA_MISSING]="system data not generated"
  [ADD_LANGUAGE]="Add Language..."
  [SYSTEM_ONLY]="no Kayra translation"
  [MSG_ADD_UNAVAILABLE]="The language add helper is missing."
)

declare -A i18n_LANGUAGE_ADD=(
  [NOTIFY_TITLE]="Add Language"
  [PROMPT_SEARCH]="Search: "
  [MSG_NO_LOCALES]="No new UTF-8 locales were found."
  [MSG_MISSING_TRANSLATION]="There is no Kayra interface translation for {CODE}. The English interface will be used. Add {LOCALE} to the language menu?"
  [BUTTON_ADD]="Add"
  [BUTTON_CANCEL]="Cancel"
  [MSG_ADDED]="{LOCALE} added to the language menu."
  [MSG_FAILED]="Could not add {LOCALE}."
  [MSG_SERVICE_UNAVAILABLE]="The language service is not available."
  [MSG_INVALID_LOCALE]="Invalid locale: {LOCALE}"
  [MSG_REGISTRY_MISSING]="The language registry is missing."
  [MSG_LOCALE_DB_MISSING]="The locale database is missing."
)

declare -A i18n_KEYBOARD_SETTINGS=(
  [PROMPT_SELECT]="Select keyboard layout: "
  [NOTIFY_TITLE]="Keyboard Layout"
  [MSG_CHANGED]="Keyboard layout changed: {LAYOUT}"
  [MSG_VARIANT]="Variant: {VARIANT}"
  [MSG_FAILED]="Failed to change the keyboard layout"
  [ERROR_DATA_NOT_FOUND]="Keyboard data files not found. Please run kayra-generate-keyboard-data.sh"
  [ERROR_SELECTION_NOT_FOUND]="Selection not found in the keyboard database"
  [ERROR_CONFIG_NOT_FOUND]="Keyboard config file not found"
  [ERROR_NO_SELECTION]="No keyboard layout was given"
)

declare -A i18n_INPUT_SETTINGS=(
  [NOTIFY_TITLE]="Touch & Mouse"
  [MSG_NO_ITEMS]="No items found"
  [MSG_NO_DEVICES]="No touchpad, mouse or touchscreen found"
  [MSG_NO_SWAY]="Sway is not available"
  [MSG_SAVED]="{LABEL}: {VALUE}"
  [MSG_FAILED]="Could not save the setting"
  [MSG_RELOAD_FAILED]="The setting was saved, but Sway could not be reloaded"
  [MSG_RESET_DONE]="Input settings were reset"
  [MSG_RESET_DEVICE_DONE]="{DEVICE} settings were reset"
  [MSG_NO_UNUSED]="No unused device settings found"
  [MSG_CONFIRM_RESET]="Reset all input settings?"
  [MSG_CONFIRM_RESET_DEVICE]="Reset the settings of {DEVICE}?"
  [MSG_CONFIRM_CLEAN]="Remove settings for {COUNT} unused devices?"
  [BUTTON_RESET]="Reset"
  [BUTTON_CANCEL]="Cancel"
  [BUTTON_CLEAN]="Remove"
  [PROMPT_DEVICE]="Select a device: "
  [PROMPT_VALUE]="Select a value: "
  [PROMPT_ACTION]="Select an action: "
  [ITEM_TOUCHPAD]="Touchpad"
  [ITEM_MOUSE]="Mouse"
  [ITEM_TOUCHSCREEN]="Touchscreen"
  [ITEM_DEVICES]="Device-specific settings"
  [ITEM_RESET]="Reset input settings"
  [ITEM_EDIT]="Edit settings"
  [ITEM_RESET_DEVICE]="Reset this device"
  [ITEM_CLEAN]="Remove unused device settings"
  [TITLE_TOUCHPAD]="Touchpad Settings"
  [TITLE_MOUSE]="Mouse Settings"
  [TITLE_TOUCHSCREEN]="Touchscreen Settings"
  [TITLE_DEVICE]="Device Settings"
  [TYPE_TOUCHPAD]="Touchpad"
  [TYPE_POINTER]="Mouse"
  [TYPE_TOUCH]="Touchscreen"
  [LABEL_tap]="Tap to Click"
  [LABEL_tap_button_map]="Tap Button Mapping"
  [LABEL_natural_scroll]="Natural Scrolling"
  [LABEL_dwt]="Disable While Typing"
  [LABEL_dwtp]="Disable While Trackpointing"
  [LABEL_middle_emulation]="Middle Button Emulation"
  [LABEL_scroll_method]="Scroll Method"
  [LABEL_scroll_button]="Scroll Button"
  [LABEL_scroll_button_lock]="Scroll Button Lock"
  [LABEL_scroll_factor]="Scroll Speed"
  [LABEL_pointer_accel]="Pointer Speed"
  [LABEL_accel_profile]="Acceleration Profile"
  [LABEL_left_handed]="Left-Handed"
  [LABEL_click_method]="Click Method"
  [LABEL_clickfinger_button_map]="Clickfinger Button Mapping"
  [LABEL_drag]="Tap-and-Drag"
  [LABEL_drag_lock]="Drag Lock"
  [LABEL_events]="Device Events"
  [LABEL_map_to_output]="Map to Output"
  [LABEL_map_to_region]="Map to Region"
  [LABEL_map_from_region]="Ignore Region"
  [LABEL_calibration_matrix]="Calibration Matrix"
  [LABEL_rotation_angle]="Rotation Angle"
  [VALUE_enabled]="On"
  [VALUE_disabled]="Off"
  [VALUE_none]="None"
  [VALUE_two_finger]="Two-finger"
  [VALUE_edge]="Edge"
  [VALUE_on_button_down]="Button"
  [VALUE_disabled_on_external_mouse]="Off when external mouse is connected"
  [VALUE_adaptive]="Adaptive"
  [VALUE_flat]="Flat"
  [VALUE_button_areas]="Button areas"
  [VALUE_clickfinger]="Clickfinger"
  [VALUE_lrm]="Left, right, middle"
  [VALUE_lmr]="Left, middle, right"
  [VALUE_enabled_sticky]="On (sticky)"
  [VALUE_default]="Default"
  [VALUE_mixed]="Mixed"
)

declare -A i18n_KEYBOARD_MENU=(
  [NOTIFY_TITLE]="Keyboard"
  [ITEM_FORMAT]="{LABEL}: {VALUE}"
  [VALUE_MS]="{VALUE} ms"
  [VALUE_PER_SECOND]="{VALUE}/s"
  [VALUE_ON]="on"
  [VALUE_OFF]="off"
  [VALUE_NONE]="none"
  [VALUE_CUSTOM]="custom"
  [PROMPT_REPEAT_DELAY]="Key repeat delay"
  [PROMPT_REPEAT_RATE]="Key repeat rate"
  [PROMPT_NUMLOCK]="NumLock at startup"
  [PROMPT_XKB_OPTIONS]="Search XKB options: "
  [ACTION_ADD_CUSTOM]="Add custom option..."
  [PROMPT_CUSTOM_XKB]="Custom XKB option (comma separated): "
  [MSG_INVALID_XKB_OPTION]="Invalid XKB option: {VALUE}"
  [ACTION_APPLY]="Apply"
  [ACTION_CLEAR]="Clear all options"
  [MSG_SAVED]="{LABEL}: {VALUE}"
  [MSG_FAILED]="Could not save the keyboard setting"
  [MSG_CONFIG_NOT_FOUND]="Keyboard config file not found"
  [MSG_RELOAD_FAILED]="The setting was saved, but Sway could not be reloaded"
  [MSG_SYSTEM_APPLIED]="Layout applied to the system: {LAYOUT}"
  [MSG_SYSTEM_FAILED]="Could not apply the layout to the system"
  [MSG_NO_LAYOUT]="No keyboard layout is configured"
  [MSG_SERVICE_DOWN]="Keyboard service is not running"
)

declare -A I18N_REMOVABLE_STORAGE_MONITOR=(
  [NEW_STORAGE]="New storage device"
  [ACTION_OPEN]="Open"
  [ACTION_MOUNT]="Mount"
  [TOOLTIP_EMPTY]="No removable storage devices"
  [TOOLTIP_PRESENT]="Removable storage devices"
  [TOOLTIP_RIGHT_CLICK_INFO]="Right click: Eject device"
)

declare -A I18N_REMOVABLE_MENU=(
  [MENU_TITLE]="Storage"
  [TITLE]="Removable Disks"
  [NO_PARTITIONS]="No removable partitions"
  [MOUNT_FAILED]="Mount failed"
  [MOUNT_FAILED_MSG]="{DEVICE}"
)

declare -A I18N_REMOVABLE_EJECT_MENU=(
  [NO_DEVICES]="No connected removable devices"
  [EJECT_TITLE]="Eject"
  [EJECT_SUCCESS]="{DEVICE} can be safely removed"
  [EJECT_PARTIAL]="{DEVICE} unmounted (power-off may not be supported, safe to remove)"
  [EJECT_FAILED]="Eject failed"
  [EJECT_FAILED_MSG]="Could not unmount (may be busy): {DEVICES}"
)



declare -A i18n_WAYBAR_CONFIG=(
  [APP_MENU_TOOLTIP]="App Menu\nRight click: Install/Remove Applications"
  [APP_PINS_TOOLTIP]="Pinned applications\nLeft click: Add application\nRight click: Add command"
  [CLIPBOARD_TOOLTIP]="Left click: Clipboard History\nRight click: Clear History"
  [IDLE_INHIBITOR_TOOLTIP_ACTIVATED]="Presentation mode: on\nLeft click: Allow auto-lock and screen sleep"
  [IDLE_INHIBITOR_TOOLTIP_DEACTIVATED]="Presentation mode: off\nLeft click: Keep the screen awake"
  [BATTERY_TOOLTIP]="Capacity: {capacity}% ({time})"
  [BATTERY_TOOLTIP_CHARGING]="Charging: {capacity}% (Time remaining: {time})"
  [SYSTEM_MENU_TOOLTIP]="System Menu"
  [USER_MENU_TOOLTIP]="User Menu"
  [POWER_MENU_TOOLTIP]="Power Menu"
  [NOTIFICATION_TOOLTIP]="Notification Center"
)

declare -A i18n_APP_LAUNCHER=(
  [NOTIFY_TITLE]="Application Menu"
  [PROMPT_SEARCH]="Search applications: "
)

declare -A i18n_CLIPBOARD_MENU=(
  [NOTIFY_TITLE]="Clipboard Menu"
  [PROMPT_SEARCH]="Search clipboard: "
)

declare -A i18n_XBPS_MANAGER=(
  [NO_DATA]="Software data not downloaded"
  [PACKAGES_PROMPT]="Packages"
  [CATALOG_PREPARING]="Preparing the package list..."
  [CATALOG_FAILED]="The package list could not be prepared"
  [REPO_DATA_MISSING]="Repository data is missing; checking repositories..."
  [SOURCE_CATALOG_PREPARING]="Preparing the source package list..."
  [SOURCE_CATALOG_FAILED]="The source package list could not be prepared; showing binary packages only"
  [ACTION_DOWNLOAD]="Download data"
  [LOCK_MSG]="Ongoing software operations exist, please wait for them to complete"
  [REMOVE_CONFIRM]="Remove {PACKAGE} software?"
  [ACTION_REMOVE]="Remove"
  [REMOVE_OK]="Package removed successfully"
  [REMOVE_FAIL]="Failed to remove package"
  [INSTALL_CONFIRM]="Install {PACKAGE} software?"
  [INSTALL_OK]="Package installed successfully"
  [INSTALL_FAIL]="Failed to install package"
  [ACTION_INSTALL]="Install"
  [CD_ERR]="Software local repo not found."
  [APP_NAME]="Software Repository"
  [LOCK_DOWNLOAD]="Downloading software data."
  [LOCK_PREPARE]="Preparing build environment."
  [LOCK_REMOVE]="Removing software: {PACKAGE}"
  [LOCK_INSTALL]="Installing software: {PACKAGE}"
  [LOCK_UPDATE]="Updating software repository."
  [LOCK_UPDATE_INFO]="Updating software repo package info."
  [LOCK_BUILD]="Building software: {PACKAGE}"
  [DOWNLOAD_OK]="Software data downloaded, ready for installation."
  [INSTALLED_CONFIRM]="{PACKAGE} is installed and an update is available. What do you want to do?"
  [ACTION_UPDATE]="Update"
  [ACTION_SYS_UPDATE]="Update system"
  [ACTION_CANCEL]="Cancel"
  [ACTION_CLEAN]="Clean"
  [ACTION_DISK_USAGE]="Show Disk Usage"
  [ACTION_OK]="OK"
  [UPDATE_PKG_OK]="Package updated successfully"
  [UPDATE_PKG_FAIL]="Failed to update package"
  [UPDATE_CONFIRM]="{COUNT} package(s): download {DOWNLOAD}, install {INSTALL}, {FREE} free. Update the system now?"
  [UPDATE_CLEAN_CONFIRM]="Not enough free space (need {INSTALL}, {FREE} free). Clear the package cache and the whole download cache, then continue?"
  [UPDATE_DOWNLOAD]="Downloading and installing updates."
  [UPDATE_SOURCE]="Rebuilding source packages: {PACKAGES}"
  [UPDATE_OK]="System updated"
  [UPDATE_NONE]="System is up to date"
  [DISK_LOW]="Not enough free disk space."
  [CHECK_UPDATES]="Check for Updates"
  [UPDATES_PROMPT]="Updates"
  [UPDATES_TITLE]="Updates available: {COUNT}"
  [UPDATES_SOURCE_TAG]="(source)"
  [UPDATES_BREAKDOWN]="{UPDATES} updates, {NEW} new dependencies, {SOURCE} source rebuilds"
  [TAG_INSTALLED]="[installed]"
  [TAG_SOURCE]="[source]"
  [SERVICE_DOWN]="The package service is not running"
  [SERVICE_BUSY]="Another package operation is running; wait for it to finish"
  [PHASE_PLANNING]="Preparing"
  [PHASE_SOURCE_DOWNLOAD]="Downloading package source data"
  [PHASE_BOOTSTRAP]="Preparing the build environment"
  [PHASE_BOOTSTRAP_UPDATE]="Updating the build environment"
  [PHASE_SOURCE_REFRESH]="Refreshing package source data"
  [PHASE_BUILDING]="Building from source: {PACKAGE}"
  [PHASE_BUILDING_GENERIC]="Building from source"
  [PHASE_INSTALLING]="Installing: {PACKAGE}"
  [PHASE_INSTALLING_GENERIC]="Installing packages"
  [PHASE_REMOVING]="Removing: {PACKAGE}"
  [PHASE_REMOVING_GENERIC]="Removing packages"
  [PHASE_CONFIGURING]="Configuring: {PACKAGE}"
  [PHASE_CONFIGURING_GENERIC]="Configuring packages"
  [PHASE_REFRESH]="Refreshing package metadata"
  [PHASE_CATALOG]="Preparing the package list"
  [PHASE_DOWNLOADING]="Downloading packages"
  [PHASE_CLEANING]="Cleaning packages"
  [PHASE_CHECKING]="Checking packages"
  [PHASE_READING]="Reading package data"
  [NO_UPDATE_DATA]="No update data is available yet"
  [MSG_NOT_FOUND]="Package not found: {PACKAGE}"
  [INFO_BINARY]="Binary package · download {DOWNLOAD} · install {INSTALL}"
  [INFO_SOURCE]="Source package · build time may vary"
  [REVDeps_CONFIRM]="{PACKAGE} is required by: {PACKAGES}. Remove it with its dependencies?"
  [ACTION_REMOVE_DEPS]="Remove with dependencies"
  [PLAN_CHANGED]="The package plan changed; check the updates again"
  [UPDATE_HELD]="{COUNT} held package(s) are excluded"
  [UPDATE_STALE]="Repository data is stale; last known state is shown"
  [UPDATE_PARTIAL]="The system was updated but some source packages failed"
  [UPDATE_FAIL]="System update failed"
  [REBOOT_REQUIRED]="A restart is required to finish the update"
  [ACTION_REBOOT_NOW]="Restart now"
  [ACTION_LATER]="Later"
  [DOWNLOAD_FAIL]="Package source data could not be prepared"
)

declare -A i18n_POWER_MENU=(
  [ITEM_SHUTDOWN]="Shutdown"
  [ITEM_REBOOT]="Reboot"
  [ITEM_SUSPEND]="Suspend"
  [ITEM_LOGOUT]="Logout"
  [ITEM_LOCK]="Lock"
  [NOTIFY_TITLE]="Power Menu"
  [LOCK_MSG]="Wait for the software changes to complete."
  [MSG_BLOCKED]="This action is blocked."
  [MSG_UNKNOWN_ACTION]="Unknown action selected."
)

declare -A i18n_BLUETOOTH_MONITOR=(
  [ADAPTER_OFF]="Bluetooth: Off"
  [DISCONNECTED]=$'Bluetooth: On\nNo device connected'
  [CONNECTED]=$'Bluetooth: Connected\n{DEVICES}'
)

declare -A i18n_BLUETOOTH_MENU=(
  [NOTIFY_TITLE]="Bluetooth"
  [NOTIFY_NO_DEVICE]="No Bluetooth adapter found"
  [NOTIFY_COMMAND_NOT_FOUND]="Required command not found: {COMMAND}"
  [PROMPT_SELECT]="Select a Bluetooth device"
  [PROMPT_LABEL]="bt> "
  [ACTION_POWER_ON]="Turn Bluetooth on"
  [ACTION_POWER_OFF]="Turn Bluetooth off"
  [ACTION_SCAN]="Scan for devices"
  [MSG_POWER_ON]="Bluetooth turned on"
  [MSG_POWER_OFF]="Bluetooth turned off"
  [MSG_POWER_FAILED]="Failed to change the Bluetooth power state"
  [MSG_CONNECTED]="{NAME} connected"
  [MSG_DISCONNECTED]="{NAME} disconnected"
  [MSG_CONNECT_FAILED]="Failed to connect to {NAME}"
  [MSG_DISCONNECT_FAILED]="Failed to disconnect from {NAME}"
  [MSG_PAIRED]="{NAME} paired and connected"
  [MSG_PAIR_FAILED]="Failed to pair with {NAME}"
  [MSG_SCAN_STARTED]="Scanning for devices..."
  [MSG_NO_DEVICES]="No devices found"
)

# NVIDIA driver detection (nvidia-detect.sh)
declare -A i18n_NVIDIA_DETECT=(
  [APP_NAME]="NVIDIA Driver"
  [MISSING_CMD]="Required command not found: {COMMAND}"
  [NO_GPU]="No NVIDIA GPU was found on this system."
  [REPO_EMPTY]="No NVIDIA driver package was found in the repositories."
  [DOWNLOAD_FAIL]="Could not download the supported GPU list from NVIDIA. Check your network connection."
  [UNSUPPORTED]="No driver package in the repositories supports {GPU}. Consider the open-source nouveau driver."
  [RECOMMEND]=$'Detected: {GPU}\nRecommended driver: {PACKAGE}'
  [INSTALL_CONFIRM]="Install the {PACKAGE} driver package?"
  [ACTION_INSTALL]="Install"
  [ALREADY_OK]="Already installed and up to date: {PACKAGE} ({VERSION})."
  [UPDATE_INFO]="Installed: {INSTALLED} - available: {AVAILABLE}."
  [UPDATE_HINT]="Update it with your package manager."
  [CONFLICT]="Warning: another NVIDIA driver branch is also installed: {PACKAGES}."
)

# Pinned application bar (waybar-app-pins.sh, waybar-app-pins-slot.sh)
declare -A i18n_APP_PINS=(
  [NOTIFY_TITLE]="Application Bar"
  [MENU_PROMPT]="Add application"
  [COMMAND_PROMPT]="Command"
  [REMOVE_ACTION]="Remove"
  [MSG_ADDED]="{APP} added to the bar"
  [MSG_CMD_ADDED]="{CMD} command added to the bar"
  [MSG_REMOVED]="{APP} removed from the bar"
  [MSG_NO_APPS]="No applications found"
  [MSG_FULL]="All slots are full. Add a slot with: waybar-app-pins-slot.sh add"
  [MSG_SLOT_COUNT]="Pinned slots (used/total): {COUNT}"
  [MSG_SLOT_ADDED]="Slot {INDEX} added"
  [MSG_SLOT_REMOVED]="Slot {INDEX} removed"
  [MSG_SLOT_LAST_FULL]="Slot {INDEX} is in use and cannot be removed"
  [MSG_NO_SLOTS]="No slot to remove"
  [MSG_FAILED]="Operation failed"
)

declare -A i18n_POWER_MODE_MENU=(
  [PROFILE_PERFORMANCE]="Performance"
  [PROFILE_BALANCED]="Balanced"
  [PROFILE_POWER_SAVER]="Power Saver"
  [PROFILE_AUTO]="Automatic"
  [NOTIFY_TITLE]="Power Mode"
  [MSG_SET]="Power mode set to {PROFILE}"
  [MSG_AUTO_SET]="Switched to the automatic power profile"
  [MSG_SET_FAILED]="Could not set the power mode"
  [MSG_SERVICE_UNAVAILABLE]="Power service is not running"
)

# Startup commands menu labels (icons and commands are defined in autostart.sh)
declare -A autostart_menu=(
  [ADD]="Add startup command"
  [REMOVE]="Remove startup command"
  [TOGGLE]="Enable/disable startup command"
  [EDIT]="Edit startup list"
  [RUN]="Run startup commands now"
)

declare -A i18n_AUTOSTART=(
  [NOTIFY_TITLE]="Startup Commands"
  [PROMPT_ADD]="Command"
  [MSG_ADDED]="Added startup command: {CMD}"
  [MSG_INVALID]="Invalid command. Do not start with # or off:"
  [MSG_REMOVED]="Removed startup command: {CMD}"
  [MSG_TOGGLED]="{CMD}: {STATE}"
  [STATE_ON]="enabled"
  [STATE_OFF]="disabled"
  [MSG_NO_COMMANDS]="No startup commands found"
  [MSG_EDIT_FAILED]="Could not open the startup list"
  [MSG_RUNNING]="Starting startup commands"
  [MSG_READ_FAILED]="Could not read the startup list"
)

# Flathub repository setup (kayra-flatpak-setup.sh)
declare -A i18n_FLATPAK_SETUP=(
  [APP_NAME]="Flathub"
  [NOTIFY_TITLE]="Flathub Repository"
  [MSG_NO_NETWORK]="An internet connection is required to reach Flathub"
  [SCOPE_SYSTEM]="System (all users)"
  [SCOPE_USER]="User (only me)"
  [MSG_SETUP_OK]="Flathub is ready for {SCOPE} ({COUNT} applications)"
  [MSG_SETUP_FAIL]="Could not set up Flathub for {SCOPE}"
  [MSG_INSTALL_OK]="{APP} installed for {SCOPE}"
  [MSG_INSTALL_FAIL]="Could not install {APP} for {SCOPE}"
  [MSG_INVALID_APP]="Invalid application id: {APP}"
  [MSG_PRIVILEGE_FAIL]="Authorization failed"
  [MSG_USAGE]="Usage: kayra-flatpak-setup.sh [--repair] [APP_ID]"
  [MSG_UI_CONFIRM]="GNOME Software is the graphical interface for Flatpak. Open its installation now?"
  [MSG_UI_ADMIN_ONLY]="GNOME Software (the Flatpak interface) can only be installed by a kayra-admin member. Ask an administrator to install it."
  [MSG_UI_OPEN]="Open GNOME Software to browse Flatpak applications?"
  [ACTION_INSTALL_UI]="Open installation"
  [ACTION_CANCEL]="Not now"
  [ACTION_OPEN]="Open"
  [ACTION_CLOSE]="Close"
)

# Keyboard shortcut manager (kayra-keybinding-settings.sh)
declare -A i18n_KEYBINDINGS=(
  [NOTIFY_TITLE]="Keyboard Shortcuts"
  [TITLE]="Keyboard Shortcuts"
  [TOOLTIP_SHORTCUT]="Shortcut: {SHORTCUT}"
  [TOOLTIP_NONE]="Shortcut: not assigned"
  [ACTION_APPLY]="Apply Changes"
  [ACTION_APPLY_COUNT]="Apply Changes ({COUNT})"
  [ACTION_DISCARD]="Discard Changes"
  [ACTION_ADD_KEY]="Add Shortcut"
  [ACTION_EDIT_SHORTCUTS]="Edit Shortcuts"
  [ACTION_ADD_APP_SHORTCUT]="Add Shortcut to Application"
  [ACTION_ADD_COMMAND]="Write a command..."
  [ACTION_CHANGE_KEY]="Change Shortcut"
  [ACTION_REMOVE_KEY]="Remove Shortcut"
  [ACTION_EDIT_NAME]="Edit Name"
  [ACTION_EDIT_COMMAND]="Edit Command"
  [ACTION_DELETE]="Delete"
  [ACTION_BACK]="Back"
  [PROMPT_KEY]="Select a key: "
  [PROMPT_SHORTCUT]="Shortcut (e.g. Mod4+Shift+s): "
  [PROMPT_APPLICATION]="Select an application or tool: "
  [PROMPT_EDIT]="Select a shortcut: "
  [PROMPT_NAME]="Name: "
  [PROMPT_COMMAND]="Command: "
  [MSG_NO_FREE_KEYS]="No free key is available for this modifier."
  [MSG_CONFLICT]="This shortcut is already in use."
  [MSG_INVALID]="Invalid shortcut."
  [MSG_READ_FAILED]="The shortcut data could not be read."
  [MSG_WRITE_FAILED]="The shortcut data could not be written."
  [MSG_DRAFT_CORRUPT]="The pending change file is invalid."
  [MSG_APPLY_FAILED]="The changes could not be applied."
  [MSG_APPLIED]="Keyboard shortcuts applied."
  [MSG_DISCARDED]="Pending changes discarded."
  [MSG_ASSIGNED]="{NAME}: {SHORTCUT}"
  [MSG_REMOVED]="Shortcut removed."
  [MSG_UPDATED]="Entry updated."
  [MSG_DELETED]="Entry deleted."
  [MSG_NO_ASSIGNED]="No shortcut is assigned."
  [MSG_NO_CHANGES]="There is nothing to apply."
  [TERMINAL]="Terminal"
  [FILE_MANAGER]="File Manager"
  [BROWSER]="Default Browser"
  [PRESENTATION_MODE]="Presentation Mode"
  [SCREENSHOT]="Screenshot"
  [CLIPBOARD_CLEAR]="Clear Clipboard"
  [VOLUME_MUTE]="Mute"
  [VOLUME_DOWN]="Volume Down"
  [VOLUME_UP]="Volume Up"
  [MIC_MUTE]="Mute Microphone"
  [MEDIA_PLAY]="Play/Pause"
  [MEDIA_PREV]="Previous Track"
  [MEDIA_NEXT]="Next Track"
  [MEDIA_STOP]="Stop"
  [BRIGHTNESS_DOWN]="Brightness Down"
  [BRIGHTNESS_UP]="Brightness Up"
)
