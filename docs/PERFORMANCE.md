# Idle cost

Watt? stays running in the menu bar. This note records what the sampler schedules, what changed, and how to measure the process on a Mac.

## What was measured here

The schedule table below is from the source and from the unit tests. It is not a host measurement.

Two host samples were taken on a Mac on 18 Nov 2026 (Australia/Sydney, UTC+11). The first is commit `9072bf80`, before `main` and #56 were merged. The second is commit `95e54274`, which includes `139c9c0` (the sample also copies `AdapterDetails` and `AppleRawAdapterDetails`) and the #56 charger row. The sampler deadline is the same on both commits.

The implementation agent is Linux and did not run `top`, `powermetrics`, or `/usr/bin/time`. The figures below are the ones posted on [pull request #57](https://github.com/ben-ranford/watt/pull/57#issuecomment-6964528923) and the [follow-up](https://github.com/ben-ranford/watt/pull/57#issuecomment-6965062221).

## Schedule before and after

Read from `PowerReadingStore`, `SystemPowerSourceTelemetryService`, and `WattFallbackStatusItem` on `main` before this change. That sampler is the v1.2.0 sampler. The menu-bar deadline is the same.

| Work | Before | After |
| --- | --- | --- |
| Menu-bar sample deadline | Settings value. Default "Every 2 seconds" is 2s. "Every second" is 1s. "Every 5 seconds" is brought forward to 4.5s so it stays inside the 5s freshness window (0.5s lead). | Unchanged. |
| Sleep leeway | None. The loop used `Task.sleep` for the exact delay. | `min(10% of the deadline, 0.25s)`. The deadline does not move earlier. The latest coalesced wake for the 4.5s cap is 4.75s, leaving 0.25s of the original lead. |
| AppleSmartBattery read on each sample | `IORegistryEntryCreateCFProperties` copied the whole service entry. The parser uses `PowerTelemetryData`, and, after the adapter-name work, `AdapterDetails` and `AppleRawAdapterDetails`. | `IORegistryEntryCreateCFProperty` for those three keys. A missing key is skipped. The rest of the entry stays in the registry. |
| Helper component sample, panel hidden, menu bar not Per Component | Every 3s (`retryInterval`) once helper telemetry is attached, including while the panel is closed and the status item shows system draw, charger, battery, or the icon. | Not scheduled. The loop waits with no timer. |
| Helper component sample, panel open, or menu bar set to Per Component with component readings on | Every 3s, no leeway. | Same 3s deadline, with the leeway above. Opening the panel or selecting Per Component samples immediately instead of waiting out a leftover sleep. |
| SwiftUI panel while hidden | The production popover kept its hosting controller after close, so later samples invalidated that tree. | `popoverDidClose` drops the content view controller. The status item still updates from the menu-bar sample. |
| IOPS change notifications | Not used. | Still not used. See below. |

Fixtures do not install the component policy. With no policy, helper sampling stays on, which is the previous behaviour.

The per-key registry read later gained `Voltage`, `InstantAmperage`, and `Amperage`. A missing key is still skipped. The sampler does not copy the rest of the entry.

The stale-status task is unchanged. After a fresh system sample it sleeps until the 5s window and then invalidates the status item if nothing newer arrived. Each successful sample cancels and rearms it. It is not a second power-source poll.

`smoothReadings` is stored and shown in Settings. The sampler averages battery, charger, and system watts over the last five seconds when that switch is on. Component estimates are not part of that average.

### Why the menu bar still polls

`IOPSNotificationCreateRunLoopSource` reports power-source changes such as plug, unplug, and charge state. Charger input and battery watts still come from `AppleSmartBattery`'s `PowerTelemetryData` (`SystemPowerIn`, `BatteryPower`). That dictionary is not part of the IOPS notification. `SystemLoad` and the pack current are republished only about every 30 to 60 seconds on Apple silicon, so polling them faster does not move the menu bar. Each sample also reads SMC `PSTR` (whole-system watts, documented as delayed by about one second) and `PDTR`. `PSTR` is the system-draw value when it is usable. `PDTR` is used only when the Mac has no battery and `PSTR` is missing or zero. A fresh helper `combined_power` sample is next. The pack gauge and `SystemLoad` remain after that. Replacing the poll with the IOPS notification would still leave charger and battery watts on the last value until the adapter state changed. The visible cadence stays the Settings interval.

The menu-bar sampler holds a `userInitiatedAllowingIdleSystemSleep` activity while it runs, so App Nap does not delay the next sample. That option does not disable idle system sleep.

## Regression guard

`J81NoReadingTests` drives `PowerReadingStore.runSampling` with a scripted scheduler and a frozen clock, so the assertions do not depend on wall time:

- `testSamplingToleranceStaysInsideTheFreshnessLead` bounds leeway and checks the 2s and 4.5s deadlines.
- `testHiddenPanelSchedulesOnlyTheMenuBarSample` runs five menu-bar cycles at the 2s deadline and asserts the helper sampler is never called and no other delay is scheduled.
- `testHiddenPanelStillSamplesComponentsWhenTheMenuBarShowsThem` asserts the 3s helper sleep is armed when the status item is in Per Component mode, even if the panel is hidden.
- `testOpeningThePanelSchedulesComponentSamplingAndClosingCancelsIt` asserts one helper sample when the panel opens and no further helper sleep after it closes, while menu-bar sampling continues.
- `testUnsetComponentPolicyKeepsTheHelperSampler` locks the fixture default.
- `testProductionIdlePathReleasesTheHiddenPanelAndReadsNamedRegistryKeys` checks the production call sites: the policy is installed before `startSampling()`, the popover drops its content view, and the registry read is `PowerTelemetryData`, `AdapterDetails`, `AppleRawAdapterDetails`, `Voltage`, `InstantAmperage`, and `Amperage`.
- `PowerHistoryTests.testHistoryRecordingCannotRaiseTheRefreshCadence` runs the same hidden-panel loop with history attached and a blocked history write. Five cycles still schedule five pauses, each at the 2s deadline with its existing tolerance. The history file write starts once, after five recorded samples, and the live reading is already updated while that write is still waiting.

## History recording

Before this change Watt? kept only the current sample. There was no history file and no history timer.

History is recorded from the menu-bar sample that already exists. It does not add a timer. A sample is stored at most once per 60 seconds, which is coarser than the 1s, 2s, and 5s settings (the 5s setting still samples at 4.5s). CPU and GPU watts are included only when a fresh estimate is already in memory. The file is `history.json` under the user Application Support `Watt` directory. It is marked excluded from backup. The privileged helper does not read or write it.

Retention is 7 days and 10,080 samples, whichever is tighter. The oldest samples are dropped first. Writes are batched: five recorded samples, or quit, and the write runs off the sample call. A blocked or failed write does not change the live reading.

| | Before | After |
| --- | --- | --- |
| Menu-bar deadline, "Every 2 seconds" | 2.0s | 2.0s |
| Menu-bar deadline, "Every 5 seconds" | 4.5s | 4.5s |
| Tolerance on the 4.5s deadline | 0.25s | 0.25s |
| Hidden-panel pauses in five cycles | 5, each 2.0s | 5, each 2.0s, including while a history write is blocked |
| Extra sampler pauses for history | none | none |
| History interval | not recorded | 60s, on the existing sample |
| History disk writes while idle | none | one write per five recorded samples (about five minutes), off the sample call |

The host `top` sample for this build is not in the table above. The last host sample is the 18 Nov 2026 run earlier in this note. On a Mac, repeat that method with the panel closed and then open, and add the CPU, wakeup, and resident-memory figures here. The schedule rows are what this change can move, and the unit test above locks them.

## How to measure on a Mac

Use a Release build. Quit any other Watt process. Leave the Mac plugged in, the panel closed, and the menu-bar display on System Draw (the default) unless the row you are recording says otherwise. Wait 60 seconds after the status item appears so launch work is not in the idle sample. Record the Mac model, macOS version, Watt build, power source, panel state, and display mode next to every figure.

Idle CPU and resident memory for 60 one-second samples, panel closed:

```sh
top -l 60 -s 1 -stats pid,command,cpu,mem,threads -pid "$(pgrep -x Watt)"
```

Wakeups and energy for 30 one-second samples. `powermetrics` needs an administrator:

```sh
sudo powermetrics --samplers tasks --show-process-energy --sample-rate 1000 -n 30 -i 1000
```

In that output, use the `Watt` task block. Repeat the same two commands with the panel held open.

`/usr/bin/time -l` describes the whole process, not the moment the status item appears. The status item is created on the next turns of the main run loop after `applicationDidFinishLaunching`, and the fallback waits an extra 0.5s for the menu bar to materialise. Run:

```sh
/usr/bin/time -l Watt.app/Contents/MacOS/Watt
```

Quit from the status item once it has been visible for a few seconds. Keep the real, user, and sys times and the maximum resident set size. Instruments' App Launch template is the tighter launch measurement when it is available.

### Host result, 18 Nov 2026

**Machine.** MacBook Air (Mac15,12), Apple M3, 16 GB, macOS 27.2 (26B123). Plugged in, drawing from AC. InternalBattery at 90%, not charging. Menu bar on System Draw, update interval "Every 2 seconds". Helper not installed. Load while sampling was about 2.4–3.6, and the 5-minute load was about 3.0–3.2. The Mac had been up for about 45–55 minutes. `top`'s 1-second CPU oscillates with the 2-second sample, so the averages are still noisy. An earlier session on this Mac had a load around 125; this one did not.

**Method used.** `top -l 60 -s 1 -stats pid,command,cpu,idlew,mem,threads` after a 60-second settle, panel closed and then held open. Wakeups are the `IDLEW` delta over those 60 samples. `powermetrics` was skipped because it needs an administrator. Launch is `/usr/bin/time -l` on the binary, with SIGTERM about 6 seconds after the status item appeared. `time` reports that the process terminated abnormally. The same stop was used for both builds. The Homebrew 1.2.0 process had already been running for about 30 minutes when its idle sample started. The pull-request process was a couple of minutes old, so `ps` RSS is not a like-for-like memory comparison. `top` MEM is the figure to compare.

| | Panel closed, before (Homebrew 1.2.0) | Panel closed, after (`9072bf80`) | Panel open, before (Homebrew 1.2.0) | Panel open, after (`9072bf80`) |
| --- | --- | --- | --- | --- |
| CPU % (`top`, 60s average; min–max, median) | 1.147 (0.00–3.30, median 1.00) | 0.852 (0.00–2.50, median 0.65) | 1.347 (0.00–3.40, median 1.25) | 1.190 (0.00–11.70, median 0.80) |
| Wakeups (`top` IDLEW delta over 60s) | 19 | 18 | 20 | 17 |
| Resident memory | `top` MEM 24M; `ps` RSS 64.1 MB (long-running) | `top` MEM 25–26M; `ps` RSS 94.9 MB (fresh process) | `top` MEM 32M; `ps` RSS 76.1 MB | `top` MEM 36–38M; `ps` RSS 108.1 MB |
| Launch (`/usr/bin/time -l`) | 7.09s real, 0.25s user, 0.06s sys; max RSS 93.2 MB; peak footprint 24.0 MB | 7.13s real, 0.25s user, 0.06s sys; max RSS 93.6 MB; peak footprint 24.1 MB | Same launch as the closed-panel column | Same launch as the closed-panel column |

On this run, average and median CPU were lower with the panel closed and with it open. The 11.70% open-panel maximum is one spike. Wakeups differed by a couple of counts on a 60-second window. Launch time matched. Fresh-process RSS was higher than the long-running Homebrew process on this build and on the #56 build, so that RSS gap is not evidence about this change.

**Checks on the same Mac.**

- Menu bar set to "Every 5 seconds": 60 status-item samples over about 67 seconds stayed on a live wattage (11.2 W, then 9.6 W when draw changed). The item did not show "No reading". The preference was restored afterwards.
- Opening the panel after it had been closed for 8 seconds: the 346×426 panel appeared in 514 ms with Charger input, System draw, Battery, and the Components section already visible. The helper is not installed on this Mac, so helper component estimates after a reopen were not checked.

### Follow-up on `95e54274`, same Mac

Taken 11:18–11:22 Australia/Sydney. Load was about 2.1–3.7. The Mac had been up for about 1.5 hours. This build copies `AdapterDetails` and `AppleRawAdapterDetails` on each sample and includes the #56 charger row. Launch was not measured again. The Homebrew 1.2.0 columns are the same earlier sample.

| | Panel closed, before (Homebrew 1.2.0) | Panel closed, after (`95e54274`) | Panel open, before (Homebrew 1.2.0) | Panel open, after (`95e54274`) |
| --- | --- | --- | --- | --- |
| CPU % (`top`, 60s average; min–max, median) | 1.147 (0.00–3.30, median 1.00) | 1.502 (0.00–2.80, median 1.60) | 1.347 (0.00–3.40, median 1.25) | 1.238 (0.00–15.40, median 0.75) |
| Wakeups (`top` IDLEW delta over 60s) | 19 | 30 | 20 | 16 |
| Resident memory (`top` MEM) | 24M | 25M | 32M | 38–39M |

Closed-panel average CPU and wakeups are a little higher than both Homebrew 1.2.0 and the `9072bf80` sample. Open-panel average CPU is still under Homebrew 1.2.0. The 15.40% open-panel maximum is one spike. The 1-second `top` figures are noisy, so this is not treated as a meaningful regression against 1.2.0. The closed-panel delta is the one to watch if a later sample looks worse.

On this build the panel showed **65 W charger**, matching `AdapterDetails` watts of 65. This Mac has no adapter Description or Name. Time to full and time to empty stayed hidden, which is correct while the battery is not charging (`IOPS` time to full and time to empty were 0, and `TimeRemaining` in the registry was 65535). Charger input, System draw, Battery, and the Components section (Helper not installed) appeared with the panel. The "Every 5 seconds" check was on `9072bf80`. The menu-bar deadline did not change in `139c9c0`.

### What these Mac runs did not cover

- `powermetrics` wakeups and energy. The wakeup rows are `top` IDLEW.
- Per Component in the menu bar while the panel is closed.
- A helper sample appearing after the panel is reopened. This Mac has no helper.

## Host result, 9 Dec 2026, macOS CI runner

Taken on the macOS CI runner (`runs-on: xcode-27`), not on the machine from the 18 Nov sample. macOS 27.0.1 (26A434), Apple silicon. Watt 1.4.5 (1004005), Release build. Menu bar on System Draw, interval "Every 2 seconds". Helper not installed. A Setup window appeared at launch and was closed before the 60 second settle, so the idle window is the menu bar with no window on screen. `top` on this OS has no `IDLEW` column. Wakeups are `powermetrics --samplers tasks --show-process-energy --sample-rate 1000 -n 30 -i 1000`, the Watt task's interrupt and package-idle columns, averaged over the one-second samples whose CPU time was at least 1 ms. CPU and resident memory are `top -l 60 -s 1`. Context switches are the `csw` delta over those 60 samples. `/usr/bin/time -l` is the whole process, stopped about 6 seconds after launch.

The 18 Nov CPU and `IDLEW` figures are a different host and a different counter. The comparison for this change is the two CI runs below. Before is `1a6121b` (current main, with the sampler only). After is `c8965d8`, which bounds the detached relaunch waiter. That waiter is a separate shell, not the Watt process, so the menu bar sample is a check that the idle path did not get worse.

The original benchmark used `scripts/measure_idle.sh` on a disposable macOS CI runner. That script now uses the guarded matched benchmark documented below; its new counters are not directly comparable to these historical numbers.

| | Panel closed, updates off, before | Panel closed, updates off, after | Panel open, before | Panel open, after |
| --- | --- | --- | --- | --- |
| CPU % (`top`, 60s average; min–max, median) | 0.442 (0.00–2.30, median 0.30) | 0.398 (0.00–1.40, median 0.40) | 1.128 (0.00–5.80, median 0.80) | 0.832 (0.00–3.20, median 0.80) |
| Wakeups (`powermetrics`, interrupt / package idle, per second) | 1.95 / 1.58 | 1.91 / 1.69 | 2.06 / 1.45 | 1.81 / 0.74 |
| Context switches (`top` `csw` delta over 60s) | 859 | 747 | 1057 | 1285 |
| Resident memory (`top` MEM) | 26M | 25M | 33M | 33M |

With automatic checks left on, the same settle measured closed-panel CPU of 0.855% before and 0.530% after. Wakeups were 2.11 / 1.26 per second before and 1.88 / 1.45 after. Resident memory stayed 25–26M. That check can still be inside its transfer deadline 60 seconds after launch. See the filed follow-up.

| | Before (`1a6121b`) | After (`c8965d8`) |
| --- | --- | --- |
| First on-screen window | 1.68s, then 1.10s on the second launch | 1.77s, then 1.14s on the second launch |
| Launch (`/usr/bin/time -l`, process stopped after about 6s) | 6.13s real, 0.49s user, 0.16s sys; max RSS 92.2 MB; peak footprint 21.9 MB | 6.09s real, 0.48s user, 0.16s sys; max RSS 91.5 MB; peak footprint 21.7 MB |

The first window was titled Setup and was closed before the idle sample. The open-panel row is a 346×345 window opened from the status item. The one-second samples are noisy. Nothing in the Watt rows moved enough to call the menu bar sample a regression or an improvement. The change under test is the detached waiter: it now sleeps 0.25s and stops after 30s, then still opens the new copy.

## Matched Release benchmark

The `performance` label on a same-repository pull request enables the isolated
macOS CI benchmark. It builds the most recent release tag reachable from the
base commit and the tested PR merge tree with the same ad-hoc Release settings
and verified public update configuration. Both builds run on the same runner
in baseline–candidate–candidate–baseline order. The artifact
`matched-performance` contains source SHAs, build logs, raw samples and reports.
Add the `performance-closed` label alongside `performance` for a rerun of just
the quiet-window and launch-transfer rows. This mode retains the four alternating
runs and explicitly skips the open rows, which require separate matched evidence
from the same app sources. Full benchmarking is the default.
No signing secrets are needed for these measurements. Both apps are placed
under a private, unique directory in the runner's Applications folder, as
required by the production updater; the build directories are not supported
install locations. The job verifies the staged signatures, matching executable
and Info.plist, checked update configuration and file digests.

The script accepts a built app and an output directory, and refuses to run
unless the disposable hosted runner explicitly opts in. It writes fixture
preferences only on that runner, starts one owned process, and samples its exact
PID and executable path. Do not run this on a personal Mac.

Cumulative process CPU time, interrupt/package idle wakeups, resident memory
and physical footprint come from `proc_pid_rusage`. Its CPU counters are
Mach absolute ticks, converted to nanoseconds with the host's
`mach_timebase_info`; the raw ticks and numerator/denominator are preserved. Each summary requires
complete samples at one-second intervals. CPU percentages are computed from
CPU time divided by elapsed time, and wake rates from counter deltas. The
launch row also records cumulative counters from process start, first
observation lag, and sampled peak RSS as a lower bound on lifetime peak. Report
variation across the two runs per build rather than a fixed percentage target.
A missing process, reused PID, missing samples, memory or reset counters fails
the measurement. This is distinct from the older `top`/`powermetrics` results.

- With checks off, collect the same 195-second launch horizon as the enabled
  lane so that an erroneous deferred check would be observable. Summarize the
  quiet interval 60–120 seconds after launching the real app. Require
  no visible content window throughout. An ordinary launch with completed
  onboarding presents Settings; the sampler starts immediately and the script
  dismisses only a standard Settings window of the exact Watt PID after five
  seconds, preserving before/after accessibility evidence. Unknown windows are
  left alone, and the quiet row still requires zero visible content windows.
  On systems that no longer expose an
  app-owned status-item window, report it as a launch-relative quiet process
  sample; the exact status-item appearance time cannot be established.
- Attempt to open the real status panel with checks off and again after the enabled-check launch horizon on the disposable runner. Require
  Watt's production presenter log and a visible content window throughout the
  60-second sample. If accessibility or window evidence is missing, the report
  marks that scenario incomplete and the benchmark job fails. Do not compare an unavailable open row to
  a verified panel-open row.
- With automatic checks enabled, collect the entire 195-second launch horizon
  and a separate 60–120-second quiet sample. The full horizon covers both the
  former and new launch delays plus a 60-second manifest deadline under
  ordinary startup. Use process-scoped unified logs from the recorded launch time. The
  evidence must include the keeper, automatic check start, network request
  start and finish, and check outcome (including failed check outcomes). The disabled
  run must independently confirm the keeper log and lack of any observed
  automatic check throughout its observed horizon. Missing evidence makes
  the benchmark job fail as incomplete; preserve raw measurements for
  diagnosis and do not present them as verified transfer evidence.
  Network bytes are not measured by these counters. A delayed transfer is not
  work eliminated; compare the whole horizon separately from the quiet window.

The deterministic sampler deadline, process-wait, opt-in cancellation and panel
fit regression tests remain separate evidence. With full scheduler coalescing
in the test clock, the 30-second predecessor wait uses 110 pauses versus
the former 600-pause limit (#146), and the 60-second maintenance wait uses 219
pauses plus an exit proof versus the former nominal 1,200 pauses (#149).
Real child-process tests cover exit and timeout. These counts demonstrate
scheduling behavior and do not measure those processes' CPU or energy.
The opt-in tests exercise first/late helper answers and cancellation on removal;
scheduler tests exercise the 125-second initial check and the 900-second
minimum/6-hour maximum failed-check backoff at jitter endpoints. They are
separate from measured host costs.

### Panel sizing experiment

Separate local AppKit repeat-fit experiment on macOS 27.3 for #147, 100
consecutive fits of an unchanged hosted panel per measurement (four
alternating repetitions). Default: approximately 1391–1529 ms allocating the
fresh sizing host versus 0.053–0.071 ms using the live controller. Platinum:
582–604 ms versus 0.053–0.104 ms. The live repeat-fit path can reuse already
measured layout, and does not allocate another hosting view. These figures
measure the cached repeat-fit case, not initial or changed-content layout and
not whole-app CPU. The regression tests separately exercise changed-content
growth/shrink and compare dimensions.
