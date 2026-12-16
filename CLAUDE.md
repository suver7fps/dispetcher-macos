# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

«Диспетчер» — a native SwiftUI macOS app replicating the Performance tab of the Windows Task Manager (CPU, memory, disks, network, GPU, battery). The UI, README and commit messages are in Russian; keep them that way.

## Build and run

There is no Xcode project, package manifest, test suite or linter. Everything is compiled by one `swiftc` call in `build.sh`.

```bash
./build.sh                          # → build/Диспетчер.app (ad-hoc signed)
open "build/Диспетчер.app"
Icon/make-icon.sh                   # regenerate Icon/AppIcon.icns from Icon/render.swift (variant "A3")
```

- `build.sh` compiles `Sources/*.swift` with `-swift-version 5 -parse-as-library`, targeting macOS 14. Swift 5 mode is deliberate: it avoids Swift 6 strict-concurrency errors around the `Timer`/`Thread`/`Process` callbacks (they hop to the main actor with `MainActor.assumeIsolated` / `DispatchQueue.main.async`).
- `build.sh` writes `Info.plist` inline and copies the committed `Icon/AppIcon.icns`; it does not run `make-icon.sh`.
- The user runs the installed copy from `/Applications/Диспетчер.app` (needed for Spotlight). After a change, verify by rebuilding, quitting the running app (`pkill -x PerfMonitor` — the executable keeps its old name), and replacing that copy with `ditto`.
- Keep bundle id `local.perfmonitor` and executable name `PerfMonitor`: changing the bundle id resets the user's settings (`freqAutoStart`, `showDiskImages`, `cpuPerCore` in UserDefaults).

## Architecture

**Data flow.** `Monitor` (`@MainActor ObservableObject`, Monitor.swift) owns a `Timer` (interval 0.5/1/4 s from the «Вид» menu). Each `tick()` calls the stateful samplers, which compute rates from deltas against their own previous counters, then publishes snapshot structs and appends to `hist: [String: [Double]]` — 60-point rolling series keyed by strings such as `cpu`, `cpu.sys`, `core<N>`, `mem`, `disk.<bsd>.active|read|write`, `net.<bsd>.send|recv`, `gpu*`, `temp.cpu`, `temp.gpu`, `freq.cpu`, `bat.load`. Views read them through `m.series(key)`, so a new graph means pushing a new key in `tick()` and reading it in a view.

**Samplers** (one concern per file):
- `Metrics.swift`: CPU (`host_processor_info`), memory (`host_statistics64`, Activity-Monitor-style app/wired/compressed/cached), disks (IOKit `IOBlockStorageDriver` "Statistics"), volumes, network (`sysctl NET_RT_IFLIST2` 64-bit counters + SystemConfiguration names + `getifaddrs`), GPU (`IOAccelerator` PerformanceStatistics).
- `Sensors.swift`: temperatures from AppleSMC (`Tp*`/`Te*` = P/E cores, `Tg*` = GPU, Intel `TC*`/`TG*`) with private IOHID as fallback and for NAND/battery sensors; frequencies/power from `powermetrics`.
- `Battery.swift`: `AppleSmartBattery` properties and charge history parsed from `pmset -g log` (loaded once in the background; live points are appended every 60 s).

**UI** (`Views.swift`): `ContentView` = `Sidebar` (rows with sparklines, `Section` enum for selection) + one page per section. `GraphView` is a `Canvas` with an optional second series (filled = kernel time, dashed = write/send). `StatsSection` uses fixed-width big-stat columns on purpose so changing values do not shift the layout.

**Frequencies need root.** `PowerMetricsRunner` runs `sudo -n /usr/bin/powermetrics …` and parses NUL-separated plist samples from stdout. On the first failure it installs `/etc/sudoers.d/dispetcher` once via an `osascript … with administrator privileges` prompt (validated with `visudo -cf`); the rule allows only the exact argument list in `PowerMetricsRunner.pmArgs`. If you change those arguments, the rule stops matching and the user is asked for the password again. «Вид → Удалить разрешение на частоты…» removes the rule.

## Non-obvious facts learned on real hardware (Apple M4, macOS 27)

- On Apple Silicon logical CPUs are numbered E-cores first (`SystemInfo.coreKind`).
- The SMC `KeyData` struct must be exactly 80 bytes; `KeyInfo` needs explicit trailing padding, otherwise every SMC call fails.
- `powermetrics` reports GPU `freq_hz` in MHz (CPU values are in Hz); the parser normalises it.
- `pmset -g log` truncates long lines (`Charge: 8` instead of `80`); the regex only accepts a charge followed by `%` or `)`.
- `volumeAvailableCapacityForImportantUsage` is 0 for non-APFS volumes (ExFAT, FAT, NTFS, HFS+); fall back to `volumeAvailableCapacity`.
- APFS volumes are mapped to their physical disk by walking IORegistry parents from the volume's BSD name; volumes of one container share capacity, so disk usage deduplicates by total size. Disk images (`Physical Interconnect` = "Virtual Interface") are hidden unless «Показывать образы дисков» is on.

## Repository

Public on GitHub as `suver7fps/dispetcher-macos`. Commits use the repo-local GitHub noreply identity already set in `.git/config`; do not change it to a personal email. `build/` is ignored.
