<p align="center">
  <img src="docs/icon.png" width="128" height="128" alt="Watt?">
</p>

<h1 align="center">Watt?</h1>

<p align="center">Native macOS menu-bar app that shows live charger, system and battery power in watts.</p>

<p align="center">
  <a href="https://github.com/ben-ranford/watt/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/ben-ranford/watt?style=flat-square"></a>
  <a href="https://github.com/ben-ranford/watt/releases"><img alt="GitHub downloads" src="https://img.shields.io/github/downloads/ben-ranford/watt/total?style=flat-square"></a>
  <img alt="Requires macOS 13 or later" src="https://img.shields.io/badge/macOS-13%2B-black?style=flat-square">
  <a href="LICENSE"><img alt="MIT licence" src="https://img.shields.io/badge/licence-MIT-blue?style=flat-square"></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/panel-split-dark.png">
    <img src="docs/screenshots/panel-split-light.png" width="640" alt="Default and Platinum power panels.">
  </picture>
</p>

Watt lives in your menu bar and shows where your Mac's power is going: what the charger is supplying, what the Mac is drawing, and whether the battery is filling or emptying. It's free and open source, and it never touches your charging.

## Install

Requires macOS 13 or later.

### Homebrew

```sh
brew install --cask ben-ranford/tap/watt
```

The cask comes from [ben-ranford/homebrew-tap](https://github.com/ben-ranford/homebrew-tap).

### Download

Or grab the latest `.dmg` from [Releases](https://github.com/ben-ranford/watt/releases/latest) and drag Watt into Applications.

## Features

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/menu-bar-split-dark.png">
    <img src="docs/screenshots/menu-bar-split-light.png" width="480" alt="Default and Platinum menu bar readings.">
  </picture>
</p>

- Live system draw in the menu bar, or switch to battery, charger, CPU/GPU, or just the icon
- Optional battery percentage in the menu bar, next to the watts or on its own, and a battery icon that follows the charge
- See the charger’s rated wattage, its USB-C or MagSafe connection, and the serial of an Apple charger when your Mac reports them
- Time to full, or time left on battery
- Right-click the menu bar item to toggle Low Power Mode on supported Macs
- Optional alerts when your charger can't keep up, the battery's full, or it's running low
- Light and dark mode, launch at login, adjustable refresh rate
- Settings, General, Theme: Default is the current Mac look. Platinum is a classic Mac look that follows light and dark mode, with a Blue or Graphite accent
- Power history for the last 6 hours and 7 days, plus battery health and cycle trends for up to a year. To see both in the menu bar panel, turn on **Show battery history in the menu bar panel** in **Settings → Menu Bar**
- Optional carbon-aware use: lower-carbon guidance, a green bolt during qualifying periods, and estimated charger carbon history in Great Britain and Australia’s five NEM regions
- Small desktop and Notification Centre widgets with recent power and battery readings (automatic refresh managed by macOS, manual refresh on macOS 14+)
- Optional relative app energy impact in the panel, using the helper while the panel is open

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/settings-split-dark.png">
    <img src="docs/screenshots/settings-split-light.png" width="880" alt="Settings in Default and Platinum.">
  </picture>
</p>

Charging feeling slow? [Here's how to tell why](https://ben-ranford.github.io/watt/why-is-my-mac-charging-slowly.html). Wondering how Watt stacks up against Stats, AlDente and iStat Menus? [See the comparison](https://ben-ranford.github.io/watt/compare.html).

## FAQ

### Does it limit charging?

No. Watt just shows the numbers. If you want to cap your charge, use AlDente or the Charge Limit option in Battery settings.

### Can I use it from Shortcuts?

Yes. Shortcuts can read the current sample, open the panel or Settings, and change the menu-bar display. The manual check is [docs/shortcuts.md](docs/shortcuts.md).

### Why does it ask for a helper?

Watt uses the optional helper for component power estimates, relative app energy impact and to change Low Power Mode. Setup asks for your password once and macOS may ask you to allow the helper in Login Items. You can skip setup or remove the helper in Settings.

The panel shows when Low Power Mode is active, even without the helper. The menu toggle sets both the battery and power adapter profiles. Turning it off sets both to Automatic.

### Does it send my readings anywhere?

No. Readings, app impact and widget snapshots stay on your Mac, and there's no analytics. Power history is kept for 7 days and daily battery health samples for up to a year. Update checks can be turned off in Settings. If you opt in to carbon-aware use, Watt? fetches public grid data from [NESO](https://carbonintensity.org.uk/) (CC BY 4.0, national operational CO₂) or, in Australia’s NEM, [Open Electricity](https://openelectricity.org.au/) (The Superpower Institute, five-minute data under [CC BY-NC 4.0](https://creativecommons.org/licenses/by-nc/4.0/) for [non-commercial Community use](https://platform.openelectricity.org.au/license)) or [AEMO](https://www.aemo.com.au/energy-systems/electricity/national-electricity-market-nem/market-operations/settlements-and-payments/settlements/carbon-dioxide-equivalent-intensity-index) (weekly daily CO₂e factors). Watt calculates local-generation operational CO₂ intensity from Open Electricity’s published energy and emissions. Great Britain supports forecasts and Australian live data supports comparisons with the past day. Requests use the grid region and fixed date ranges, and your power readings stay on your Mac. You can choose a grid manually or request one-time location detection, which saves only the confirmed grid. Carbon history is enabled when you opt in and covers up to 30 days. You can turn off recording, disable lookups or clear that history in Settings.

## Support

Found a bug or have an idea? [Open an issue](https://github.com/ben-ranford/watt/issues). If you'd like to chip in, [GitHub Sponsors](https://github.com/sponsors/ben-ranford) is appreciated but never expected.

Want to build it yourself? See [CONTRIBUTING.md](CONTRIBUTING.md).

## Licence

[MIT](LICENSE) © 2026 Benjamin Ranford
