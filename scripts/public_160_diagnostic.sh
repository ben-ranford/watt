#!/bin/bash
# Disposable hosted Mac only; requires v1.6.0 already public and a live
# non-phased signed Pages feed. Exercise production's automatic scheduler,
# normal download/verification/installation and relaunch without UI update clicks.
set -euo pipefail
if [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_ENVIRONMENT:-}" != github-hosted || "${RUNNER_OS:-}" != macOS ]]; then
  echo 'Disposable hosted macOS only'; exit 2
fi
if pgrep -x Watt >/dev/null || [[ -e '/Library/Application Support/Watt' || -L '/Library/Application Support/Watt' || -e /Library/PrivilegedHelperTools/io.github.ben-ranford.watt.helper || -e /Library/LaunchDaemons/io.github.ben-ranford.watt.helper.plist ]]; then
  echo 'Existing Watt installation; refuse'; exit 2
fi
umask 077
mkdir -p "${HOME}/Applications"
root="$(mktemp -d "${HOME}/Applications/Watt-public-160.XXXXXXXX")"
app="${root}/Watt.app"
reference="${root}/reference"
mkdir -m 700 "${reference}"
cleanup() {
  # Terminate only this diagnostic's particular installed executable.
  for pid in $(pgrep -x Watt || true); do
    if [[ "$(ps -p "${pid}" -o comm= | sed 's/^ *//')" == "${app}/Contents/MacOS/Watt" ]]; then
      kill "${pid}" 2>/dev/null || true
    fi
  done
  rm -rf "${root}"
}
trap cleanup EXIT
download() {
  curl -fsSL --retry 3 --connect-timeout 15 --max-time 90 "$1" -o "$2"
}
cdhash() { codesign -dv --verbose=4 "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
team() { codesign -dv --verbose=4 "$1" 2>&1 | sed -n 's/^TeamIdentifier=//p'; }
version() { /usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "$1/Contents/Info.plist"; }
identifier() { /usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$1/Contents/Info.plist"; }
verify() {
  codesign --verify --deep --strict --all-architectures "$1"
  xcrun stapler validate "$1"
  spctl --assess --type execute -vv "$1"
}
download 'https://github.com/ben-ranford/watt/releases/download/v1.5.2/Watt-1.5.2.zip' "${root}/previous.zip"
echo "4202fd885fe877a2c433104322aa3e6d1afd3c071f49e06411039169d9adc943  ${root}/previous.zip" | shasum -a 256 -c -
ditto -x -k "${root}/previous.zip" "${root}"
test "$(version "${app}")" = 1005002
test "$(cdhash "${app}")" = 49c125528e7471f5d5253b67306f59b5ea647ecd
test "$(team "${app}")" = GUT4TJFVQ2
test "$(identifier "${app}")" = io.github.ben-ranford.watt
verify "${app}"
# The actual public release is the reference, never a candidate ZIP. Check
# the real notarized app's fixed identity, public verification key and endpoints.
base='https://github.com/ben-ranford/watt/releases/download/v1.6.0'
manifest='https://ben-ranford.github.io/watt/updates/manifest.json'
artifact='https://ben-ranford.github.io/watt/updates/Watt.tar'
download "${base}/Watt-1.6.0.zip" "${reference}/Watt-1.6.0.zip"
ditto -x -k "${reference}/Watt-1.6.0.zip" "${reference}"
official="${reference}/Watt.app"
test "$(version "${official}")" = 1006000
test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "${official}/Contents/Info.plist")" = 1.6.0
test "$(identifier "${official}")" = io.github.ben-ranford.watt
test "$(team "${official}")" = GUT4TJFVQ2
verify "${official}"
expected_cdhash="$(cdhash "${official}")"
[[ "${expected_cdhash}" =~ ^[a-f0-9]{40}$ ]]
for key in WATTUpdateManifestURL WATTUpdateArtifactURL WATTUpdatePublicKey; do
  test "$(/usr/libexec/PlistBuddy -c "Print ${key}" "${app}/Contents/Info.plist")" = "$(/usr/libexec/PlistBuddy -c "Print ${key}" "${official}/Contents/Info.plist")"
done
test "$(/usr/libexec/PlistBuddy -c 'Print WATTUpdateManifestURL' "${app}/Contents/Info.plist")" = "${manifest}"
test "$(/usr/libexec/PlistBuddy -c 'Print WATTUpdateArtifactURL' "${app}/Contents/Info.plist")" = "${artifact}"
echo "Verified official v1.6.0 ZIP CDHash=${expected_cdhash}; ZIP digest:"
shasum -a 256 "${reference}/Watt-1.6.0.zip"
# Verify both published manifests against the trusted key from the *old*
# signed app. CryptoKit avoids depending on a host-specific OpenSSL variant.
download "${base}/Watt-1.6.0-update-manifest.json" "${reference}/release.json"
download "${manifest}" "${reference}/pages.json"
cat > "${root}/verify-manifest.swift" <<'SWIFT'
import Foundation
import CryptoKit
enum VerificationError: Error { case invalidTrust, invalidSignature }
struct Envelope: Decodable { let payload: Data; let signature: Data }
let args = CommandLine.arguments
let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: URL(fileURLWithPath: args[1])), format: nil) as? [String: Any]
guard let keyText = plist?["WATTUpdatePublicKey"] as? String, let bytes = Data(base64Encoded: keyText), bytes.count == 32 else {
    throw VerificationError.invalidTrust
}
let key = try Curve25519.Signing.PublicKey(rawRepresentation: bytes)
let envelope = try JSONDecoder().decode(Envelope.self, from: Data(contentsOf: URL(fileURLWithPath: args[2])))
guard envelope.signature.count == 64, key.isValidSignature(envelope.signature, for: envelope.payload) else {
    throw VerificationError.invalidSignature
}
try envelope.payload.write(to: URL(fileURLWithPath: args[3]), options: .atomic)
SWIFT
for kind in release pages; do
  xcrun swift "${root}/verify-manifest.swift" "${app}/Contents/Info.plist" "${reference}/${kind}.json" "${reference}/${kind}-payload.json"
done
download "${base}/Watt-1.6.0.tar" "${reference}/Watt-1.6.0.tar"
download "${artifact}" "${reference}/Watt.tar"
python3 - "${reference}" <<'PY'
import base64, hashlib, json, pathlib, sys, time
root = pathlib.Path(sys.argv[1])
release = json.loads((root / "release-payload.json").read_bytes())
pages = json.loads((root / "pages-payload.json").read_bytes())
for body in (release, pages):
    assert body["build"] == 1006000 and body["identity"] == "io.github.ben-ranford.watt"
    assert len(base64.b64decode(body["sha256"], validate=True)) == 32
assert release["sha256"] == pages["sha256"]
for filename in ("Watt-1.6.0.tar", "Watt.tar"):
    with (root / filename).open("rb") as f:
        digest = hashlib.sha256()
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            digest.update(chunk)
    assert base64.b64encode(digest.digest()).decode() == pages["sha256"]
# The actual updater consumes Pages; both signed public sources must advertise
# universal eligibility. Reject even an eventually 100% phased schedule, or
# a paused/critical override of a phased schedule.
for label, body in (("GitHub release", release), ("Production Pages", pages)):
    rollout = body["rollout"]
    assert rollout["steps"] == [100] and rollout["percent"] == 100
    assert rollout["paused"] is False and rollout["halted"] is False
    assert type(rollout["basis"]) is int and 0 <= rollout["basis"] <= time.time()
    assert type(rollout["interval"]) is int and 3600 <= rollout["interval"] <= 366 * 86400
    assert type(rollout["critical"]) is bool
    print(label + " rollout:", rollout)
print("Verified both signed public manifests, full rollout and tar digests.")
PY

python3 - <<'PY'
import json, subprocess
bundle='io.github.ben-ranford.watt'
payload={'displayMode':'Draw','showSymbol':True,'updateInterval':'Every 2 seconds','smoothReadings':True,'componentReadings':False,'chargerNotification':False,'fullyChargedNotification':False,'openAtLogin':False,'checkForUpdatesAutomatically':True,'selectedComponents':['CPU','GPU'],'theme':'standard','onboarding':{'checkpoint':'livePanel','completed':True,'helperOptIn':False}}
subprocess.check_call(['defaults','write',bundle,'preferences.v1','-data',json.dumps(payload,separators=(',',':')).encode().hex()])
# The real preference allows unattended install of a verified offer; no
# update-cohort override or manual check is used.
subprocess.check_call(['defaults','write',bundle,'update.automatic-install.v1','-data','74727565'])
PY
started="$(date '+%Y-%m-%d %H:%M:%S')"
started_seconds="$(date '+%s')"
open -n -g "${app}"
old_pid=''
for i in {1..50}; do
  old_pid="$(pgrep -x Watt || true)"
  if [[ -n "${old_pid}" ]]; then break; fi
  sleep 0.2
done
test -n "${old_pid}"
test "$(ps -p "${old_pid}" -o comm= | sed 's/^ *//')" = "${app}/Contents/MacOS/Watt"
echo "Old installed build 1005002 CDHash=$(cdhash "${app}") PID=${old_pid}; waiting on genuine delayed automatic check."
# Only close the exact Settings window on the specific app process if
# ordinary launch opened it. Recheck across initial window presentation.
cat > "${root}/close-settings.applescript" <<'APPLESCRIPT'
on run argv
    set wanted to item 1 of argv as integer
    with timeout of 8 seconds
        tell application "System Events"
            tell (first application process whose unix id is wanted)
                repeat with w in (get windows)
                    if name of w is in {"Watt? Settings", "Settings"} and value of attribute "AXSubrole" of w is "AXStandardWindow" then
                        click value of attribute "AXCloseButton" of w
                        log "Closed precise Watt Settings window"
                    end if
                end repeat
            end tell
        end tell
    end timeout
end run
APPLESCRIPT
for i in {1..6}; do
  osascript "${root}/close-settings.applescript" "${old_pid}" || true
  sleep 1
done
# Do not click Check for Updates or mutate the scheduler. Allow its natural
# ~125s launch delay and enough time for the real network transfer and relaunch.
new_pid=''
for i in {1..360}; do
  if [[ -f "${app}/Contents/Info.plist" ]] && [[ "$(version "${app}" 2>/dev/null || true)" == 1006000 ]]; then
    new_pid="$(pgrep -x Watt || true)"
    if [[ -n "${new_pid}" && "${new_pid}" != "${old_pid}" ]] && [[ "$(ps -p "${new_pid}" -o comm= | sed 's/^ *//')" == "${app}/Contents/MacOS/Watt" ]]; then break; fi
  fi
  sleep 1
done
/usr/bin/log show --start "${started}" --style compact --predicate 'subsystem == "io.github.ben-ranford.watt" AND ((category == "updates" AND (eventMessage CONTAINS "update check start" OR eventMessage CONTAINS "update check outcome" OR eventMessage CONTAINS "update request start" OR eventMessage CONTAINS "update finish" OR eventMessage CONTAINS "update response" OR eventMessage CONTAINS "withheld" OR eventMessage CONTAINS "classified" OR eventMessage CONTAINS "clear installed" OR eventMessage CONTAINS "update state")) OR (category == "intents" AND (eventMessage CONTAINS "keeper pid=" OR eventMessage CONTAINS "launch pid=")))' > "${root}/evidence.log"
cat "${root}/evidence.log"
/usr/bin/log show --start "${started}" --style compact --predicate "processID == ${old_pid} AND subsystem == 'io.github.ben-ranford.watt' AND category == 'updates'" > "${root}/old-updates.log"
grep -q 'update check start automatic' "${root}/old-updates.log"
grep -q 'update check outcome offer' "${root}/old-updates.log"
# Manifest and artifact both travelled through the real updater.
test "$(grep -c 'update request start host ben-ranford.github.io' "${root}/old-updates.log")" -ge 2
test "$(grep -c 'update finish bytes' "${root}/old-updates.log")" -ge 2
if grep -q 'update check start manual' "${root}/evidence.log" || grep -q 'update check withheld by the signed rollout' "${root}/old-updates.log"; then
  echo 'Manual trigger or rollout withheld found; refuse automatic upgrade claim'; exit 1
fi
python3 - "${root}/old-updates.log" "${started_seconds}" <<'PY'
import datetime, pathlib, sys
lines = pathlib.Path(sys.argv[1]).read_text().splitlines()
# The router and update service can each log the same automatic admission.
# Accept their closely spaced start markers inside one state transition and
# one outcome, while still rejecting separate checks or extra starts.
checks = [index for index, line in enumerate(lines) if "update check start automatic" in line]
assert 1 <= len(checks) <= 2, checks
starts = [datetime.datetime.fromisoformat(lines[index][:23]).timestamp() for index in checks]
assert max(starts) - min(starts) <= 2, starts
admissions = [index for index, line in enumerate(lines) if "update state " in line and " -> checking" in line]
outcomes = [index for index, line in enumerate(lines) if "update check outcome " in line]
assert len(admissions) == len(outcomes) == 1, (admissions, outcomes)
assert admissions[0] < checks[0] <= checks[-1] < outcomes[0], (admissions, checks, outcomes)
assert "update check outcome offer" in lines[outcomes[0]]
elapsed = min(starts) - int(sys.argv[2])
assert 120 <= elapsed <= 240, elapsed
print(f"Actual scheduled automatic check at {elapsed:.1f}s after launch request ({len(checks)} start markers for one admission).")
PY
test "$(version "${app}")" = 1006000
test -n "${new_pid}"
test "${new_pid}" != "${old_pid}"
test "$(ps -p "${new_pid}" -o comm= | sed 's/^ *//')" = "${app}/Contents/MacOS/Watt"
test "$(cdhash "${app}")" = "${expected_cdhash}"
test "$(team "${app}")" = GUT4TJFVQ2
verify "${app}"
# Stronger than architecture-local CDHash: compare actual full installed
# bundle file contents, including all signed embedded extension binaries.
diff -qr "${official}" "${app}"
grep -q "keeper pid=${new_pid}" "${root}/evidence.log"
echo "Automatic upgrade finished in $(($(date '+%s') - started_seconds))s; exact official bundle contents confirmed."
python3 - <<'PY'
import json, plistlib, subprocess
prefs=plistlib.loads(subprocess.check_output(['defaults','export','io.github.ben-ranford.watt','-']))
payload=json.loads(prefs['preferences.v1'])
for key, expected in {'displayMode':'Draw','showSymbol':True,'updateInterval':'Every 2 seconds','smoothReadings':True,'componentReadings':False,'openAtLogin':False,'checkForUpdatesAutomatically':True,'theme':'standard'}.items():
    assert payload.get(key)==expected, (key,payload.get(key),expected)
assert payload['onboarding']['completed'] is True
assert json.loads(prefs['update.automatic-install.v1']) is True
print('Selected preferences, automatic update/installation settings and completed onboarding preserved.')
PY
# Open the actual production status item after relaunch. Never use fixtures
# or an update action to prove this final UI smoke.
osascript "${root}/close-settings.applescript" "${new_pid}" || true
osascript - "${new_pid}" <<'APPLESCRIPT'
on run argv
    set wanted to item 1 of argv as integer
    tell application "System Events"
        tell (first application process whose unix id is wanted)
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
echo "PASS: actual production automatic public upgrade from 1.5.2 to 1.6.0 with full rollout; CDHash=${expected_cdhash}, PID=${new_pid}; installed official bundle, preferences and panel verified."
