#!/bin/bash
# Only run on a disposable hosted macOS runner; writes Watt's fixture preferences
# and exercises the production app and public signed update end to end.
set -euo pipefail
if [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_ENVIRONMENT:-}" != github-hosted || "${RUNNER_OS:-}" != macOS ]]; then
  echo 'This diagnostic must run on a disposable hosted macOS runner.' >&2
  exit 2
fi
if pgrep -x Watt >/dev/null; then echo 'Watt already active; refuse'; exit 2; fi
umask 077
mkdir -p "${HOME}/Applications"
root="$(mktemp -d "${HOME}/Applications/Watt-public-upgrade.XXXXXXXX")"
app="${root}/Watt.app"
cleanup() {
  # The hosted machine is disposable. Terminate only the particular installed executable.
  for pid in $(pgrep -x Watt || true); do
    if [[ "$(ps -p "${pid}" -o comm= | sed 's/^ *//')" == "${app}/Contents/MacOS/Watt" ]]; then
      kill "${pid}" 2>/dev/null || true
    fi
  done
  rm -rf "${root}"
}
trap cleanup EXIT
curl -fsSL --retry 3 'https://github.com/ben-ranford/watt/releases/download/v1.5.1/Watt-1.5.1.zip' -o "${root}/previous.zip"
ditto -x -k "${root}/previous.zip" "${root}"
function cdhash() { codesign -dv --verbose=4 "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
function version() { /usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$1/Contents/Info.plist"; }
test "$(version "${app}")" = 1005001
test "$(cdhash "${app}")" = dc8828911cb4a76c1f620cb0616e7ef1fd05d104
codesign --verify --deep --strict --all-architectures "${app}"
xcrun stapler validate "${app}"
spctl --assess --type execute -vv "${app}"
if [[ -f /Library/PrivilegedHelperTools/io.github.ben-ranford.watt.helper ]]; then echo 'Unexpected helper installed'; exit 1; fi
python3 - <<'PY'
import json, subprocess
bundle='io.github.ben-ranford.watt'
payload={'displayMode':'Draw','showSymbol':True,'updateInterval':'Every 2 seconds','smoothReadings':True,'componentReadings':False,'chargerNotification':False,'fullyChargedNotification':False,'openAtLogin':False,'checkForUpdatesAutomatically':False,'selectedComponents':['CPU','GPU'],'theme':'standard','onboarding':{'checkpoint':'livePanel','completed':True,'helperOptIn':False}}
subprocess.check_call(['defaults','write',bundle,'preferences.v1','-data',json.dumps(payload,separators=(',',':')).encode().hex()])
# Existing production preference: install an offered update automatically,
# while the manual check still bypasses the public staged rollout.
subprocess.check_call(['defaults','write',bundle,'update.automatic-install.v1','-data','74727565'])
PY
started="$(date '+%Y-%m-%d %H:%M:%S')"
open -n -g "${app}"
for i in {1..50}; do
  old_pid="$(pgrep -x Watt || true)"
  if [[ -n "${old_pid}" ]]; then break; fi
  sleep 0.2
done
test -n "${old_pid}"
test "$(ps -p "${old_pid}" -o comm= | sed 's/^ *//')" = "${app}/Contents/MacOS/Watt"
echo "Old installed build 1005001 CDHash=$(cdhash "${app}") PID=${old_pid}"
# Ordinary launch presents Settings with completed onboarding. Locate the actual
# production button by its accessibility identifier, or its exact native name.
cat > "${root}/check.applescript" <<'APPLESCRIPT'
on run argv
    set pidToCheck to (item 1 of argv) as integer
    with timeout of 12 seconds
        tell application "System Events"
            set targetProcess to first application process whose unix id is pidToCheck
            tell targetProcess
                set frontmost to true
                log ("AX windows: " & (count of windows))
                repeat with w in (get windows)
                    set windowTitle to (get name of w) as text
                    log {"window", windowTitle}
                    if windowTitle is in {"Watt? Settings", "Settings"} then
                        set children to get entire contents of w
                        log {"AX descendants before scroll", count of children}
                        repeat with e in children
                            try
                                if role of e is "AXScrollBar" and value of attribute "AXOrientation" of e is "AXVerticalOrientation" then set value of e to 1.0
                            end try
                        end repeat
                        delay 0.5
                        set children to get entire contents of w
                        log {"AX descendants after scroll", count of children}
                        repeat with e in children
                            set elementRole to ""
                            set elementName to ""
                            set elementID to ""
                            try
                                set elementRole to (get role of e) as text
                            end try
                            try
                                set elementName to (get name of e) as text
                            end try
                            try
                                set elementID to (get value of attribute "AXIdentifier" of e) as text
                            end try
                            if elementRole is "AXButton" or elementID starts with "settings." then
                                log {elementRole, elementName, elementID}
                            end if
                            if elementRole is "AXButton" and (elementID is "settings.checkForUpdatesNow" or elementName is in {"Check for Updates Now", "Check for Updates"}) then
                                try
                                    if enabled of e then
                                        perform action "AXPress" of e
                                        return "manual check pressed"
                                    end if
                                on error
                                    try
                                        click e
                                        return "manual check pressed"
                                    end try
                                end try
                            end if
                        end repeat
                    end if
                end repeat
            end tell
        end tell
    end timeout
    error "enabled Settings check action not found"
end run
APPLESCRIPT
pressed=false
for i in {1..12}; do
  if osascript "${root}/check.applescript" "${old_pid}" > "${root}/click.log" 2>&1; then
    pressed=true; break
  fi
  if [[ "${i}" == 3 ]]; then open "${app}"; fi
  sleep 1
done
cat "${root}/click.log"
test "${pressed}" = true
# Closing Settings (and only Settings) permits an unattended install to resume
# if the production router is waiting for a visible surface to disappear.
osascript - "${old_pid}" >/dev/null 2>&1 <<'APPLESCRIPT' || true
on run argv
    set wanted to item 1 of argv as integer
    tell application "System Events"
        set targetProcess to first application process whose unix id is wanted
        tell targetProcess
            repeat with w in (get windows)
                if name of w is in {"Watt? Settings", "Settings"} and value of attribute "AXSubrole" of w is "AXStandardWindow" then
                    click value of attribute "AXCloseButton" of w
                end if
            end repeat
        end tell
    end tell
end run
APPLESCRIPT
new_pid=""
for i in {1..180}; do
  if [[ -f "${app}/Contents/Info.plist" ]] && [[ "$(version "${app}" 2>/dev/null || true)" == 1005002 ]]; then
    new_pid="$(pgrep -x Watt || true)"
    if [[ -n "${new_pid}" && "${new_pid}" != "${old_pid}" ]] && [[ "$(ps -p "${new_pid}" -o comm= | sed 's/^ *//')" == "${app}/Contents/MacOS/Watt" ]]; then break; fi
  fi
  sleep 1
done
/usr/bin/log show --start "${started}" --style compact --predicate 'subsystem == "io.github.ben-ranford.watt" AND ((category == "updates" AND (eventMessage CONTAINS "update check start" OR eventMessage CONTAINS "update check outcome" OR eventMessage CONTAINS "update request start" OR eventMessage CONTAINS "update finish" OR eventMessage CONTAINS "update response" OR eventMessage CONTAINS "classified" OR eventMessage CONTAINS "cleared installed")) OR (category == "intents" AND (eventMessage CONTAINS "keeper pid=" OR eventMessage CONTAINS "launch pid=")))' > "${root}/evidence.log"
cat "${root}/evidence.log"
grep -q 'update check start manual' "${root}/evidence.log"
grep -q 'update check outcome offer' "${root}/evidence.log"
test "$(version "${app}")" = 1005002
test -n "${new_pid}" && test "${new_pid}" != "${old_pid}"
test "$(ps -p "${new_pid}" -o comm= | sed 's/^ *//')" = "${app}/Contents/MacOS/Watt"
test "$(cdhash "${app}")" = 49c125528e7471f5d5253b67306f59b5ea647ecd
codesign --verify --deep --strict --all-architectures "${app}"
xcrun stapler validate "${app}"
spctl --assess --type execute -vv "${app}"
grep -q "keeper pid=${new_pid}" "${root}/evidence.log"
# Confirm selected preference values survived the real installer/relaunch.
python3 - <<'PY'
import json, plistlib, subprocess
prefs=plistlib.loads(subprocess.check_output(['defaults','export','io.github.ben-ranford.watt','-']))
payload=json.loads(prefs['preferences.v1'])
for key, expected in {'displayMode':'Draw','showSymbol':True,'updateInterval':'Every 2 seconds','smoothReadings':True,'componentReadings':False,'openAtLogin':False,'checkForUpdatesAutomatically':False,'theme':'standard'}.items():
    assert payload.get(key)==expected, (key,payload.get(key),expected)
assert payload['onboarding']['completed'] is True
print('Selected preferences and completed onboarding preserved.')
PY
# The real production status item must open its panel after relaunch.
osascript - "${new_pid}" <<'APPLESCRIPT'
on run argv
    set wanted to item 1 of argv as integer
    tell application "System Events"
        set targetProcess to first application process whose unix id is wanted
        tell targetProcess
            repeat with w in (get windows)
                if name of w is in {"Watt? Settings", "Settings"} then
                    try
                        click value of attribute "AXCloseButton" of w
                    end try
                end if
            end repeat
            if (count of menu bars) < 2 then error "status menu unavailable"
            click menu bar item 1 of menu bar 2
        end tell
    end tell
end run
APPLESCRIPT
sleep 2
/usr/bin/log show --start "${started}" --style compact --predicate "processID == ${new_pid} AND eventMessage CONTAINS 'status panel shown=true'" > "${root}/panel.log"
cat "${root}/panel.log"
grep -q 'status panel shown=true' "${root}/panel.log"
echo "PASS: actual production public signed update, new running build 1005002 PID=${new_pid} CDHash=$(cdhash "${app}"); preferences and panel verified."
