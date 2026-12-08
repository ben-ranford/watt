#!/bin/bash
# Sample a Release Watt the way docs/PERFORMANCE.md describes.
# Panel closed, menu bar on System Draw, 60 seconds after the status item
# before the idle window. Prints a report. Does not print a serial number,
# host name, or chip name.

set -u
APP="${1:-DerivedData/Build/Products/Release/Watt.app}"
BIN="${APP}/Contents/MacOS/Watt"
REPORT="${2:-idle-sample.txt}"
: > "${REPORT}"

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
log "commit: ${GITHUB_SHA:-$(git rev-parse HEAD)}"
VERSION="$(defaults read "${APP}/Contents/Info.plist" CFBundleShortVersionString 2>/dev/null || echo unknown)"
BUILD="$(defaults read "${APP}/Contents/Info.plist" CFBundleVersion 2>/dev/null || echo unknown)"
log "watt: ${VERSION} (${BUILD})"
log "power: not recorded (the runner does not report a user power source)"
log "display: System Draw, interval Every 2 seconds"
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
print("seeded-bytes", len(raw), "updates", updates)
PY
}

compile_watcher() {
  local source="${TMPDIR:-/tmp}/watt-window-watch.swift"
  local binary="${TMPDIR:-/tmp}/watt-window-watch"
  cat > "${source}" <<'SWIFT'
import CoreGraphics
import Foundation

let arguments = CommandLine.arguments
let pid = Int32(arguments.count > 1 ? arguments[1] : "") ?? -1
let limit = arguments.count > 2 ? (TimeInterval(arguments[2]) ?? 15) : 15
let start = Date()
let deadline = start.addingTimeInterval(limit)
func dump(_ rows: [[String: Any]]) {
    print("windows \(rows.count)")
    for row in rows {
        let name = row[kCGWindowName as String] as? String ?? ""
        let bounds = row[kCGWindowBounds as String] as? [String: Any] ?? [:]
        let height = bounds["Height"] as? Double ?? (bounds["Height"] as? NSNumber)?.doubleValue ?? -1
        let width = bounds["Width"] as? Double ?? (bounds["Width"] as? NSNumber)?.doubleValue ?? -1
        print(String(format: "window name=%@ %.0fx%.0f", name, width, height))
    }
}
while Date() < deadline {
    let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
    let mine = info.filter { row in
        let owner = row[kCGWindowOwnerPID as String]
        if let value = owner as? NSNumber { return value.int32Value == pid }
        return false
    }
    if !mine.isEmpty {
        print(String(format: "after-ms %d", Int(Date().timeIntervalSince(start) * 1000)))
        dump(mine)
        exit(0)
    }
    usleep(100_000)
}
fputs("no on-screen window\n", stderr)
exit(2)
SWIFT
  swiftc -O -o "${binary}" "${source}"
  printf '%s' "${binary}"
}

list_windows() {
  local pid="$1"
  local watcher="$2"
  "${watcher}" "${pid}" 2 >> "${REPORT}" 2>&1 || log "windows: none for pid ${pid}"
}

close_extra_windows() {
  osascript >> "${REPORT}" 2>&1 <<'EOF' || log "close-windows: osascript failed"
tell application "System Events"
  tell process "Watt"
    set frontmost to true
    keystroke "w" using command down
  end tell
end tell
EOF
}

sample_top() {
  local label="$1"
  local pid="$2"
  local out="${TMPDIR:-/tmp}/watt-top-${label}.txt"
  log "top begin ${label} pid ${pid}"
  top -l 60 -s 1 -stats pid,command,cpu,mem,threads,csw -pid "${pid}" > "${out}" 2>> "${REPORT}" || log "top failed for ${label}"
  python3 - "${label}" "${out}" <<'PY' | tee -a "${REPORT}" >&2
import sys
label, path = sys.argv[1], sys.argv[2]
rows = []
first = None
for line in open(path, errors="replace"):
    parts = line.split()
    if len(parts) < 4 or not parts[0].isdigit() or parts[1] != "Watt":
        continue
    if first is None:
        first = " ".join(parts)
    def num(token):
        token = token.strip("%")
        try:
            if token.endswith("M"):
                return float(token[:-1])
            if token.endswith("K"):
                return float(token[:-1]) / 1024
            if token.endswith("G"):
                return float(token[:-1]) * 1024
            return float(token)
        except ValueError:
            return None
    cpu, mem, csw = num(parts[2]), num(parts[3]), num(parts[5]) if len(parts) > 5 else None
    if cpu is None:
        continue
    rows.append((cpu, mem, csw))
if first:
    print(f"{label}: top-row {first}")
if not rows:
    print(f"{label}: no top rows")
    sys.exit(0)
cpus = [row[0] for row in rows]
mems = [row[1] for row in rows if row[1] is not None]
csws = [row[2] for row in rows if row[2] is not None]
ordered = sorted(cpus)
median = ordered[len(ordered) // 2]
print(f"{label}: samples {len(rows)}")
print(f"{label}: cpu-average {sum(cpus) / len(cpus):.3f} cpu-min {min(cpus):.2f} cpu-max {max(cpus):.2f} cpu-median {median:.2f}")
if mems:
    print(f"{label}: mem-min-mib {min(mems):.1f} mem-max-mib {max(mems):.1f}")
if len(csws) >= 2:
    print(f"{label}: csw-first {csws[0]:.0f} csw-last {csws[-1]:.0f} csw-delta {csws[-1] - csws[0]:.0f}")
PY
}

sample_power() {
  local label="$1"
  local out="${TMPDIR:-/tmp}/watt-power-${label}.txt"
  if ! sudo -n true >/dev/null 2>&1; then
    log "${label}: powermetrics skipped, sudo -n is not available"
    return
  fi
  log "powermetrics begin ${label}"
  sudo -n powermetrics --samplers tasks --show-process-energy --sample-rate 1000 -n 30 -i 1000 > "${out}" 2>> "${REPORT}" || log "powermetrics failed for ${label}"
  python3 - "${label}" "${out}" <<'PY' | tee -a "${REPORT}" >&2
import re, sys
label, path = sys.argv[1], sys.argv[2]
text = open(path, errors="replace").read()
lines = text.splitlines()
kept = []
for index, line in enumerate(lines):
    if re.search(r"\bWatt\b", line):
        kept.extend(lines[max(0, index - 1):index + 3])
# Unique, keep order, cap the report.
seen = []
for line in kept:
    if line not in seen:
        seen.append(line)
print(f"{label}: powermetrics-watt-lines {len(seen)}")
for line in seen[:80]:
    print(f"{label}: power {line.strip()}")
wakeups = []
for line in seen:
    match = re.search(r"(?i)wakeups?\s*[:=]?\s*([0-9]+(?:\.[0-9]+)?)", line)
    if match:
        wakeups.append(float(match.group(1)))
if wakeups:
    print(f"{label}: power-wakeups-average {sum(wakeups) / len(wakeups):.2f} power-wakeups-samples {len(wakeups)}")
elif not seen:
    print(f"{label}: powermetrics had no Watt lines, bytes {len(text)}")
PY
}

launch_app() {
  local updates="$1"
  local watcher="$2"
  quit_watt
  seed_preferences "${updates}" >> "${REPORT}" 2>&1
  local started
  started="$(python3 -c 'import time; print(time.time())')"
  open -n "${APP}"
  local pid=""
  local _try
  for _try in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15; do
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
  if "${watcher}" "${pid}" 20 >> "${REPORT}" 2>&1; then
    :
  else
    log "launch: no on-screen window within 20s"
  fi
  python3 - "${started}" "$(python3 -c 'import time; print(time.time())')" <<'PY' | tee -a "${REPORT}" >&2
import sys
start, end = float(sys.argv[1]), float(sys.argv[2])
print(f"launch: open-to-window-or-timeout-ms {int((end - start) * 1000)}")
PY
  printf '%s' "${pid}" > "${TMPDIR:-/tmp}/watt.pid"
}

log "method: top -l 60 -s 1 after a 60 second settle, plus powermetrics tasks for 30 seconds. This top has no IDLEW column, so wakeups come from powermetrics."
log "preferences: runningDefaults so launch should not open setup. If a Setup window is still on screen it is closed before the settle."

WATCHER="$(compile_watcher)"

run_closed() {
  local updates="$1"
  local label="$2"
  launch_app "${updates}" "${WATCHER}" || return 0
  local pid
  pid="$(cat "${TMPDIR:-/tmp}/watt.pid")"
  close_extra_windows
  sleep 1
  log "windows after close:"
  list_windows "${pid}" "${WATCHER}"
  log "settle: 60 seconds, panel closed, automatic updates ${updates}"
  sleep 60
  if ! kill -0 "${pid}" >/dev/null 2>&1; then
    log "${label}: process exited during settle"
    return 0
  fi
  sample_top "${label}" "${pid}"
  sample_power "${label}"
  printf '%s' "${pid}" > "${TMPDIR:-/tmp}/watt.pid"
}

run_closed off "closed-updates-off"
CLOSED_PID="$(cat "${TMPDIR:-/tmp}/watt.pid" 2>/dev/null || true)"
if [[ -n "${CLOSED_PID}" ]] && kill -0 "${CLOSED_PID}" >/dev/null 2>&1; then
  log "panel-open attempt on pid ${CLOSED_PID}"
  osascript >> "${REPORT}" 2>&1 <<'EOF' || log "panel-open: click was not available"
tell application "System Events"
  tell process "Watt"
    set frontmost to true
    set report to ""
    repeat with bar in menu bars
      set report to report & "bar;"
      repeat with itemRef in menu bar items of bar
        try
          set report to report & (name of itemRef as text) & ","
        end try
      end repeat
    end repeat
    return report
  end tell
end tell
EOF
  # The status item is not the Apple menu. Try the second menu bar when it exists.
  osascript >> "${REPORT}" 2>&1 <<'EOF' || log "panel-open: second menu bar was not clicked"
tell application "System Events"
  tell process "Watt"
    if (count of menu bars) > 1 then
      click menu bar item 1 of menu bar 2
    end if
  end tell
end tell
EOF
  sleep 2
  list_windows "${CLOSED_PID}" "${WATCHER}"
  if kill -0 "${CLOSED_PID}" >/dev/null 2>&1; then
    sample_top "panel-after-click" "${CLOSED_PID}"
    sample_power "panel-after-click"
  fi
fi
quit_watt

run_closed on "closed-updates-on"
quit_watt

log "time: /usr/bin/time -l on the binary, stopped about 6 seconds after launch"
seed_preferences off >> "${REPORT}" 2>&1 || true
TIME_OUT="${TMPDIR:-/tmp}/watt-time.txt"
: > "${TIME_OUT}"
/usr/bin/time -l "${BIN}" > /dev/null 2>> "${TIME_OUT}" &
TIME_PID=$!
sleep 6
quit_watt
wait "${TIME_PID}" >/dev/null 2>&1 || true
log "time output follows"
while IFS= read -r line; do
  log "time: ${line}"
done < "${TIME_OUT}"
python3 - "${TIME_OUT}" <<'PY' | tee -a "${REPORT}" >&2
import re, sys
text = open(sys.argv[1], errors="replace").read()
combined = re.search(r"([\d.]+)\s+real\s+([\d.]+)\s+user\s+([\d.]+)\s+sys", text)
if combined:
    print(f"time-parsed: real {combined.group(1)}s user {combined.group(2)}s sys {combined.group(3)}s")
else:
    print("time-parsed: real/user/sys missing")
rss = re.search(r"(\d+)\s+maximum resident set size", text)
foot = re.search(r"(\d+)\s+peak memory footprint", text)
if rss:
    value = int(rss.group(1))
    print(f"time-parsed: max-rss {value / (1024 * 1024):.1f} MB ({value} bytes)")
if foot:
    value = int(foot.group(1))
    print(f"time-parsed: peak-footprint {value / (1024 * 1024):.1f} MB ({value} bytes)")
PY

log "done"
