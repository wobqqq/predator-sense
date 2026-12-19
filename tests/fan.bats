#!/usr/bin/env bats

load helpers

setup() { setup_fake_system; }

@test "fan shows the mode, the temperatures and the speeds" {
    run "$BIN/fan"
    [ "$status" -eq 0 ]
    [[ "$output" == *"fan mode: auto"* ]]
    [[ "$output" == *"CPU: 45C / 2100 RPM"* ]]
    [[ "$output" == *"GPU: 52C / 2300 RPM"* ]]
}

@test "fan max, auto, one speed and two speeds" {
    run "$BIN/fan" max;   [ "$status" -eq 0 ]; [ "$(sysfs devices/platform/acer-wmi/predator_sense/fan_speed)" = "100,100" ]
    run "$BIN/fan" 60;    [ "$status" -eq 0 ]; [ "$(sysfs devices/platform/acer-wmi/predator_sense/fan_speed)" = "60,60" ]
    run "$BIN/fan" 70 40; [ "$status" -eq 0 ]; [ "$(sysfs devices/platform/acer-wmi/predator_sense/fan_speed)" = "70,40" ]
    run "$BIN/fan" auto;  [ "$status" -eq 0 ]; [ "$(sysfs devices/platform/acer-wmi/predator_sense/fan_speed)" = "0,0" ]
}

@test "fan refuses speeds outside 0..100" {
    for bad in 101 -1 abc "50 200" "1.5"; do
        # shellcheck disable=SC2086
        run "$BIN/fan" $bad
        [ "$status" -eq 1 ]
    done
    [ "$(sysfs devices/platform/acer-wmi/predator_sense/fan_speed)" = "0,0" ]
}

@test "fan reports a missing write permission" {
    read_only devices/platform/acer-wmi/predator_sense/fan_speed
    run "$BIN/fan" max
    [ "$status" -eq 1 ]
    [[ "$output" == *"no write permission"* ]]
}

hw_temp() {
    echo "$2" > "$PREDATOR_SENSE_SYSFS/devices/platform/acer-wmi/hwmon/hwmon3/temp$1_input"
}

fan_speed() {
    sysfs devices/platform/acer-wmi/predator_sense/fan_speed
}

# A systemctl stand-in that reports the curve service as running.
service_running() {
    cat > "$BATS_TEST_TMPDIR/path/systemctl" <<'STUB'
#!/bin/bash
[ "$1" = "is-active" ]
STUB
    chmod +x "$BATS_TEST_TMPDIR/path/systemctl"
}

@test "fan curve keeps a cool machine quiet without the firmware" {
    hw_temp 1 40000
    hw_temp 3 40000
    PREDATOR_SENSE_CURVE_TICKS=1 run "$BIN/fan" curve run
    [ "$status" -eq 0 ]
    [[ "$output" == *"CPU 40C -> 25%   GPU 40C -> 25%"* ]]
}

@test "fan curve follows the temperature, whatever the profile" {
    hw_temp 1 70000
    hw_temp 3 92000
    for p in quiet balanced balanced-performance performance; do
        echo "$p" > "$PREDATOR_SENSE_SYSFS/firmware/acpi/platform_profile"
        PREDATOR_SENSE_CURVE_TICKS=1 run "$BIN/fan" curve run
        [ "$status" -eq 0 ]
        [[ "$output" == *"CPU 70C -> 55%   GPU 92C -> 100%"* ]]
    done
}

@test "fan curve undoes a reset made while it runs, and returns to auto when it stops" {
    hw_temp 1 80000
    # A fake sleep plays the firmware resetting the fans on a profile switch.
    cat > "$BATS_TEST_TMPDIR/path/sleep" <<STUB
#!/bin/bash
echo "0,0" > "$PREDATOR_SENSE_SYSFS/devices/platform/acer-wmi/predator_sense/fan_speed"
STUB
    chmod +x "$BATS_TEST_TMPDIR/path/sleep"
    PREDATOR_SENSE_CURVE_TICKS=2 run "$BIN/fan" curve run
    [ "$status" -eq 0 ]
    [ "$(grep -c 'CPU 80C -> 75%' <<< "$output")" -eq 2 ]
    [ "$(fan_speed)" = "0,0" ]
}

@test "fan curve slows down gradually to the idle speed" {
    hw_temp 1 90000
    # A fake sleep cools the CPU down to 40C after the first tick.
    cat > "$BATS_TEST_TMPDIR/path/sleep" <<STUB
#!/bin/bash
echo 40000 > "$PREDATOR_SENSE_SYSFS/devices/platform/acer-wmi/hwmon/hwmon3/temp1_input"
STUB
    chmod +x "$BATS_TEST_TMPDIR/path/sleep"
    PREDATOR_SENSE_CURVE_TICKS=18 run "$BIN/fan" curve run
    [ "$status" -eq 0 ]
    [[ "$output" == *"CPU 90C -> 100%"* ]]
    [[ "$output" == *"CPU 40C -> 95%"* ]]
    [[ "$output" == *"CPU 40C -> 30%"* ]]
    [[ "$output" == *"CPU 40C -> 25%"* ]]
    [[ "$output" != *"-> 0%"* ]]
}

@test "fan curve gives the fans back to the firmware when a sensor fails" {
    hw_temp 1 80000
    echo "1,1" > "$PREDATOR_SENSE_SYSFS/devices/platform/acer-wmi/predator_sense/fan_speed"
    rm "$PREDATOR_SENSE_SYSFS/devices/platform/acer-wmi/hwmon/hwmon3/temp3_input"
    PREDATOR_SENSE_CURVE_TICKS=1 run "$BIN/fan" curve run
    [ "$status" -eq 1 ]
    [[ "$output" == *"fans back to auto"* ]]
    [ "$(fan_speed)" = "0,0" ]
}

@test "fan curve reports a missing write permission" {
    read_only devices/platform/acer-wmi/predator_sense/fan_speed
    PREDATOR_SENSE_CURVE_TICKS=1 run "$BIN/fan" curve
    [ "$status" -eq 1 ]
    [[ "$output" == *"no write permission"* ]]
}

@test "fan curve runs in the foreground when the service is not running" {
    hw_temp 1 70000
    PREDATOR_SENSE_CURVE_TICKS=1 run "$BIN/fan" curve
    [ "$status" -eq 0 ]
    [[ "$output" == *"CPU 70C -> 55%"* ]]
}

@test "a manual setting pauses the curve service, and fan curve resumes it" {
    service_running
    echo curve > "$PREDATOR_SENSE_STATE/fan.mode"
    hw_temp 1 80000

    run "$BIN/fan" max
    [ "$status" -eq 0 ]
    [[ "$output" == *"fan mode: max (100/100)"* ]]
    [[ "$output" == *"fan curve: paused"* ]]
    [ "$(cat "$PREDATOR_SENSE_STATE/fan.mode")" = "manual" ]

    # The paused service leaves the manual speed alone, also when it stops.
    PREDATOR_SENSE_CURVE_TICKS=1 run "$BIN/fan" curve run
    [ "$status" -eq 0 ]
    [ "$(fan_speed)" = "100,100" ]

    run "$BIN/fan" curve
    [ "$status" -eq 0 ]
    [[ "$output" == *"fan curve: on"* ]]
    [ "$(cat "$PREDATOR_SENSE_STATE/fan.mode")" = "curve" ]

    run "$BIN/fan"
    [[ "$output" == *"fan mode: curve"* ]]
}

@test "fan auto hands the fans to the firmware and keeps the curve paused" {
    service_running
    echo curve > "$PREDATOR_SENSE_STATE/fan.mode"
    echo "60,60" > "$PREDATOR_SENSE_SYSFS/devices/platform/acer-wmi/predator_sense/fan_speed"
    run "$BIN/fan" auto
    [ "$status" -eq 0 ]
    [ "$(fan_speed)" = "0,0" ]
    [ "$(cat "$PREDATOR_SENSE_STATE/fan.mode")" = "manual" ]
}
