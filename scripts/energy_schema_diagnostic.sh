#!/bin/bash
set -euo pipefail
if [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_ENVIRONMENT:-}" != github-hosted || "${RUNNER_OS:-}" != macOS ]]; then
  echo 'This diagnostic must run on a disposable hosted macOS runner.' >&2
  exit 2
fi
umask 077
root="$(mktemp -d "${RUNNER_TEMP}/watt-energy-schema.XXXXXXXX")"
cleanup() {
  for kind in busy idle; do
    pidfile="${root}/${kind}.pid"
    if [[ -f "${pidfile}" ]]; then
      pid="$(cat "${pidfile}")"
      if [[ "${pid}" =~ ^[0-9]+$ ]] && [[ "$(ps -p "${pid}" -o comm= | sed 's/^ *//')" == "${root}/${kind}.app/Contents/MacOS/WattEnergyProbe" ]]; then
        kill "${pid}" 2>/dev/null || true
      fi
    fi
  done
  rm -rf "${root}"
}
trap cleanup EXIT
cat > "${root}/probe.swift" <<'SWIFT'
import AppKit
import Foundation
let args = CommandLine.arguments
let path = args[1]
let busy = args[2] == "busy"
try String(ProcessInfo.processInfo.processIdentifier).write(toFile: path, atomically: true, encoding: .utf8)
let app = NSApplication.shared
app.setActivationPolicy(.regular)
if busy {
    DispatchQueue.global(qos: .userInitiated).async {
        var state: UInt64 = 1
        while true {
            for _ in 0..<2_000_000 { state = state &* 6364136223846793005 &+ 1 }
            if state == 0 { FileHandle.standardError.write(Data([0])) }
        }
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
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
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
for i in {1..50}; do
  if [[ -s "${root}/busy.pid" && -s "${root}/idle.pid" ]]; then break; fi
  sleep 0.2
done
test -s "${root}/busy.pid" && test -s "${root}/idle.pid"
sleep 2
busy_pid="$(cat "${root}/busy.pid")"
idle_pid="$(cat "${root}/idle.pid")"
kill -0 "${busy_pid}" && kill -0 "${idle_pid}"
echo "Runner: $(sw_vers -productVersion) $(uname -m)"
for mode in coalition coalition-repeat tasks; do
  args=(-f plist -a 0 -i 5000 -n 1 -s tasks --show-process-energy --show-responsible-pid)
  if [[ "${mode}" != tasks ]]; then args+=(--show-process-coalition); fi
  if sudo -n /usr/bin/powermetrics "${args[@]}" > "${root}/${mode}.plist" 2> "${root}/${mode}.err"; then
    capture_exit=0
  else
    capture_exit=$?
  fi
  python3 scripts/energy_schema_report.py "${root}/${mode}.plist" "${root}/${mode}.err" "${capture_exit}" "${busy_pid}" "${idle_pid}" "${mode}"
done
