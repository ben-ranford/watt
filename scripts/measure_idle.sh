#!/bin/bash
# Sample a Release Watt the way docs/PERFORMANCE.md describes.
# Panel closed, menu bar on System Draw. Launch work is kept out of the idle
# window by waiting 60 seconds after the first on-screen window.
# Prints a report on stdout. Does not print a serial number, host name, or chip name.

set -u
APP="${1:-DerivedData/Build/Products/Release/Watt.app}"
BIN="${APP}/Contents/MacOS/Watt"
REPORT="${2:-idle-sample.txt}"
: > "${REPORT}"

# Logs go to stderr so a caller can capture a pid from stdout.
log() { printf '%s\n' "$*" | tee -a "${REPORT}" >&2; }

if [[ ! -x "${BIN}" ]]; then
  log "error: missing ${BIN}"
  exit 1
fi

quit_watt() {
  if pgrep -x Watt >/dev/null 2>&1; then
    killall Watt >/dev/null 2>&1 || true
    sleep 1
    if pgrep -x Watt >/dev/null 2>&1; then
      killall -9 Watt >/dev/null 2>&1 || true
      sleep 1
    fi
  fi
}

log "host: macOS CI runner"
log "macos: $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
if [[ "$(uname -m)" == "arm64" ]]; then
  log "cpu: Apple silicon"
else
  log "cpu: $(uname -m)"
fi
log "commit: $(git rev-parse HEAD)"
VERSION="$(defaults read "${APP}/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || echo unknown)"
BUILD="$(defaults read "${APP}/Contents/Info.plist" CFBundleVersion 2>/dev/null || echo unknown)"
log "watt: ${VERSION} (${BUILD})"
log "power: not recorded (the runner does not expose a user power source)"
log "display: System Draw, interval Every 2 seconds, panel closed unless a row says open"
BID="$(defaults read "${APP}/Contents/Info.plist" CFBundleIdentifier)"
log "bundle: ${BID}"

seed_preferences() {
  local updates="$1"
  python3 - "${BID}" "${updates}" <<'PY'
import json, subprocess, sys
bundle, updates = sys.argv[1], sys.argv[2] == "on"
payload = {
    "displayMode": "Draw",
    "showSymbol": True,
    "updateInterval": "Every 2 seconds",
    "smoothReadings": True,
    "componentReadings": True,
    "chargerNotification": True,
    "fullyChargedNotification": False,
    "openAtLogin": False,
    "checkForUpdatesAutomatically": updates,
    "selectedComponents": ["CPU", "GPU"],
    "onboarding": {"checkpoint": "runningDefaults", "completed": False, "helperOptIn": False},
}
raw = json.dumps(payload, separators=(",", ":")).encode()
subprocess.check_call(["defaults", "write", bundle, "preferences.v1", "-data", raw.hex()])
PY
}

compile_watcher() {
  local source="${TMPDIR:-/tmp}/watt-window-watch.swift"
  local binary="${TMPDIR:-/tmp}/watt-window-watch"
  cat > "${source}" <<'SWIFT'
import CoreGraphics
import Foundation

let pid = Int32(CommandLine.arguments[1]) ?? -1
let limit = CommandLine.arguments.count > 2 ? (TimeInterval(CommandLine.arguments[2]) ?? 20) : 20
let start = Date()
let deadline = start.addingTimeInterval(limit)
while Date() < deadline {
    let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    let mine = info.filter { row in
        let owner = row[kCGWindowOwnerPID as String]
        if let value = owner as? Int32 { return value == pid }
        if let value = owner as? Int { return Int32(value) == pid }
        if let value = owner as? NSNumber { return value.int32Value == pid }
        return false
    }
    if !mine.isEmpty {
        let ms = Int(Date().timeIntervalSince(start) * 1000)
        print("windows \(mine.count) after-ms \(ms)")
        for row in mine {
            let name = row[kCGWindowName as String] as? String ?? ""
            let bounds = row[kCGWindowBounds as String] as? [String: Any] ?? [:]
            print("window name=\(name) bounds=\(bounds)")
        }
        exit(0)
    }
    usleep(50_000)
}
fputs("no on-screen window\n", stderr)
exit(2)
SWIFT
  swiftc -O -o "${binary}" "${source}"
  printf '%s' "${binary}"
}

sample_top() {
  local label="$1"
  local pid="$2"
  local out="${TMPDIR:-/tmp}/watt-top-${label}.txt"
  log "top begin ${label} pid ${pid}"
  top -l 60 -s 1 -stats pid,command,cpu,idlew,mem,threads -pid "${pid}" > "${out}" || true
  python3 - "${label}" "${out}" <<'PY' | tee -a "${REPORT}"
import statistics, sys
label, path = sys.argv[1], sys.argv[2]
rows = []
for line in open(path, errors="replace"):
    parts = line.split()
    if len(parts) < 5 or not parts[0].isdigit():
        continue
    if parts[1] != "Watt":
        continue
    def num(token):
        token = token.strip("%")
        if token.endswith("M"):
            return float(token[:-1])
        if token.endswith("K"):
            return float(token[:-1]) / 1024
        if token.endswith("G"):
            return float(token[:-1]) * 1024
        try:
            return float(token)
        except ValueError:
            return None
    cpu, idlew, mem = num(parts[2]), num(parts[3]), num(parts[4])
    if cpu is None:
        continue
    rows.append((cpu, idlew, mem))
if not rows:
    print(f"{label}: no top rows")
    sys.exit(0)
cpus = [row[0] for row in rows]
mems = [row[2] for row in rows if row[2] is not None]
idle = [row[1] for row in rows if row[1] is not None]
cpus_sorted = sorted(cpus)
median = cpus_sorted[len(cpus_sorted) // 2]
avg = sum(cpus) / len(cpus)
print(f"{label}: samples {len(rows)}")
print(f"{label}: cpu-average {avg:.3f} cpu-min {min(cpus):.2f} cpu-max {max(cpus):.2f} cpu-median {median:.2f}")
if mems:
    print(f"{label}: mem-min-mib {min(mems):.1f} mem-max-mib {max(mems):.1f}")
if len(idle) >= 2:
    delta = idle[-1] - idle[0]
    total = sum(idle)
    print(f"{label}: idlew-first {idle[0]:.0f} idlew-last {idle[-1]:.0f} idlew-delta {delta:.0f} idlew-sum {total:.0f}")
PY
}

launch_app() {
  local updates="$1"
  quit_watt
  seed_preferences "${updates}"
  local watcher
  watcher="$(compile_watcher)"
  local started
  started="$(python3 -c 'import time; print(time.time())')"
  open -n "${APP}"
  local pid=""
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pid="$(pgrep -x Watt | head -n 1 || true)"
    if [[ -n "${pid}" ]]; then
      break
    fi
    sleep 0.2
  done
  if [[ -z "${pid}" ]]; then
    log "launch: process did not start (updates ${updates})"
    return 1
  fi
  log "launch: pid ${pid} updates ${updates}"
  if "${watcher}" "${pid}" 20 >> "${REPORT}" 2>> "${REPORT}"; then
    :
  else
    log "launch: no on-screen window within 20s"
  fi
  local appeared
  appeared="$(python3 -c 'import time; print(time.time())')"
  python3 - "${started}" "${appeared}" <<'PY' | tee -a "${REPORT}"
import sys
start, end = float(sys.argv[1]), float(sys.argv[2])
print(f"launch: open-to-window-or-timeout-ms {int((end - start) * 1000)}")
PY
  printf '%s' "${pid}"
}

log "method: docs/PERFORMANCE.md top -l 60 -s 1 after a 60 second settle. powermetrics is attempted with sudo -n."
log "preferences: runningDefaults, not completed, so launch does not open setup or Settings. System Draw."

if PID="$(launch_app off)"; then
  log "settle: 60 seconds, panel closed, automatic updates off (closer to the 1.2.0 sampler, which had no automatic check)"
  sleep 60
  sample_top "closed-updates-off" "${PID}"
  quit_watt
else
  log "closed-updates-off: launch failed"
fi

if PID="$(launch_app on)"; then
  log "settle: 60 seconds, panel closed, automatic updates on (production default). A check armed at about 30 seconds can still be inside its transfer deadline."
  sleep 60
  sample_top "closed-updates-on" "${PID}"
  log "panel-open attempt"
  osascript -e 'tell application "System Events" to tell process "Watt" to click menu bar item 1 of menu bar 1' >> "${REPORT}" 2>&1 || log "panel-open: click was not available"
  sleep 2
  sample_top "after-click" "${PID}"
  quit_watt
else
  log "closed-updates-on: launch failed"
fi

log "time: /usr/bin/time -l on the binary, stopped about 6 seconds after launch"
quit_watt
seed_preferences off
TIME_OUT="${TMPDIR:-/tmp}/watt-time.txt"
# time waits until Watt exits, then writes the summary. Stop Watt, then let time finish.
/usr/bin/time -l "${BIN}" > /dev/null 2> "${TIME_OUT}" &
TIME_PID=$!
sleep 6
quit_watt
wait "${TIME_PID}" >/dev/null 2>&1 || true
log "time output:"
sed 's/^/time: /' "${TIME_OUT}" | tee -a "${REPORT}" >/dev/null
python3 - "${TIME_OUT}" <<'PY' | tee -a "${REPORT}"
import re, sys
text = open(sys.argv[1], errors="replace").read()
real = re.search(r"^\s*([\d.]+)\s+real", text, re.M)
user = re.search(r"^\s*([\d.]+)\s+user", text, re.M)
sys_ = re.search(r"^\s*([\d.]+)\s+sys", text, re.M)
rss = re.search(r"^\s*(\d+)\s+maximum resident set size", text, re.M)
foot = re.search(r"^\s*(\d+)\s+peak memory footprint", text, re.M)
def show(label, match, scale=None):
    if not match:
        print(f"time-parsed: {label} missing")
        return
    value = float(match.group(1))
    if scale:
        print(f"time-parsed: {label} {value / scale:.1f} MB ({int(value)} bytes)")
    else:
        print(f"time-parsed: {label} {value:.2f}s")
show("real", real)
show("user", user)
show("sys", sys_)
show("max-rss", rss, 1024 * 1024)
show("peak-footprint", foot, 1024 * 1024)
PY

if sudo -n true >/dev/null 2>&1; then
  log "powermetrics: available, not used for the comparison rows because the documented top IDLEW sample is the one the 1.2.0 table used"
else
  log "powermetrics: skipped, sudo -n is not available"
fi

log "done"
