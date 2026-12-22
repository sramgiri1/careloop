#!/bin/bash
# Run from a full checkout. Never accept a caller-supplied destination.
set -euo pipefail
umask 077
cd "$(dirname "$0")/../ios"
fail() { echo "$*" >&2; exit 1; }
[[ $# == 0 ]] || fail "Usage: scripts/check-planner.sh"
[[ -f CareLoop/Resources/Info.plist ]] || fail "Full checkout required (missing CareLoop/Resources/Info.plist)."
for tool in xcrun xcodebuild python3; do
    command -v "$tool" >/dev/null || fail "Missing $tool. Use a Mac with Xcode and Python 3."
done

run=$(mktemp -d "${TMPDIR:-/tmp}/CareLoopPlanner.XXXXXXXX")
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
methods=(test_plannerReceiverWeek test_organizerHomeShowsReceiverCardsAndQuickActions test_caregiverHomeShowsScopedDashboard test_receiverCanCompleteNextTaskFromHome test_organizerPendingTaskDeepLinkOpensTaskBoard test_newTaskBlocksInactiveCareReceiverUntilActivation test_organizerCanCreateRecurringTaskForPremiumReceiver)
for method in "${methods[@]}"; do
    filters+=("-only-testing:CareLoopUITests/CareLoopUITests/$method")
done
if [[ "${CARELOOP_FULL_REGRESSION:-0}" == 1 ]]; then
    filters=(-only-testing:CareLoopTests -only-testing:CareLoopUITests)
    methods=()
    while read -r method; do methods+=("$method"); done < <(
      sed -nE 's/^[[:space:]]*func (test[[:alnum:]_]+)\(.*/\1/p' CareLoopUITests/CareLoopUITests.swift
    )
    [[ ${#methods[@]} -ge 49 ]] || fail "Unexpected UI test inventory"
    echo "Running all ${#methods[@]} UI cases and unit tests"
fi
xcodebuild test -project CareLoop.xcodeproj -scheme CareLoop -configuration Debug \
  -destination "platform=iOS Simulator,id=$device" -parallel-testing-enabled NO \
  -derivedDataPath "$run/DerivedData" "${filters[@]}" 2>&1 | tee "$run/test.log"
for method in testOpenOrderAndExclusions testLocalWeekAcrossClockChange "${methods[@]}"; do
    grep -E "Test [Cc]ase .*[^[:alnum:]_]${method}[^[:alnum:]_].*passed" "$run/test.log" >/dev/null || fail "Missing pass for $method"
done

# Keep only explicit, named screenshots from the disposable CI test fixtures.
if [[ "${GITHUB_ACTIONS:-}" == true && "${CARELOOP_FULL_REGRESSION:-}" == 1 ]]; then
    bundle=$(find "$run/DerivedData/Logs/Test" -name '*.xcresult' -type d -print -quit)
    xcrun xcresulttool export attachments --path "$bundle" --output-path "$run/images"
    python3 ../scripts/planner-gallery.py "$run/images" "$RUNNER_TEMP/planner-gallery" "$runtime" "$model"
fi
