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
        if !busy { Thread.sleep(forTimeInterval: 0.06) }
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
ax panel
# Poll real panel AX data for the ranked result, with no fabricated samples.
for i in {1..35}; do
  ax read > "${root}/panel" || true
  if grep -q 'Includes identifiable app coalitions.' "${root}/panel" && grep -q 'WattEnergyProbe busy' "${root}/panel" && grep -q 'WattEnergyProbe idle' "${root}/panel"; then break; fi
  sleep 1
done
python3 - "${root}/panel" <<'PY'
import pathlib, sys, re
lines=pathlib.Path(sys.argv[1]).read_text().splitlines()
assert any('Approximate, platform-weighted relative impact from powermetrics' in x for x in lines), lines
assert 'Includes identifiable app coalitions.' in lines, lines
busy=next(i for i,x in enumerate(lines) if 'WattEnergyProbe busy' in x)
idle=next(i for i,x in enumerate(lines) if 'WattEnergyProbe idle' in x)
assert busy < idle, lines
score=lambda i: float(lines[i+1].replace(',',''))
assert score(busy)>score(idle)>=0, lines
print('Production ranked panel: busy precedes idle; scores', score(busy), score(idle))
PY
energy_pid() { ps -axo pid=,command= | awk '$2=="/usr/bin/powermetrics" && /--show-process-energy/ && /--show-process-coalition/ && /--show-responsible-pid/ {print $1}'; }
# Catch a subsequent in-flight five-second sample, close immediately, check child exit.
sample=""
for i in {1..140}; do sample="$(energy_pid)"; [[ -n "${sample}" ]] && break; sleep 0.2; done
[[ "${sample}" =~ ^[0-9]+$ ]]
ax panel
for i in {1..25}; do [[ -z "$(energy_pid)" ]] && break; sleep 0.2; done
test -z "$(energy_pid)"
# Observe the next 15 seconds (beyond refresh interval).
for i in {1..15}; do test -z "$(energy_pid)"; sleep 1; done
echo 'Panel close stopped sampling and no subsequent task sampler appeared.'
toggle
assert_opt_in false
ax panel
for i in {1..15}; do test -z "$(energy_pid)"; sleep 1; done
ax read > "${root}/disabled"
! grep -q 'App energy impact' "${root}/disabled"
echo 'Opt-out persisted and reopened panel showed no app ranking or task sampler.'
/usr/bin/log show --start "${started}" --style compact --predicate "processID == ${watt_pid} AND eventMessage CONTAINS 'status panel shown='" | tail -12
echo 'PASS exact signed 1006000 production helper, relative coalition ranking and panel/opt-out sampling lifecycle.'
