#!/bin/bash
# Compare real Release menu-bar processes on a disposable macOS GitHub runner.
# Never use this on a personal Mac: the fixture writes Watt's preferences.
set -euo pipefail

if [[ "${GITHUB_ACTIONS:-}" != true || "${RUNNER_OS:-}" != macOS || "${RUNNER_ENVIRONMENT:-}" != github-hosted || "${WATT_DISPOSABLE_BENCHMARK:-}" != 1 ]]; then
  echo "BLOCKED: run only in the disposable hosted macOS benchmark job." >&2
  exit 2
fi
APP="$(cd "${1:?pass a Release Watt.app}" && pwd -P)"
# Match the supported, exclusive placement created by the hosted job.
python3 - "${APP}" "${HOME}/Applications" <<'PYAPP'
import stat, sys
from pathlib import Path
app, applications = map(Path, sys.argv[1:])
if applications not in app.parents or not app.name.endswith(".app"):
    raise SystemExit("BLOCKED: benchmark app must be in the user Applications directory")
for part in [*reversed(app.parents), app]:
    mode = part.lstat().st_mode
    if not stat.S_ISDIR(mode) or mode & stat.S_IWOTH:
        raise SystemExit(f"BLOCKED: unsafe benchmark placement: {part}")
PYAPP
OUT="${2:?pass an output directory}"
mkdir -p "${OUT}"
OUT="$(cd "${OUT}" && pwd -P)"
MODE="${WATT_BENCHMARK_MODE:-full}"
if [[ "${MODE}" != full && "${MODE}" != closed ]]; then
  echo "BLOCKED: unsupported benchmark mode ${MODE}" >&2
  exit 2
fi
REPORT="${OUT}/report.txt"
BIN="${APP}/Contents/MacOS/Watt"
[[ -x "${BIN}" ]]
: > "${REPORT}"
log() { printf '%s\n' "$*" | tee -a "${REPORT}"; }

# A direct child gives us an exact process identity and a safe cleanup target.
pid=""
cleanup() {
  if [[ -n "${pid}" ]]; then
    if jobs -pr | grep -qx "${pid}"; then kill "${pid}" 2>/dev/null || true; fi
    wait "${pid}" 2>/dev/null || true
    pid=""
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
if pgrep -x Watt >/dev/null; then
  log "BLOCKED: another Watt process is running on this runner"
  exit 1
fi

BID="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "${APP}/Contents/Info.plist")"
log "commit: ${WATT_BENCHMARK_SHA:?pass exact source commit}"
log "mode: ${MODE}"
log "macos: $(sw_vers -productVersion) ($(sw_vers -buildVersion)); arch: $(uname -m)"
log "version: $(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "${APP}/Contents/Info.plist")"
log "bundle: ${BID}"
log "method: PID-scoped cumulative CPU nanoseconds, wakeup counters, RSS and physical footprint; one-second samples"

cat > "${OUT}/sample.swift" <<'SWIFT'
import Foundation
import CoreGraphics
import Darwin

let a = CommandLine.arguments
let pid = Int32(a[1])!
let expectedPath = a[2]
let seconds = Int(a[3])!
func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(1)
}
var path = [CChar](repeating: 0, count: Int(MAXPATHLEN) * 4)
let pathDeadline = DispatchTime.now().uptimeNanoseconds + 2_000_000_000
while proc_pidpath(pid, &path, UInt32(path.count)) <= 0 || String(cString: path) != expectedPath {
    guard DispatchTime.now().uptimeNanoseconds < pathDeadline else { fail("PID path mismatch") }
    Thread.sleep(forTimeInterval: 0.02)
}
var identity: UInt64?
var timebase = mach_timebase_info_data_t()
guard mach_timebase_info(&timebase) == KERN_SUCCESS, timebase.denom > 0 else { fail("missing Mach timebase") }
let started = DispatchTime.now().uptimeNanoseconds
print("elapsed_ns,process_age_ns,cpu_ticks,timebase_numer,timebase_denom,cpu_ns,interrupt_wakeups,package_idle_wakeups,rss_bytes,footprint_bytes,visible_content_windows,visible_status_windows")
for index in 0...seconds {
    var info = rusage_info_v4()
    let result = withUnsafeMutablePointer(to: &info) {
        $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
            proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
        }
    }
    guard result == 0 else { fail("missing process sample at \(index)") }
    if let identity, identity != info.ri_proc_start_abstime { fail("PID was reused") }
    identity = info.ri_proc_start_abstime
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]
    var content = 0
    var status = 0
    if let windows {
        for row in windows where (row[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid {
            guard let bounds = row[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary), rect.width > 0, rect.height > 0 else { continue }
            if rect.width >= 180 && rect.height >= 100 { content += 1 }
            if rect.height <= 60 { status += 1 }
        }
    } else { content = -1; status = -1 }
    let elapsed = DispatchTime.now().uptimeNanoseconds - started
    let (ticks, overflow) = info.ri_user_time.addingReportingOverflow(info.ri_system_time)
    guard !overflow else { fail("CPU ticks overflow") }
    let nanoseconds = (Double(ticks) * Double(timebase.numer) / Double(timebase.denom)).rounded()
    guard nanoseconds.isFinite, nanoseconds >= 0, nanoseconds < Double(UInt64.max) else { fail("CPU time overflow") }
    let nowTicks = mach_absolute_time()
    guard nowTicks >= info.ri_proc_start_abstime else { fail("invalid process start time") }
    let ageNanoseconds = (Double(nowTicks - info.ri_proc_start_abstime) * Double(timebase.numer) / Double(timebase.denom)).rounded()
    guard ageNanoseconds.isFinite, ageNanoseconds < Double(UInt64.max) else { fail("process age overflow") }
    print("\(elapsed),\(UInt64(ageNanoseconds)),\(ticks),\(timebase.numer),\(timebase.denom),\(UInt64(nanoseconds)),\(info.ri_interrupt_wkups),\(info.ri_pkg_idle_wkups),\(info.ri_resident_size),\(info.ri_phys_footprint),\(content),\(status)")
    fflush(stdout)
    if index < seconds {
        let wake = DispatchTime(uptimeNanoseconds: started + UInt64(index + 1) * 1_000_000_000)
        let now = DispatchTime.now()
        if wake > now { Thread.sleep(forTimeInterval: Double(wake.uptimeNanoseconds - now.uptimeNanoseconds) / 1e9) }
    }
}
SWIFT
swiftc -O -o "${OUT}/sample" "${OUT}/sample.swift"

seed_preferences() {
  local updates="$1"
  python3 - "${BID}" "$updates" <<'PY'
import json, subprocess, sys
bundle, updates = sys.argv[1], sys.argv[2] == "on"
payload = {"displayMode":"Draw","showSymbol":True,"updateInterval":"Every 2 seconds",
           "smoothReadings":True,"componentReadings":True,"chargerNotification":False,
           "fullyChargedNotification":False,"openAtLogin":False,"checkForUpdatesAutomatically":updates,
           "selectedComponents":["CPU","GPU"],
           "onboarding":{"checkpoint":"livePanel","completed":True,"helperOptIn":False}}
subprocess.check_call(["defaults","write",bundle,"preferences.v1","-data",
                       json.dumps(payload,separators=(",",":")).encode().hex()])
# Enable checking without unattended install, even if a newer update is published.
subprocess.check_call(["defaults","write",bundle,"update.automatic-install.v1","-data","66616c7365"])
PY
}
launch() {
  local updates="$1"
  seed_preferences "$updates"
  launch_started="$(date '+%Y-%m-%d %H:%M:%S')"
  "${BIN}" > "${OUT}/app-${updates}.log" 2>&1 &
  pid=$!
  log "launch updates=${updates} PID=${pid} at $(date -u +%Y-%m-%dT%H:%M:%SZ)"
}
sample() {
  local label="$1" seconds="$2"
  "${OUT}/sample" "${pid}" "${BIN}" "$seconds" > "${OUT}/${label}.csv"
}

# On an ordinary launch with completed onboarding, AppRouter presents Settings.
# Keep collecting launch counters while dismissing that exact window, as a user
# would before settling into menu-bar-only operation. Never close other windows.
sample_after_closing_settings() {
  local label="$1" seconds="$2" sampler_pid
  sample "${label}" "${seconds}" &
  sampler_pid=$!
  sleep 5
  if ! osascript - "${pid}" > "${OUT}/${label}-settings-close.log" 2>&1 <<'APPLESCRIPT'
on run argv
    set wanted to item 1 of argv as integer
    tell application "System Events"
        set targetProcess to first application process whose unix id is wanted
        tell targetProcess
            log ("PID: " & (unix id as text))
            repeat with w in (get windows)
                set windowTitle to name of w
                set windowRole to value of attribute "AXRole" of w
                set windowSubrole to value of attribute "AXSubrole" of w
                log {"before", windowTitle, windowRole, windowSubrole, size of w}
                if windowRole is "AXWindow" and windowSubrole is "AXStandardWindow" and windowTitle is in {"Watt? Settings", "Settings"} then
                    set closeButton to value of attribute "AXCloseButton" of w
                    if closeButton is missing value then error "Settings close button unavailable"
                    click closeButton
                    log ("closed Settings: " & windowTitle)
                end if
            end repeat
            delay 1
            repeat with w in (get windows)
                log {"after", name of w, value of attribute "AXRole" of w, size of w}
            end repeat
            if (count of menu bars) >= 2 then
                log {"status menu item count", count of menu bar items of menu bar 2}
            else
                log "status menu unavailable"
            end if
        end tell
    end tell
end run
APPLESCRIPT
  then
    log "${label}: INCOMPLETE; Settings dismissal unavailable; see ${label}-settings-close.log"
    benchmark_failed=1
  fi
  if ! wait "${sampler_pid}"; then
    log "${label}: INCOMPLETE; launch sampler failed"
    benchmark_failed=1
  fi
}

summarize() {
  local label="$1" begin="$2" end="$3" state="$4"
  python3 - "${OUT}/${label}.csv" "$label" "$begin" "$end" "$state" <<'PY' | tee -a "${REPORT}"
import csv, statistics, sys
path, name, begin, end, state = sys.argv[1:]
begin, end = int(begin), int(end)
with open(path, newline="") as f:
    rows = [{k:int(v) for k,v in row.items()} for row in csv.DictReader(f)]
if len(rows) < end + 1:
    raise SystemExit(f"{name}: incomplete sample count {len(rows)}, wanted {end+1}")
rows = rows[begin:end+1]
if any(not 0.8e9 <= b["elapsed_ns"]-a["elapsed_ns"] <= 1.2e9 for a,b in zip(rows, rows[1:])):
    raise SystemExit(f"{name}: irregular sampling intervals")
if any(r["rss_bytes"] <= 0 or r["footprint_bytes"] <= 0 for r in rows):
    raise SystemExit(f"{name}: missing process memory")
if state == "closed" and any(r["visible_content_windows"] != 0 for r in rows):
    print(f"{name}: unavailable; closed window scenario could not be verified")
    sys.exit(3)
if state == "closed" and not any(r["visible_status_windows"] > 0 for r in rows):
    print(f"{name}: status-item readiness unavailable; process-only quiet-window metrics follow")
if state == "open" and any(r["visible_content_windows"] < 1 for r in rows):
    print(f"{name}: unavailable; opened panel could not be verified throughout the interval")
    sys.exit(3)
cpu, irq, idle = [], [], []
for a,b in zip(rows, rows[1:]):
    elapsed = (b["elapsed_ns"]-a["elapsed_ns"])/1e9
    for k, out, factor in [("cpu_ns",cpu,100/1e9),("interrupt_wakeups",irq,1),("package_idle_wakeups",idle,1)]:
        delta = b[k]-a[k]
        if delta < 0: raise SystemExit(f"{name}: counter reset {k}")
        out.append(delta/elapsed*factor)
print(f"{name}: {len(cpu)} intervals cpu% mean={statistics.mean(cpu):.3f} median={statistics.median(cpu):.3f} range={min(cpu):.3f}–{max(cpu):.3f}")
print(f"{name}: interrupt/sec={statistics.mean(irq):.3f} package-idle/sec={statistics.mean(idle):.3f} cpu-total-seconds={(rows[-1]['cpu_ns']-rows[0]['cpu_ns'])/1e9:.3f}")
for k in ("rss_bytes","footprint_bytes"):
    values = [r[k]/1048576 for r in rows]
    print(f"{name}: {k} MiB median={statistics.median(values):.2f} range={min(values):.2f}–{max(values):.2f}")
print(f"{name}: window scenario={state}; status-window observed={any(r['visible_status_windows']>0 for r in rows)}")
if state == "launch":
    print(f"{name}: first observation lag seconds={rows[0]['process_age_ns']/1e9:.3f}; last observation process age seconds={rows[-1]['process_age_ns']/1e9:.3f}")
    print(f"{name}: process-start cumulative CPU seconds={rows[-1]['cpu_ns']/1e9:.3f}, interrupt wakeups={rows[-1]['interrupt_wakeups']}, package-idle wakeups={rows[-1]['package_idle_wakeups']}")
    print(f"{name}: sampled peak RSS lower bound MiB={max(r['rss_bytes'] for r in rows)/1048576:.2f}")
PY
}

benchmark_failed=0
capture_update_evidence() {
  local label="$1"
  /usr/bin/log show --start "${launch_started}" --style compact --predicate "processID == ${pid} AND subsystem == 'io.github.ben-ranford.watt' AND ((category == 'intents' AND eventMessage CONTAINS 'keeper pid=') OR (category == 'updates' AND (eventMessage CONTAINS 'update check start' OR eventMessage CONTAINS 'update request start' OR eventMessage CONTAINS 'update finish' OR eventMessage CONTAINS 'update check outcome')))" > "${OUT}/${label}-evidence.log"
}

sample_panel() {
  local label="$1"
  # Attempt the real status item, not a fixture branch. CG evidence and the
  # production log must agree before this sample may be called an open panel.
  if osascript - "${pid}" > "${OUT}/${label}-click.log" 2>&1 <<'APPLESCRIPT'
on run argv
    set wanted to item 1 of argv as integer
    tell application "System Events"
        set targetProcess to first application process whose unix id is wanted
        tell targetProcess
            if (count of menu bars) < 2 then error "status menu unavailable"
            click menu bar item 1 of menu bar 2
        end tell
    end tell
end run
APPLESCRIPT
  then
    sleep 2
    sample "${label}" 60
    if /usr/bin/log show --start "${launch_started}" --style compact --predicate "processID == ${pid} AND eventMessage CONTAINS 'status panel shown=true'" > "${OUT}/${label}-evidence.log" &&
       grep -q 'status panel shown=true' "${OUT}/${label}-evidence.log"; then
      summarize "${label}" 0 60 open || benchmark_failed=1
    else
      log "${label}: INCOMPLETE; production presenter did not confirm opening"
      benchmark_failed=1
    fi
  else
    log "${label}: INCOMPLETE; CI accessibility could not click the status item (see ${label}-click.log)"
    benchmark_failed=1
  fi
}

launch off
# Match the enabled launch horizon so an erroneous delayed check would be observable.
sample_after_closing_settings closed-off 195
summarize closed-off 60 120 closed || benchmark_failed=1
if [[ "${MODE}" == full ]]; then sample_panel panel-open-off; fi
if capture_update_evidence disabled-checks && grep -q "keeper pid=${pid}" "${OUT}/disabled-checks-evidence.log" &&
   ! grep -q 'update check start automatic' "${OUT}/disabled-checks-evidence.log"; then
  log "disabled-checks: no automatic check observed throughout the sampled horizon; keeper log confirms process identity"
else
  log "disabled-checks: INCOMPLETE/FAIL; log unavailable, keeper not confirmed, or an automatic check was observed"
  benchmark_failed=1
fi
cleanup

launch on
# Common launch horizon includes both scheduled checks plus their 60s deadline.
# This records total work, not just the quiet window before a deferred request.
sample_after_closing_settings launch-updates-on 195
summarize launch-updates-on 60 120 closed || benchmark_failed=1
summarize launch-updates-on 0 195 launch || benchmark_failed=1
if capture_update_evidence transfer &&
   grep -q "keeper pid=${pid}" "${OUT}/transfer-evidence.log" &&
   grep -q 'update check start automatic' "${OUT}/transfer-evidence.log" &&
   grep -q 'update request start host ' "${OUT}/transfer-evidence.log" &&
   grep -q 'update finish' "${OUT}/transfer-evidence.log" &&
   grep -q 'update check outcome' "${OUT}/transfer-evidence.log"; then
  log "transfer: automatic check, network request start and finish, and check outcome observed (including failed outcomes); see transfer-evidence.log for timing"
else
  log "transfer: INCOMPLETE/FAIL; keeper, automatic check, network request start and finish, and outcome not all observed"
  benchmark_failed=1
fi
if [[ "${MODE}" == full ]]; then
  sample_panel panel-open-on
else
  log "panel-open-off/on: skipped for closed-only rerun; requires separate matched open-panel artifact"
fi
cleanup
log "done"
exit "${benchmark_failed}"
