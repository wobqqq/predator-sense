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

@test "fan curve leaves a cool machine to the firmware" {
    PREDATOR_SENSE_CURVE_TICKS=1 run "$BIN/fan" curve
    [ "$status" -eq 0 ]
    [[ "$output" != *"->"* ]]
    [ "$(sysfs devices/platform/acer-wmi/predator_sense/fan_speed)" = "0,0" ]
}

@test "fan curve follows the temperature, whatever the profile" {
    hw_temp 1 70000
    hw_temp 3 92000
    for p in quiet balanced performance; do
        echo "$p" > "$PREDATOR_SENSE_SYSFS/firmware/acpi/platform_profile"
        PREDATOR_SENSE_CURVE_TICKS=1 run "$BIN/fan" curve
        [ "$status" -eq 0 ]
        [[ "$output" == *"CPU 70C -> 55%   GPU 92C -> 100%"* ]]
    done
}

@test "fan curve undoes a reset made while it runs, and returns to auto when it stops" {
    hw_temp 1 80000
    PREDATOR_SENSE_CURVE_INTERVAL=0 PREDATOR_SENSE_CURVE_TICKS=3 run "$BIN/fan" curve
    [ "$status" -eq 0 ]
    [[ "$output" == *"CPU 80C -> 75%"* ]]
    [ "$(sysfs devices/platform/acer-wmi/predator_sense/fan_speed)" = "0,0" ]
}

@test "fan curve slows down gradually and hands back to the firmware" {
    hw_temp 1 90000
    # A fake sleep cools the CPU down to 40C after the first tick.
    cat > "$BATS_TEST_TMPDIR/path/sleep" <<STUB
#!/bin/bash
echo 40000 > "$PREDATOR_SENSE_SYSFS/devices/platform/acer-wmi/hwmon/hwmon3/temp1_input"
STUB
    chmod +x "$BATS_TEST_TMPDIR/path/sleep"
    PREDATOR_SENSE_CURVE_TICKS=18 run "$BIN/fan" curve
    [ "$status" -eq 0 ]
    [[ "$output" == *"CPU 90C -> 100%"* ]]
    [[ "$output" == *"CPU 40C -> 95%"* ]]
    [[ "$output" == *"CPU 40C -> 35%"* ]]
    [[ "$output" == *"CPU 40C -> 0%"* ]]
    [[ "$output" == *"CPU 40C -> 30%"* ]]
}

@test "fan curve gives the fans back to the firmware when a sensor fails" {
    hw_temp 1 80000
    echo "1,1" > "$PREDATOR_SENSE_SYSFS/devices/platform/acer-wmi/predator_sense/fan_speed"
    rm "$PREDATOR_SENSE_SYSFS/devices/platform/acer-wmi/hwmon/hwmon3/temp3_input"
    PREDATOR_SENSE_CURVE_TICKS=1 run "$BIN/fan" curve
    [ "$status" -eq 1 ]
    [[ "$output" == *"fans back to auto"* ]]
    [ "$(sysfs devices/platform/acer-wmi/predator_sense/fan_speed)" = "0,0" ]
}

@test "fan curve reports a missing write permission" {
    read_only devices/platform/acer-wmi/predator_sense/fan_speed
    PREDATOR_SENSE_CURVE_TICKS=1 run "$BIN/fan" curve
    [ "$status" -eq 1 ]
    [[ "$output" == *"no write permission"* ]]
}
