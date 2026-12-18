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
# Vision OCR is a second observation of the actual desktop panel; NSPopover
# content is not always exposed under System Events windows.
cat > "${root}/ocr.swift" <<'SWIFT'
import Foundation
import Vision
import ImageIO
let url = URL(fileURLWithPath: CommandLine.arguments[1])
let handler = VNImageRequestHandler(url: url)
let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
try handler.perform([request])
for observation in request.results ?? [] {
    if let text = observation.topCandidates(1).first?.string {
        print("\(observation.boundingBox.midY)\t\(observation.boundingBox.midX)\t\(text)")
    }
}
SWIFT
swiftc "${root}/ocr.swift" -o "${root}/ocr"
started="$(date '+%Y-%m-%d %H:%M:%S')"
panel_log() {
  /usr/bin/log show --start "${started}" --style compact --predicate "processID == ${watt_pid} AND eventMessage CONTAINS 'status panel shown='"
}
energy_pid() { ps -axo pid=,command= | awk '$2=="/usr/bin/powermetrics" && /--show-process-energy/ && /--show-process-coalition/ && /--show-responsible-pid/ {print $1}'; }
ax panel
sleep 1
panel_log | tee "${root}/initial-panel.log"
grep -q 'status panel shown=true' "${root}/initial-panel.log"
# Both explicit label and actual named, ordered numeric ranking are required.
# OCR recognizes split rows by y-coordinate; AX remains independent evidence.
cat > "${root}/check-ranking.py" <<'PYRANK'
import pathlib, sys, re
ax=pathlib.Path(sys.argv[1]).read_text().splitlines()
def number(s):
    m=re.fullmatch(r"[0-9]+(?:\.[0-9]+)?", s.replace(",","").strip())
    return float(m.group()) if m else None
def label(lines):
    joined=" ".join(lines).lower()
    return "relative impact" in joined and "powermetrics" in joined and "identifiable app coalitions" in joined
if label(ax):
    try:
        busy=next(i for i,x in enumerate(ax) if 'WattEnergyProbe busy' in x)
        idle=next(i for i,x in enumerate(ax) if 'WattEnergyProbe idle' in x)
        a,b=number(ax[busy+1]),number(ax[idle+1])
        if busy<idle and a is not None and b is not None and a>b>=0:
            print('Production AX ranked panel: busy precedes idle; scores',a,b)
            sys.exit(0)
    except (StopIteration,IndexError): pass
observations=[]
for line in pathlib.Path(sys.argv[2]).read_text().splitlines():
    y,x,text=line.split("\t",2)
    observations.append((float(y),float(x),text))
if not label([text for _,_,text in observations]): sys.exit(1)
rows={}
for y,x,t in observations:
    normalized=re.sub(r"[^a-z]","",t.lower())
    for kind in ("busy","idle"):
        if "wattenergyprobe"+kind not in normalized: continue
        inline=t.rsplit(maxsplit=1)[-1]
        score=number(inline)
        if score is None:
            candidates=[(abs(ny-y), number(nt)) for ny,nx,nt in observations if nx>x and abs(ny-y)<0.008 and number(nt) is not None]
            if not candidates: continue
            score=min(candidates)[1]
        rows[kind]=(y,score)
if set(rows)=={"busy","idle"} and rows["busy"][0]>rows["idle"][0] and rows["busy"][1]>rows["idle"][1]>=0:
    print('Production visible OCR ranked panel: busy precedes idle; scores',rows["busy"][1],rows["idle"][1])
    sys.exit(0)
sys.exit(1)
PYRANK
ranked=false
saw_sampler=false
for i in {1..35}; do
  ax read > "${root}/panel" || true
  if [[ -n "$(energy_pid)" ]]; then saw_sampler=true; fi
  if screencapture -x "${root}/panel.png"; then "${root}/ocr" "${root}/panel.png" > "${root}/ocr.txt" || true; else : > "${root}/ocr.txt"; fi
  if python3 "${root}/check-ranking.py" "${root}/panel" "${root}/ocr.txt"; then ranked=true; break; fi
  sleep 0.5
done
echo "Observed actual fixed root task sampler during polling: ${saw_sampler}"
if [[ "${ranked}" != true ]]; then
  panel_log
  echo "Last AX panel output"; cat "${root}/panel"
  echo "Last visible OCR output"; cat "${root}/ocr.txt"
  launchctl print system/io.github.ben-ranford.watt.helper | grep -E 'state =|program =|pid =' || true
  exit 1
fi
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
screencapture -x "${root}/disabled.png"
"${root}/ocr" "${root}/disabled.png" > "${root}/disabled-ocr"
! grep -iq 'App energy impact' "${root}/disabled" "${root}/disabled-ocr"
grep -qi 'System draw' "${root}/disabled" "${root}/disabled-ocr"
echo 'Opt-out persisted and reopened panel showed no app ranking or task sampler.'
/usr/bin/log show --start "${started}" --style compact --predicate "processID == ${watt_pid} AND eventMessage CONTAINS 'status panel shown='" | tail -12
echo 'PASS exact signed 1006000 production helper, relative coalition ranking and panel/opt-out sampling lifecycle.'
