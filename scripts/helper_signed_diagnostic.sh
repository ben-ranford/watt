#!/bin/bash
set -euo pipefail
if [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_ENVIRONMENT:-}" != github-hosted || "${RUNNER_OS:-}" != macOS ]]; then
  echo 'Disposable hosted macOS only'; exit 2
fi
if pgrep -x Watt >/dev/null || [[ -e '/Library/Application Support/Watt/helper-trust.json' || -e /Library/PrivilegedHelperTools/io.github.ben-ranford.watt.helper || -e /Library/LaunchDaemons/io.github.ben-ranford.watt.helper.plist ]]; then
  echo 'Existing Watt installation; refuse'; exit 2
fi
umask 077
root="$(mktemp -d "${RUNNER_TEMP}/watt-helper-signed.XXXXXXXX")"
root="$(cd "${root}" && pwd -P)"
mkdir -m 700 "${root}/tmp"
export TMPDIR="${root}/tmp/"
evidence="${RUNNER_TEMP}/watt-helper-panel-evidence"
mkdir -m 700 "${evidence}"
app=""
watt_pid=""
cleanup() {
  for kind in busy idle; do
    if [[ -s "${root}/${kind}.pid" ]]; then
      pid="$(cat "${root}/${kind}.pid")"
      if [[ "$(ps -p "${pid}" -o comm= | sed 's/^ *//')" == "${root}/${kind}.app/Contents/MacOS/WattEnergyProbe" ]]; then kill "${pid}" 2>/dev/null || true; fi
    fi
  done
  if [[ -n "${watt_pid}" && -n "${app}" ]] && [[ "$(ps -p "${watt_pid}" -o comm= | sed 's/^ *//')" == "${app}/Contents/MacOS/Watt" ]]; then
    kill "${watt_pid}" 2>/dev/null || true
    for i in {1..50}; do kill -0 "${watt_pid}" 2>/dev/null || break; sleep 0.2; done
  fi
  if [[ -n "${app}" ]] && [[ -f '/Library/Application Support/Watt/helper-trust.json' ]]; then
    record='/Library/Application Support/Watt/helper-trust.json'
    installation="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["installationID"])' "${record}")"
    generation="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["generation"])' "${record}")"
    sudo -n "${app}/Contents/MacOS/WattHelperInstaller" --uninstall --installation "${installation}" --generation "${generation}" || true
  fi
  rm -rf "${root}"
}
trap cleanup EXIT
gh run download 50257802787 --repo ben-ranford/watt --name Watt-app-pr --dir "${root}/artifact"
zip="${root}/artifact/Watt.app.zip"
echo '42643481f3f77415fd993a43ce1ef422ece2d93f510f7bd068ca59a28b643329  '"${zip}" | shasum -a 256 -c -
ditto -x -k "${zip}" "${root}"
source_app="$(cd "${root}/Watt.app" && pwd -P)"
identity() { codesign -dv --verbose=4 "$1" 2>&1 | sed -n 's/^CDHash=//p'; }
test "$(identity "${source_app}")" = 1de471563707a1937ae8aa4a09973234e7aa74a0
test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleVersion' "${source_app}/Contents/Info.plist")" = 1006000
codesign --verify --deep --strict --all-architectures "${source_app}"
xcrun stapler validate "${source_app}"
spctl --assess --type execute -vv "${source_app}"
installer="${source_app}/Contents/MacOS/WattHelperInstaller"
# The shipped installer rejects symlinks in source ancestors, linked bundle
# files, and unsafe protected destination ancestors. Diagnose before mutation.
python3 - "${source_app}" "${TMPDIR}" <<'PYDIAG'
import os, pathlib, stat, sys
for value in sys.argv[1:]:
    p=pathlib.Path(value)
    print("Canonical path:", p, "realpath:", p.resolve())
    for ancestor in [*reversed(p.parents),p]:
        s=ancestor.lstat()
        print("Ancestor",ancestor,"mode",oct(stat.S_IMODE(s.st_mode)),"uid",s.st_uid,"symlink",stat.S_ISLNK(s.st_mode))
        assert not stat.S_ISLNK(s.st_mode), ancestor
root=pathlib.Path(sys.argv[1])
total=0
for path in root.rglob("*"):
    s=path.lstat()
    assert stat.S_ISDIR(s.st_mode) or (stat.S_ISREG(s.st_mode) and s.st_nlink==1), (path,s.st_mode,s.st_nlink)
    if stat.S_ISREG(s.st_mode): total+=s.st_size
print("Regular bundle bytes",total)
assert total<=256*1024*1024
PYDIAG
if [[ ! -e /Library/PrivilegedHelperTools ]]; then
  sudo -n install -d -o root -g wheel -m 755 /Library/PrivilegedHelperTools
fi
ls -ld / /Library '/Library/Application Support' /Library/PrivilegedHelperTools /Library/LaunchDaemons

"${installer}" --preflight --source "${source_app}" > "${root}/preflight"
approval="$(sed -n 's/^Approval: //p' "${root}/preflight")"
[[ "${approval}" =~ ^[0-9a-f]{64}$ ]]
(umask 022; sudo -n "${installer}" --bootstrap-reviewed --source "${source_app}" --approval "${approval}") | tee "${root}/install.log"
app="$(sed -n 's/^Installed protected generation [0-9]*\. Application: //p' "${root}/install.log")"
[[ "${app}" == '/Library/Application Support/Watt/generations/'*'/Watt.app' ]]
test "$(identity "${app}")" = 1de471563707a1937ae8aa4a09973234e7aa74a0
codesign --verify --deep --strict --all-architectures "${app}"
sudo -n launchctl print system/io.github.ben-ranford.watt.helper | grep -E 'state =|program ='
python3 - <<'PY'
import json, subprocess
payload={'displayMode':'Draw','showSymbol':True,'updateInterval':'Every 2 seconds','smoothReadings':True,'componentReadings':False,'appEnergyImpactEnabled':False,'chargerNotification':False,'fullyChargedNotification':False,'openAtLogin':False,'checkForUpdatesAutomatically':False,'selectedComponents':['CPU','GPU'],'theme':'standard','onboarding':{'checkpoint':'livePanel','completed':True,'helperOptIn':True}}
subprocess.check_call(['defaults','write','io.github.ben-ranford.watt','preferences.v1','-data',json.dumps(payload,separators=(',',':')).encode().hex()])
PY
# Two bounded fixture workloads in independent regular app bundles.
cat > "${root}/probe.swift" <<'SWIFT'
import AppKit
import Foundation
let args = CommandLine.arguments
try String(ProcessInfo.processInfo.processIdentifier).write(toFile: args[1], atomically: true, encoding: .utf8)
let app = NSApplication.shared
app.setActivationPolicy(.regular)
let busy = args[2] == "busy"
DispatchQueue.global(qos: .userInitiated).async {
    var state: UInt64 = 1
    while true {
        for _ in 0..<2_000_000 { state = state &* 6364136223846793005 &+ 1 }
        if state == 0 { FileHandle.standardError.write(Data([0])) }
        if !busy { Thread.sleep(forTimeInterval: 0.012) }
    }
}
app.run()
SWIFT
swiftc -Onone "${root}/probe.swift" -o "${root}/probe"
for kind in busy idle; do
  contents="${root}/${kind}.app/Contents"
  mkdir -p "${contents}/MacOS"
  cp "${root}/probe" "${contents}/MacOS/WattEnergyProbe"
  cat > "${contents}/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>io.github.ben-ranford.watt.probe.${kind}</string>
<key>CFBundleExecutable</key><string>WattEnergyProbe</string>
<key>CFBundleName</key><string>WattEnergyProbe ${kind}</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
</dict></plist>
PLIST
  codesign --force --sign - "${root}/${kind}.app"
  open -n -g "${root}/${kind}.app" --args "${root}/${kind}.pid" "${kind}"
done
for i in {1..50}; do [[ -s "${root}/busy.pid" && -s "${root}/idle.pid" ]] && break; sleep 0.2; done
test -s "${root}/busy.pid" && test -s "${root}/idle.pid"
open -n "${app}"
for i in {1..50}; do watt_pid="$(pgrep -x Watt || true)"; [[ -n "${watt_pid}" ]] && break; sleep 0.2; done
test -n "${watt_pid}"
test "$(ps -p "${watt_pid}" -o comm= | sed 's/^ *//')" = "${app}/Contents/MacOS/Watt"
ax() { osascript scripts/helper_signed_ax.applescript "${watt_pid}" "$1"; }
assert_opt_in() {
  python3 - "$1" <<'PY'
import json, plistlib, subprocess, sys
prefs=plistlib.loads(subprocess.check_output(['defaults','export','io.github.ben-ranford.watt','-']))
actual=json.loads(prefs['preferences.v1'])['appEnergyImpactEnabled']
assert actual == (sys.argv[1]=='true'), actual
print('Actual persisted app energy opt-in:', actual)
PY
}
toggle() {
  open "${app}"
  for i in {1..12}; do
    if ax toggle; then return; fi
    sleep 1
  done
  return 1
}
toggle
assert_opt_in true
started="$(date '+%Y-%m-%d %H:%M:%S')"
panel_log() {
  /usr/bin/log show --start "${started}" --style compact --predicate "processID == ${watt_pid} AND eventMessage CONTAINS 'status panel shown='"
}
energy_pid() { ps -axo pid=,command= | awk '$2=="/usr/bin/powermetrics" && /--show-process-energy/ && /--show-process-coalition/ && /--show-responsible-pid/ {print $1}'; }
ax panel
sleep 1
panel_log | tee "${root}/initial-panel.log"
grep -q 'status panel shown=true' "${root}/initial-panel.log"
# Observe a real sampler from this exact helper and capture the visible
# desktop just after completion. The hosted desktop may not expose its popover
# to AX. Keep screenshots for manual inspection without a Vision dependency.
ranked=false
saw_sampler=false
capture() {
  local name="$1"
  ax read > "${evidence}/${name}.ax.txt" || true
  if screencapture -x "${evidence}/${name}.png"; then
    sips -g pixelWidth -g pixelHeight "${evidence}/${name}.png"
  else
    echo "Screen capture failed: ${name}" >&2
  fi
}
for i in {1..100}; do
  if [[ -n "$(energy_pid)" ]]; then saw_sampler=true; break; fi
  sleep 0.2
done
echo "Observed actual fixed root task sampler: ${saw_sampler}" | tee "${evidence}/sampling.txt"
test "${saw_sampler}" = true
for i in {1..50}; do [[ -z "$(energy_pid)" ]] && break; sleep 0.2; done
test -z "$(energy_pid)"
sleep 1
for i in {1..3}; do capture "rank-${i}"; sleep 1; done
python3 - "${evidence}" <<'PYRANK' && ranked=true || true
import pathlib, re, sys
for path in pathlib.Path(sys.argv[1]).glob("rank-*.ax.txt"):
    lines=path.read_text().splitlines()
    joined=" ".join(lines).lower()
    if not all(s in joined for s in ("relative impact","powermetrics","identifiable app coalitions")): continue
    try:
        busy=next(i for i,x in enumerate(lines) if "WattEnergyProbe busy" in x)
        idle=next(i for i,x in enumerate(lines) if "WattEnergyProbe idle" in x)
        a,b=(float(lines[i+1].replace(",","")) for i in (busy,idle))
        if busy<idle and a>b>=0:
            print("Production AX ranked panel: busy precedes idle; scores",a,b)
            sys.exit(0)
    except (StopIteration,IndexError,ValueError): pass
sys.exit(1)
PYRANK
echo "Automated ranking verified: ${ranked}" | tee "${evidence}/ranking.txt"
# Distinct lifecycle evidence: observe a fresh sampler from its start, then
# close the panel while the fixed five-second collection is still in flight.
for i in {1..50}; do [[ -z "$(energy_pid)" ]] && break; sleep 0.2; done
test -z "$(energy_pid)"
sample=""
for i in {1..140}; do sample="$(energy_pid)"; [[ -n "${sample}" ]] && break; sleep 0.2; done
[[ "${sample}" =~ ^[0-9]+$ ]]
sample_parent="$(ps -p "${sample}" -o ppid= | tr -d ' ')"
test "$(ps -p "${sample_parent}" -o comm= | sed 's/^ *//')" = /Library/PrivilegedHelperTools/io.github.ben-ranford.watt.helper
sample_seen="$(python3 -c 'import time; print(time.monotonic())')"
ax panel
for i in {1..25}; do [[ -z "$(energy_pid)" ]] && break; sleep 0.1; done
test -z "$(energy_pid)"
sample_gone="$(python3 -c 'import time; print(time.monotonic())')"
python3 - "${sample_seen}" "${sample_gone}" <<'PYCANCEL' | tee "${evidence}/cancellation.txt"
import sys
elapsed=float(sys.argv[2])-float(sys.argv[1])
assert 0<=elapsed<4.5, elapsed
print(f"Fresh real helper child exited in {elapsed:.3f}s after observed spawn and panel close, before its five-second normal interval.")
PYCANCEL
for i in {1..15}; do test -z "$(energy_pid)"; sleep 1; done
echo 'Panel close stopped sampling and no subsequent task sampler appeared for 15 seconds.' | tee -a "${evidence}/cancellation.txt"
# Reopen Settings, exercise the real persisted toggle, then prove another
# actual panel-open occurred and no task sampler starts beyond refresh cadence.
toggle
assert_opt_in false
before="$(panel_log | grep -c 'status panel shown=true' || true)"
ax panel
sleep 1
panel_log | tee "${evidence}/panel.log"
after="$(grep -c 'status panel shown=true' "${evidence}/panel.log" || true)"
test "${after}" -gt "${before}"
for i in {1..15}; do test -z "$(energy_pid)"; sleep 1; done
capture disabled
if grep -iq 'App energy impact' "${evidence}/disabled.ax.txt"; then echo 'Unexpected energy panel after opt-out'; exit 1; fi
echo 'Opt-out persisted, production panel reopened and no task sampler appeared for 15 seconds.' | tee "${evidence}/opt-out.txt"
echo 'PASS exact signed 1006000 production helper, cancellation and opt-out sampling lifecycle.'
if [[ "${ranked}" != true ]]; then
  echo 'Ranking not validated through AX; inspect saved actual desktop screenshots. Automation fails closed.'
  exit 1
fi
echo 'PASS automated real relative coalition ranking.'
