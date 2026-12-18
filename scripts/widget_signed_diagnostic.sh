#!/bin/bash
# Disposable hosted Mac only. Exercise actual Notification Center installation;
# keep evidence separate from test previews and never fabricate telemetry.
set -euo pipefail
if [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_ENVIRONMENT:-}" != github-hosted || "${RUNNER_OS:-}" != macOS ]]; then
  echo 'This diagnostic must run on a disposable hosted macOS runner.' >&2
  exit 2
fi
if pgrep -x Watt >/dev/null; then echo 'Watt already active; refuse'; exit 2; fi
umask 077
mkdir -p "${HOME}/Applications" "${RUNNER_TEMP}/watt-widget-evidence"
root="$(mktemp -d "${HOME}/Applications/Watt-widget.XXXXXXXX")"
evidence="${RUNNER_TEMP}/watt-widget-evidence"
app="${root}/Watt.app"
widget="${app}/Contents/PlugIns/WattPowerWidget.appex"
cleanup() {
  for pid in $(pgrep -x Watt || true); do
    if [[ "$(ps -p "${pid}" -o comm= | sed 's/^ *//')" == "${app}/Contents/MacOS/Watt" ]]; then
      kill "${pid}" 2>/dev/null || true
    fi
  done
  rm -rf "${root}"
}
trap cleanup EXIT
# Only the immutable artifact from the already successful candidate run.
gh run download 50257802787 --repo ben-ranford/watt --name Watt-app-pr --dir "${root}/download"
echo "42643481f3f77415fd993a43ce1ef422ece2d93f510f7bd068ca59a28b643329  ${root}/download/Watt.app.zip" | shasum -a 256 -c -
ditto -x -k "${root}/download/Watt.app.zip" "${root}"
function cdhash() { codesign -dv --verbose=4 "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
test "$(cdhash "${app}")" = 1de471563707a1937ae8aa4a09973234e7aa74a0
test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "${app}/Contents/Info.plist")" = 1006000
codesign --verify --deep --strict --all-architectures "${app}"
xcrun stapler validate "${app}"
spctl --assess --type execute -vv "${app}"
test -d "${widget}"
codesign --verify --strict "${widget}"
# Launch with real system telemetry, no test fixture switch, no helper.
python3 - <<'PY'
import json, subprocess
payload={'displayMode':'Draw','showSymbol':True,'updateInterval':'Every 2 seconds','smoothReadings':True,'componentReadings':False,'chargerNotification':False,'fullyChargedNotification':False,'openAtLogin':False,'checkForUpdatesAutomatically':False,'selectedComponents':['CPU','GPU'],'theme':'standard','onboarding':{'checkpoint':'livePanel','completed':True,'helperOptIn':False}}
subprocess.check_call(['defaults','write','io.github.ben-ranford.watt','preferences.v1','-data',json.dumps(payload,separators=(',',':')).encode().hex()])
PY
open -n -g "${app}"
for i in {1..30}; do
  pid="$(pgrep -x Watt || true)"
  if [[ -n "${pid}" ]]; then break; fi
  sleep 1
done
test -n "${pid}"
test "$(ps -p "${pid}" -o comm= | sed 's/^ *//')" = "${app}/Contents/MacOS/Watt"
for i in {1..20}; do
  pluginkit -m -A -D -v -i io.github.ben-ranford.watt.widget > "${evidence}/registration.log"
  if grep -Fq "${widget}" "${evidence}/registration.log"; then break; fi
  sleep 1
done
cat "${evidence}/registration.log"
grep -Fq "${widget}" "${evidence}/registration.log"
# Use the publicly documented UI path in the real OS, via System Events
# accessibility (the hosted runner's System Events access is already exercised
# by the signed public-update diagnostic). Fail if the expected control is absent.
cat > "${root}/widget.applescript" <<'APPLESCRIPT'
on run argv
    set operation to item 1 of argv
    set namesWanted to items 2 thru -1 of argv
    with timeout of 20 seconds
        tell application "System Events"
            if operation is "clock" then
                tell application process "ControlCenter"
                    repeat with mb in menu bars
                        repeat with e in menu bar items of mb
                            set elementID to ""
                            try
                                set elementID to (value of attribute "AXIdentifier" of e) as text
                            end try
                            log {"menu", name of e, elementID}
                            if elementID contains "Clock" or elementID contains "clock" then
                                click e
                                return "clock clicked"
                            end if
                        end repeat
                    end repeat
                end tell
                error "Clock menu item not found"
            end if
            repeat with processName in {"NotificationCenter", "Notification Center", "ControlCenter", "Control Center", "WindowManager", "Dock", "WidgetKit", "WidgetRenderer", "WidgetGallery", "Widget Gallery"}
                if exists application process (processName as text) then
                    tell application process (processName as text)
                        repeat with w in windows
                            log {"window", processName, name of w}
                            set children to entire contents of w
                            repeat with e in children
                                set n to ""
                                set d to ""
                                set r to ""
                                set v to ""
                                set identifier to ""
                                set px to 0
                                set py to 0
                                set sw to 0
                                set sh to 0
                                try
                                    set n to name of e as text
                                end try
                                try
                                    set d to description of e as text
                                end try
                                try
                                    set r to role of e as text
                                end try
                                try
                                    set v to value of e as text
                                end try
                                try
                                    set identifier to value of attribute "AXIdentifier" of e as text
                                end try
                                try
                                    set {px, py} to position of e
                                    set {sw, sh} to size of e
                                end try
                                log ("AX|" & processName & "|" & r & "|" & px & "|" & py & "|" & sw & "|" & sh & "|" & n & "|" & d & "|" & v & "|" & identifier)
                                if operation is "search" and (r is "AXTextField" or r is "AXSearchField") and (n contains "Search" or d contains "Search" or identifier contains "search" or identifier contains "Search") then
                                    click e
                                    keystroke "Watt"
                                    return "search entered"
                                end if
                                if operation is "click" and (n is in namesWanted or d is in namesWanted) then
                                    if r is in {"AXButton", "AXRow", "AXCell", "AXGroup", "AXStaticText", "AXImage"} then
                                        try
                                            perform action "AXPress" of e
                                        on error
                                            click e
                                        end try
                                        return {"clicked", n, d}
                                    end if
                                end if
                            end repeat
                        end repeat
                    end tell
                end if
            end repeat
        end tell
    end timeout
    if operation is "dump" then return "dump complete"
    error "Expected control not found"
end run
APPLESCRIPT
# Swift Vision OCR records only pixels from the disposable runner's actual UI.
cat > "${root}/ocr.swift" <<'SWIFT'
import Foundation
import Vision
import AppKit
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
try VNImageRequestHandler(url: url).perform([request])
for observation in request.results ?? [] {
    if let candidate = observation.topCandidates(1).first {
        let rect = observation.boundingBox
        print(String(format: "%.3f %.3f %.3f %.3f %@", rect.minX, rect.minY, rect.width, rect.height, candidate.string))
    }
}
SWIFT
swiftc "${root}/ocr.swift" -o "${root}/ocr"
# The preceding diagnostic captured a 1024x768 hosted desktop with the clock
# at (945, 14). System Events exposed no clock AX element on that OS. Restrict
# the coordinate fallback to that exact single-display geometry.
cat > "${root}/click-clock.swift" <<'SWIFT'
import CoreGraphics
import Foundation
let display = CGMainDisplayID()
let bounds = CGDisplayBounds(display)
guard CGDisplayIsActive(display) != 0, bounds.origin == .zero,
      bounds.width == 1024, bounds.height == 768,
      CGDisplayPixelsWide(display) == 1024, CGDisplayPixelsHigh(display) == 768 else {
    print("Unexpected hosted desktop geometry; refuse coordinate click")
    exit(2)
}
let point = CGPoint(x: 945, y: 14)
guard let down = CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left),
      let up = CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left) else { exit(3) }
down.post(tap: .cghidEventTap)
up.post(tap: .cghidEventTap)
SWIFT
swiftc "${root}/click-clock.swift" -o "${root}/click-clock"
capture() {
  screencapture -x "${evidence}/$1.png"
  if ! "${root}/ocr" "${evidence}/$1.png" > "${evidence}/$1.ocr" 2> "${evidence}/$1.ocr-error"; then
    echo "Vision OCR unavailable for $1; retaining original screenshot and independent AX evidence"
    : > "${evidence}/$1.ocr"
  fi
  cat "${evidence}/$1.ocr"
  osascript "${root}/widget.applescript" dump ignored > "${evidence}/$1.dump.ax" 2>&1 || true
}
ui() {
  stage="$1"; shift
  local success=false
  for i in {1..4}; do
    if osascript "${root}/widget.applescript" "$@" > "${evidence}/${stage}.ax" 2>&1; then success=true; break; fi
    sleep 2
  done
  cat "${evidence}/${stage}.ax"
  if [[ "${success}" == false && "$1" == clock ]]; then
    capture "${stage}-before-coordinate"
    if "${root}/click-clock" > "${evidence}/${stage}.coordinate.log" 2>&1; then success=true; fi
    cat "${evidence}/${stage}.coordinate.log"
  fi
  sleep 2
  capture "${stage}"
  test "${success}" = true
}
# Close only Watt Settings if the app opened it.
osascript - "${pid}" <<'APPLESCRIPT'
on run argv
    set wanted to item 1 of argv as integer
    tell application "System Events"
        tell (first application process whose unix id is wanted)
            repeat with w in windows
                if name of w is in {"Watt? Settings", "Settings"} then
                    try
                        click value of attribute "AXCloseButton" of w
                    end try
                end if
            end repeat
        end tell
    end tell
end run
APPLESCRIPT
# Wait for the host's genuine snapshot. The file is read only for exact
# correlation with the installed widget's rendered data, never written.
snapshot="${HOME}/Library/Group Containers/GUT4TJFVQ2.io.github.ben-ranford.watt.widget/power-snapshot-v1.json"
for i in {1..45}; do
  if [[ -s "${snapshot}" ]]; then break; fi
  sleep 1
done
test -s "${snapshot}"
python3 - "${snapshot}" "${evidence}/host-snapshot.json" <<'PY'
import json, sys, time
with open(sys.argv[1]) as f:
    snapshot=json.load(f)
assert snapshot['version']==1 and 0 <= time.time()-978307200-snapshot['timestamp'] < 120
assert isinstance(snapshot['title'], str) and snapshot['title']
assert isinstance(snapshot['showsWatts'], bool)
assert snapshot.get('value') is None or isinstance(snapshot['value'], str)
percentage = snapshot.get('batteryPercentage')
assert percentage is None or (type(percentage) is int and 0 <= percentage <= 100)
if not snapshot.get('value') and percentage is None:
    assert snapshot['showsWatts'], 'no-numeric check requires widget to display No reading'
    print('Hosted snapshot is fresh and valid but contains no numeric telemetry.')
with open(sys.argv[2], 'w') as f:
    json.dump(snapshot, f)
PY
ui notification clock ignored
ui edit click 'Edit Widgets'
ui search search ignored
ui source click 'Watt?' 'Watt? Power' 'Watt'
# Apple's gallery uses the preview or the associated Add button to install.
# Exact labels only; if this OS has a different AX representation, preserve
# the screenshot/AX tree and stop rather than claim a pass.
ui add click 'Add Power' 'Add Widget' 'Power'
ui done click 'Done'
# Stop the host before validating, to prove the independent WidgetKit view
# continues to read the last fresh production snapshot.
kill "${pid}"
for i in {1..20}; do
  if ! kill -0 "${pid}" 2>/dev/null; then break; fi
  sleep 1
done
if kill -0 "${pid}" 2>/dev/null; then exit 1; fi
sleep 4
# The gallery may close Notification Center, so if its widget is not visible,
# toggle the clock once and inspect again.
capture installed
if ! grep -Fq 'Watt?' "${evidence}/installed.ocr" && ! grep -Fq 'Watt?' "${evidence}/installed.dump.ax"; then
  ui reopened clock ignored
  capture installed
fi
osascript "${root}/widget.applescript" dump ignored > "${evidence}/installed.ax" 2>&1 || true
python3 - "${evidence}" <<'PY'
import json, pathlib, re, sys, time
root=pathlib.Path(sys.argv[1])
s=json.loads((root/'host-snapshot.json').read_text())
assert s['version']==1 and 0 <= time.time()-978307200-s['timestamp'] < 1800, 'recorded host snapshot expired'
ocr=[line.split(maxsplit=4) for line in (root/'installed.ocr').read_text().splitlines()]
lines=[(float(x),float(y),float(w),float(h),text) for x,y,w,h,text in ocr]
if not lines:
    # Use rendered accessibility leaves with screen positions if the hosted VM
    # cannot execute Vision. Ignore other roles and invalid/screenless geometry.
    for record in (root/'installed.dump.ax').read_text().splitlines():
        fields=record.split('AX|',1)[-1].split('|')
        if len(fields)!=10 or fields[1] not in {'AXStaticText','AXHeading'}:
            continue
        _, role, xx, yy, ww, hh, n, d, v, _=fields
        try:
            x,y,w,h=map(float,(xx,yy,ww,hh))
        except ValueError:
            continue
        if not (0<=x<1024 and 0<=y<768 and w>0 and h>0):
            continue
        for text in dict.fromkeys((n,d,v)):
            if text:
                lines.append((x/1024,(768-y-h)/768,w/1024,h/768,text.strip()))
# Same small card only: nearby line must match the original actual snapshot.
# A broad label match elsewhere on the screen is insufficient.
normalize=lambda x: re.sub(r'\s+', '', x).replace('−','-').replace('–','-')
expected=[str(s['value'])] if s.get('value') else []
if s.get('batteryPercentage') is not None:
    expected.append(str(s['batteryPercentage'])+'%')
for x,y,w,h,txt in lines:
    if 'Watt?' not in txt:
        continue
    nearby=[t for xx,yy,ww,hh,t in lines if abs(xx-x)<.12 and 0<y-yy<.26]
    if expected:
        if any(normalize(v) == normalize(t) for v in expected for t in nearby):
            print('PASS: signed candidate registered and installed; after host exit, widget renders matching numeric host telemetry:', expected)
            (root/'result.txt').write_text('numeric-host-snapshot-match\n')
            break
        continue
    # On battery-less hosted machines the genuine system reading can contain
    # no numerical telemetry. Only a snapshot-backed card has the title and
    # relative date; a placeholder instead invites the user to open Watt.
    title_visible = any(normalize(t).casefold() == normalize(s['title']).casefold() for t in nearby)
    no_reading = any(normalize(t).casefold() == 'noreading' for t in nearby)
    relative_time_visible = any(
        re.search(r'\b(?:\d+\s*(?:seconds?|secs?|s|minutes?|mins?|m|hours?|hrs?|h)\b|now\b)', t, re.IGNORECASE)
        for t in nearby
    )
    placeholder_visible = bool(re.search(r'open\s*watt|fresh\s*reading', ' '.join(nearby), re.IGNORECASE))
    if title_visible and no_reading and relative_time_visible and not placeholder_visible:
        print('PASS: signed candidate registered and installed; after host exit, widget renders the matching fresh nonnumeric snapshot. Numeric device telemetry remains unverified.')
        (root/'result.txt').write_text('nonnumeric-host-snapshot-match\n')
        break
else:
    raise SystemExit('No verified installed widget rendering matching genuine host snapshot')
PY
