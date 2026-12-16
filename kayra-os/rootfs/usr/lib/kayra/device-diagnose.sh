#!/usr/bin/env bash
#
# device-diagnose.sh - local driver/module and kernel-log diagnosis for
#                      Kayra Hardware Inspector (source it; do not execute).
#
# Everything here is read-only and runs as the logged-in user. Kernel logs are
# read from the socklog file; members of the socklog group can read it without
# a root service. When the file is not readable the caller shows a warning.
#
# API
#   diag_kernel_log_file             Print the kernel log path.
#   diag_have_logs                   Return 0 when the log is readable.
#   diag_module_installed <module>   Return 0 when modinfo finds the module.
#   diag_module_loaded <module>      Return 0 when /proc/modules has it.
#   diag_kernel_config <CONFIG_X>    Print y, m, n or empty.
#   diag_blacklist <module>          Print the modprobe.d file that blocks it.
#   diag_log_reason <module> <key>   Print a short reason (firmware, mismatch,
#                                    usb, probe, none).
#   diag_log_excerpt <module> <key>  Print up to three relevant log lines.
#
# Used commands: grep, awk, zcat, modinfo, uname, tail, head
#

DIAG_KERNEL_LOG=${DIAG_KERNEL_LOG:-/var/log/socklog/kernel/current}

diag_kernel_log_file() {
    printf '%s\n' "$DIAG_KERNEL_LOG"
}

diag_have_logs() {
    [ -r "$DIAG_KERNEL_LOG" ]
}

diag_module_installed() {
    local module=${1:-}

    [[ "$module" =~ ^[A-Za-z0-9_][A-Za-z0-9_-]{0,63}$ ]] || return 1
    module=${module//-/_}
    modinfo -n "$module" >/dev/null 2>&1
}

diag_module_loaded() {
    local module=${1:-}

    [[ "$module" =~ ^[A-Za-z0-9_][A-Za-z0-9_-]{0,63}$ ]] || return 1
    module=${module//-/_}
    grep -q "^$module[[:space:]]" /proc/modules 2>/dev/null
}

diag_kernel_config() {
    local key=$1 file

    [[ "$key" =~ ^CONFIG_[A-Za-z0-9_]+$ ]] || return 1

    file="/boot/config-$(uname -r)"
    if [ -r "$file" ]; then
        awk -F= -v key="$key" '$1 == key { print $2; exit }' "$file"
        return 0
    fi
    if [ -r /proc/config.gz ]; then
        zcat /proc/config.gz 2>/dev/null |
            awk -F= -v key="$key" '$1 == key { print $2; exit }'
        return 0
    fi
    return 1
}

diag_blacklist() {
    local module=${1:-} pattern file

    [[ "$module" =~ ^[A-Za-z0-9_][A-Za-z0-9_-]{0,63}$ ]] || return 1
    module=${module//-/_}
    pattern=${module//_/[_-]}

    for file in /etc/modprobe.d/*.conf /usr/lib/modprobe.d/*.conf; do
        [ -r "$file" ] || continue
        if grep -Eq "^[[:space:]]*blacklist[[:space:]]+$pattern([[:space:]]|$)" "$file" 2>/dev/null ||
            grep -Eq "^[[:space:]]*install[[:space:]]+$pattern[[:space:]]+.*(false|/bin/true)" "$file" 2>/dev/null; then
            printf '%s\n' "$file"
            return 0
        fi
    done
    return 1
}

# diag_log_excerpt <module> <device-key>
diag_log_excerpt() {
    local module=$1 key=$2 limit=${3:-3} port pattern

    diag_have_logs || return 1
    module=${module//-/_}
    port=${key#*:}

    pattern='firmware|failed|error|unknown symbol|disagrees about version|module verification|key was rejected|invalid module format|probe|not accepting address|device descriptor|unable to enumerate|timeout|i/o error|reset'

    {
        if [ -n "$module" ]; then
            grep -iF -- "$module" "$DIAG_KERNEL_LOG" 2>/dev/null
        fi
        if [ -n "$port" ]; then
            grep -iF -- "$port" "$DIAG_KERNEL_LOG" 2>/dev/null
        fi
    } | grep -iE -- "$pattern" | tail -n "$limit"
}

# diag_log_reason <module> <device-key>
diag_log_reason() {
    local module=$1 key=$2 lines

    if ! diag_have_logs; then
        printf 'no_log_access\n'
        return 0
    fi

    lines=$(diag_log_excerpt "$module" "$key")
    if [ -z "$lines" ]; then
        printf 'none\n'
        return 0
    fi

    if grep -qiE 'firmware|request_firmware|direct firmware load' <<<"$lines"; then
        printf 'firmware\n'
    elif grep -qiE 'unknown symbol|disagrees about version|module verification|key was rejected|invalid module format' <<<"$lines"; then
        printf 'module_mismatch\n'
    elif grep -qiE 'probe|not accepting address|device descriptor|unable to enumerate|reset|i/o error|timeout' <<<"$lines"; then
        printf 'hardware_or_probe\n'
    else
        printf 'log_error\n'
    fi
}
