#!/usr/bin/env bats
#
# Unit tests for the health sampler temperature collection.

setup() {
    REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
    SAMPLER="$REPO_ROOT/kayra-os/rootfs/usr/libexec/kayra-health-sampler/sampler.sh"
    TMP="$BATS_TEST_TMPDIR"
    mkdir -p "$TMP/run" "$TMP/proc" "$TMP/sys/devices/system/cpu" \
        "$TMP/sys/class/net"

    printf '0-3\n' >"$TMP/sys/devices/system/cpu/online"
    printf '100.00 100.00\n' >"$TMP/proc/uptime"
    printf 'cpu  100 0 100 800 0 0 0 0 0 0\n' >"$TMP/proc/stat"
    printf '0.00 0.00 0.00 1/1 1\n' >"$TMP/proc/loadavg"
    printf 'MemTotal:       2000000 kB\nMemAvailable:   1500000 kB\nSwapTotal:      0 kB\nSwapFree:       0 kB\n' \
        >"$TMP/proc/meminfo"
}

add_hwmon_temp() {  # add_hwmon_temp <name> <millidegrees>
    local dir="$TMP/sys/class/hwmon/hwmon$2"
    mkdir -p "$dir"
    printf '%s\n' "$1" >"$dir/name"
    printf '%s\n' "$3" >"$dir/temp1_input"
}

add_thermal_zone() {  # add_thermal_zone <index> <type> <millidegrees>
    local dir="$TMP/sys/class/thermal/thermal_zone$1"
    mkdir -p "$dir"
    printf '%s\n' "$2" >"$dir/type"
    printf '%s\n' "$3" >"$dir/temp"
}

run_sampler() {
    KAYRA_HEALTH_RUN_DIR="$TMP/run" \
    KAYRA_HEALTH_PROC_ROOT="$TMP/proc" \
    KAYRA_HEALTH_SYS_ROOT="$TMP/sys" \
    KAYRA_HEALTH_DEFAULTS_FILE="$REPO_ROOT/kayra-os/rootfs/etc/default/kayra.conf" \
    KAYRA_HEALTH_OVERRIDE_FILE="$TMP/no-override.conf" \
    KAYRA_HEALTH_LOGGER=/bin/true \
    KAYRA_HEALTH_ONCE=1 \
    run bash "$SAMPLER"
}

@test "sampler reports the hottest of coretemp and x86_pkg_temp" {
    add_hwmon_temp coretemp 0 50000
    add_thermal_zone 0 x86_pkg_temp 60000
    add_thermal_zone 1 acpitz 40000

    run_sampler
    [ "$status" -eq 0 ]
    [ "$(jq -r '.temp.cpu_c' "$TMP/run/state.json")" = "60" ]
    [ "$(jq -r '.temp.max_c' "$TMP/run/state.json")" = "60" ]
}

@test "sampler uses coretemp when no thermal zone is hotter" {
    add_hwmon_temp coretemp 0 45000
    add_thermal_zone 0 acpitz 30000

    run_sampler
    [ "$status" -eq 0 ]
    [ "$(jq -r '.temp.cpu_c' "$TMP/run/state.json")" = "45" ]
}

@test "sampler still falls back to thermal zones without hwmon" {
    add_thermal_zone 0 x86_pkg_temp 55000

    run_sampler
    [ "$status" -eq 0 ]
    [ "$(jq -r '.temp.cpu_c' "$TMP/run/state.json")" = "55" ]
}
