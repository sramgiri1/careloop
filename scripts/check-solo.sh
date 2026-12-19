#!/bin/bash
# Run from a full checkout. Never accept a caller-supplied destination.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../ios"
fail() { echo "$*" >&2; exit 1; }
[[ $# == 0 ]] || fail "Usage: scripts/check-solo.sh"
[[ -f CareLoop/Resources/Info.plist ]] || fail "Full checkout required (missing CareLoop/Resources/Info.plist)."
for tool in xcrun xcodebuild python3; do
    command -v "$tool" >/dev/null || fail "Missing $tool. Use a Mac with Xcode and Python 3."
done

run=$(mktemp -d "${TMPDIR:-/tmp}/CareLoopSolo.XXXXXXXX")
echo "Test artifacts: $run"
xcodebuild -version
inventory=$(xcrun simctl list -j)
# Reuse only a compatible model and runtime. Never select an existing UDID.
python3 - 3<<< "$inventory" > "$run/model" <<'PY'
import json, sys
with open(3) as f:
    inventory = json.load(f)
def version(rt):
    return tuple(map(int, rt["version"].split(".")))
runtimes = [rt for rt in inventory["runtimes"]
            if rt["isAvailable"] and ".iOS-" in rt["identifier"] and version(rt) >= (16,)]
for rt in sorted(runtimes, key=version, reverse=True):
    runtime = rt["identifier"]
    models = [device.get("deviceTypeIdentifier", "")
              for device in inventory["devices"].get(runtime, []) if device["isAvailable"]]
    models.extend(model["identifier"] for model in rt.get("supportedDeviceTypes", []))
    for model in models:
        if ".iPhone-" in model:
            print(runtime, model)
            sys.exit(0)
sys.exit("Install an available iOS 16+ simulator runtime and compatible iPhone model.")
PY
read -r runtime model < "$run/model"
echo "$runtime $model"
device=""
cleanup() {
    local status=$?
    trap - EXIT
    if [[ -n "$device" ]]; then
        xcrun simctl shutdown "$device" >/dev/null 2>&1 || true
        if ! xcrun simctl delete "$device"; then
            echo "Cleanup failed for disposable simulator $device" >&2
            status=1
        fi
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP
created=$(xcrun simctl create "${run##*/}" "$model" "$runtime")
[[ "$created" =~ ^[[:xdigit:]]{8}(-[[:xdigit:]]{4}){3}-[[:xdigit:]]{12}$ ]] || fail "Invalid simulator ID"
device=$created
echo "Disposable simulator $device"
xcrun simctl bootstatus "$device" -b

filters=(-only-testing:CareLoopTests)
methods=()
while read -r method; do
    methods+=("$method")
    filters+=("-only-testing:CareLoopUITests/CareLoopUITests/$method")
done < <(sed -nE 's/^[[:space:]]*func (test(Private|Solo)[[:alnum:]_]+)\(.*/\1/p' CareLoopUITests/CareLoopUITests.swift)
[[ ${#methods[@]} -gt 0 ]] || fail "Missing private UI tests"
for source in CareLoopTests/Solo*Tests.swift; do
    [[ -f "$source" ]] || fail "Missing solo unit tests"
    while read -r method; do
        methods+=("$method")
    done < <(sed -nE 's/^[[:space:]]*func (test[[:alnum:]_]+)\(.*/\1/p' "$source")
done
xcodebuild test -project CareLoop.xcodeproj -scheme CareLoop -configuration Debug \
    -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO \
    -derivedDataPath "$run/DerivedData" -resultBundlePath "$run/Solo.xcresult" \
    "${filters[@]}" 2>&1 | tee "$run/test.log"
# Xcode can exit successfully when a test target is missing from the scheme.
for test in testInitialRouteAcrossSessionAndPreferenceStates "${methods[@]}"; do
    grep -E "Test [Cc]ase .*[^[:alnum:]_]${test}[^[:alnum:]_].*passed" "$run/test.log" >/dev/null \
        || fail "No recorded pass for $test. Check scheme membership and the result bundle."
done
