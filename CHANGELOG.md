# Changelog

## [1.8.1](https://github.com/ben-ranford/watt/compare/v1.8.0...v1.8.1) (2026-12-28)


### Bug Fixes

* **ci:** validate dependency updates without signing credentials ([#173](https://github.com/ben-ranford/watt/issues/173)) ([726800e](https://github.com/ben-ranford/watt/commit/726800ed196d579865808c45d14a4f9be1f07867))
* **pages:** prevent stale stylesheet cache breaking new markup ([#179](https://github.com/ben-ranford/watt/issues/179)) ([80c1e61](https://github.com/ben-ranford/watt/commit/80c1e61fd0d63a742f0cf720029b52d06319753b))
* **watt:** resolve Sonar quality findings ([#180](https://github.com/ben-ranford/watt/issues/180)) ([d06c8dc](https://github.com/ben-ranford/watt/commit/d06c8dc9647ca18abbbc4a86270309aeaae9b3a8))

## [1.8.0](https://github.com/ben-ranford/watt/compare/v1.7.0...v1.8.0) (2026-12-28)


### Features

* **menu-bar:** show optional battery history in the panel ([#175](https://github.com/ben-ranford/watt/issues/175)) ([674ed9c](https://github.com/ben-ranford/watt/commit/674ed9cdadc57823a5c19eb05318f2909972d182))

## [1.7.0](https://github.com/ben-ranford/watt/compare/v1.6.0...v1.7.0) (2026-12-21)


### Features

* add opt-in regional carbon guidance ([#171](https://github.com/ben-ranford/watt/issues/171)) ([9de3064](https://github.com/ben-ranford/watt/commit/9de30644809e8277f1c0df91b53245ab5e570c5f))

## [1.6.0](https://github.com/ben-ranford/watt/compare/v1.5.2...v1.6.0) (2026-12-18)


### Features

* add battery health, power widgets and relative app energy impact ([#163](https://github.com/ben-ranford/watt/issues/163)) ([fbfdd4f](https://github.com/ben-ranford/watt/commit/fbfdd4f93659551d577ff82a1bed842c06ce8c14))


### Bug Fixes

* address signed 1.6.0 device feedback ([#168](https://github.com/ben-ranford/watt/issues/168)) ([f666beb](https://github.com/ben-ranford/watt/commit/f666beb59bdd3817725093808ba66f45e58161cf))

## [1.5.2](https://github.com/ben-ranford/watt/compare/v1.5.1...v1.5.2) (2026-12-18)


### Bug Fixes

* **performance:** reduce launch polling and panel layout churn ([#159](https://github.com/ben-ranford/watt/issues/159)) ([957f123](https://github.com/ben-ranford/watt/commit/957f123eb3cbb71d827f49ea197ab0ab90a4886f))

## [1.5.1](https://github.com/ben-ranford/watt/compare/v1.5.0...v1.5.1) (2026-12-18)


### Bug Fixes

* **menu-bar:** preserve status item placement across updates ([#155](https://github.com/ben-ranford/watt/issues/155)) ([9b64d51](https://github.com/ben-ranford/watt/commit/9b64d51d77253287e270f5da8130a7e98463f3a8))

## [1.5.0](https://github.com/ben-ranford/watt/compare/v1.4.5...v1.5.0) (2026-12-17)


### Features

* add App Intents and Shortcuts actions ([#63](https://github.com/ben-ranford/watt/issues/63)) ([82ca5e7](https://github.com/ben-ranford/watt/commit/82ca5e7fae50dc5e8443eb81f83faf35ddc402dc))
* **helper:** allow Touch ID for helper removal and update ([#142](https://github.com/ben-ranford/watt/issues/142)) ([4fdf087](https://github.com/ben-ranford/watt/commit/4fdf0870af7fd2a17aba84d5317a03f4424f53a0))
* **menu-bar:** show charger serial and physical connector ([#133](https://github.com/ben-ranford/watt/issues/133)) ([30f068f](https://github.com/ben-ranford/watt/commit/30f068ff0767c5fe3cf8a1dd7d34a2abd4d24fbb))
* play the setup bolt once when What's New finishes ([#132](https://github.com/ben-ranford/watt/issues/132)) ([962c261](https://github.com/ben-ranford/watt/commit/962c261c1cdcae45d8704e790cbe95e4faf0c2df))
* **power:** add Low Power Mode control ([#134](https://github.com/ben-ranford/watt/issues/134)) ([0137201](https://github.com/ben-ranford/watt/commit/01372017c8fe7cdc51319266c3b8e74866d18994))
* record usage and power history with charts ([#145](https://github.com/ben-ranford/watt/issues/145)) ([e4d7e33](https://github.com/ben-ranford/watt/commit/e4d7e3305a30f5590f9318f9e7c718cb97998449))
* **settings:** add the Platinum theme ([#136](https://github.com/ben-ranford/watt/issues/136)) ([bca286f](https://github.com/ben-ranford/watt/commit/bca286f1ba4be3b2a09850008240a79c31de3227))
* **updates:** check and install updates in the background ([#102](https://github.com/ben-ranford/watt/issues/102)) ([8a20fce](https://github.com/ben-ranford/watt/commit/8a20fcee81e3ed1931f857d93efe1d8e0c5a0b8c))


### Bug Fixes

* discard stale staged updates that disable checks ([#129](https://github.com/ben-ranford/watt/issues/129)) ([f4429ad](https://github.com/ben-ranford/watt/commit/f4429ad54c45840f777a7b67439e15bc692cde77))
* **helper:** accept an explicit same-build helper reinstall ([#140](https://github.com/ben-ranford/watt/issues/140)) ([5821f59](https://github.com/ben-ranford/watt/commit/5821f59689ea5922e46f11e30620895d7d439a86))
* **helper:** wait for the administrator password prompt ([#116](https://github.com/ben-ranford/watt/issues/116)) ([a7fdff4](https://github.com/ben-ranford/watt/commit/a7fdff43d1d016e4782015b85d3f175013061dfb))
* **menu-bar:** hide Components when the helper is absent ([#153](https://github.com/ben-ranford/watt/issues/153)) ([10472cb](https://github.com/ben-ranford/watt/commit/10472cb70cc690178407aa461c2b5fd61a07196a))
* **menu-bar:** show the item after a helper upgrade relaunch ([#117](https://github.com/ben-ranford/watt/issues/117)) ([00bc344](https://github.com/ben-ranford/watt/commit/00bc344931a537c524cbb59004d2d387a8af06bd))
* **onboarding:** close the setup window when setup is already finished ([#138](https://github.com/ben-ranford/watt/issues/138)) ([66cddeb](https://github.com/ben-ranford/watt/commit/66cddeb465541d8280021bb7849d1dab79f91562))
* read whole-system watts from the SMC ([#72](https://github.com/ben-ranford/watt/issues/72)) ([dba65af](https://github.com/ben-ranford/watt/commit/dba65af20d3788275c3be6dd0f970438930f3a51))
* **settings:** register Watt to open at login ([#152](https://github.com/ben-ranford/watt/issues/152)) ([494a107](https://github.com/ben-ranford/watt/commit/494a1070927690c9da116b6aeaa4a4e4726e58f1))
* **updates:** explain when the install location blocks updates ([#108](https://github.com/ben-ranford/watt/issues/108)) ([0f048d9](https://github.com/ben-ranford/watt/commit/0f048d94fcbc040d4d0cc78facde4c46829881bb))


### Performance Improvements

* cut the largest idle regression since 1.2.0 ([#144](https://github.com/ben-ranford/watt/issues/144)) ([86be68d](https://github.com/ben-ranford/watt/commit/86be68ddafa694a5830e3c5fcc20fab92c93ec67))

## [1.4.5](https://github.com/ben-ranford/watt/compare/v1.4.4...v1.4.5) (2026-12-07)


### Bug Fixes

* **menubar:** keep status item visible on launch ([#123](https://github.com/ben-ranford/watt/issues/123)) ([aaa2003](https://github.com/ben-ranford/watt/commit/aaa20030dccb5b853d052c46d81744b104fc5135))

## [1.4.4](https://github.com/ben-ranford/watt/compare/v1.4.3...v1.4.4) (2026-12-04)


### Bug Fixes

* **updater:** finish manual update checks and honour cancel ([b1c0190](https://github.com/ben-ranford/watt/commit/b1c0190eeeeba3cdde20b2cd65752243239cb9c8))

## [1.4.3](https://github.com/ben-ranford/watt/compare/v1.4.2...v1.4.3) (2026-12-04)


### Bug Fixes

* **updater:** relaunch and restore state after installing an update ([b9e8f5a](https://github.com/ben-ranford/watt/commit/b9e8f5ac9020b0f58a7d65dad4fc73fe45982872))

## [1.4.2](https://github.com/ben-ranford/watt/compare/v1.4.1...v1.4.2) (2026-12-03)


### Bug Fixes

* **menubar:** fit the dropdown to the components section ([#109](https://github.com/ben-ranford/watt/issues/109)) ([ed83efe](https://github.com/ben-ranford/watt/commit/ed83efe7e49edb0f5af21bfbd3cbea7db14f1d9e))
* **menubar:** follow helper answers in the components row ([#110](https://github.com/ben-ranford/watt/issues/110)) ([3c371cd](https://github.com/ben-ranford/watt/commit/3c371cda2b72ab75ede8c3e27b34b8862ddc46eb))

## [1.4.1](https://github.com/ben-ranford/watt/compare/v1.4.0...v1.4.1) (2026-11-30)


### Bug Fixes

* **helper:** avoid main actor trap in XPC error handlers ([#106](https://github.com/ben-ranford/watt/issues/106)) ([cef6852](https://github.com/ben-ranford/watt/commit/cef6852dba19d0c14c9e33d5edc2145e14df4aac))
* **helper:** update an older helper before handover ([#94](https://github.com/ben-ranford/watt/issues/94)) ([3a4e662](https://github.com/ben-ranford/watt/commit/3a4e6629cfede597dfd36d961f1253139734e5e1))
* **release:** tag draft releases before the next pull request ([#98](https://github.com/ben-ranford/watt/issues/98)) ([874fc80](https://github.com/ben-ranford/watt/commit/874fc80096017fced2cdc2f86db2af78a2ce806b))
* **settings:** cap window height and scroll content ([#105](https://github.com/ben-ranford/watt/issues/105)) ([29fc0f7](https://github.com/ben-ranford/watt/commit/29fc0f78d6d6027ed9e1682e99b6420ec555c7b7))
* **updates:** prevent software update window content from clipping ([#99](https://github.com/ben-ranford/watt/issues/99)) ([3a21862](https://github.com/ben-ranford/watt/commit/3a218627a3baf0993ad8d418fa76ca5f29726474))

## [1.4.0](https://github.com/ben-ranford/watt/compare/v1.3.2...v1.4.0) (2026-11-26)


### Features

* The menu bar can show your battery percentage, after the watts or on its own, and can use a battery icon instead of the bolt. Both are off until you turn them on in Settings, and only appear on a Mac with a battery. (#79)
* Finishing setup ends with a lightning strike on Done. (#87)


### Bug Fixes

* The menu bar item keeps the same width as the reading changes, so the items next to it stay put. (#75)
* Settings and the website use plainer punctuation. (#85)
* More of the app's own checks run on every build. (#95)

## [1.3.2](https://github.com/ben-ranford/watt/compare/v1.3.1...v1.3.2) (2026-11-26)


### Bug Fixes

* Install Helper finishes after you enter your password, including on a Mac that never had the helper, and it finishes an install that stopped part way. (#86)
* Installing the helper never waits forever. If it takes too long or is cancelled, Watt? says so and you can try again. (#86)
* Settings and the menu bar panel show the helper's real state, such as "Not finished" or "Other copy", instead of always "Not installed". (#86)
* The menu bar keeps showing a reading when a busy Mac uses more power than the charger gives. (#86)
* The helper screen explains what the helper is for. (#86)
* Remove Helper works, and Check for Updates works in the copy of Watt? that the helper keeps safe. (#84)

## [1.3.1](https://github.com/ben-ranford/watt/compare/v1.2.0...v1.3.1) (2026-11-25)

1.3.1 is the first published release with the 1.3.0 changes. It also fixes the release check that stopped 1.3.0 from being published.

### Features

* See CPU and GPU power separately. With the helper on, the panel shows a CPU estimate and a GPU estimate. (#73)
* The panel shows your charger's wattage and how long until the battery is full or empty. (#56)
* Updates roll out gradually, and Watt? shows what changed once after it updates. (#54)
* Subtle motion in the panel and windows. (#53)

### Bug Fixes

* Plainer wording on every first-run screen. (#69)
* First run offers the helper before you pick what the menu bar shows, so CPU and GPU are ready to choose. (#70)
* Checking for updates no longer gets stuck on "Checking…". If Watt? can't connect, it says so. (#67)
* System draw and battery readings now show in the panel while your Mac runs on battery. (#71)
* Release notes in the update window show headings and bullets on separate lines. (#59)
* Fixed the release check that stopped 1.3.0 from being published. (#81)

### Performance Improvements

* Uses less energy at idle while the menu bar keeps updating on time. (#57)

## [1.3.0](https://github.com/ben-ranford/watt/compare/v1.2.0...v1.3.0) (2026-11-25)

Not published. Superseded by 1.3.1, which ships these changes.


### Features

* **helper:** decode powermetrics samples into component readings ([#73](https://github.com/ben-ranford/watt/issues/73)) ([c085392](https://github.com/ben-ranford/watt/commit/c0853929233f32aa0264631b0f59f965e6d906c8))
* show adapter wattage and time remaining in the panel ([#56](https://github.com/ben-ranford/watt/issues/56)) ([01a3681](https://github.com/ben-ranford/watt/commit/01a36818e320fbb0a90049e26e3bf518c31bca60))
* stage update rollouts and show what changed once ([#54](https://github.com/ben-ranford/watt/issues/54)) ([9149256](https://github.com/ben-ranford/watt/commit/91492565926b0ebbbd18061cb81b6490eb9a1253))
* subtle UI motion ([#53](https://github.com/ben-ranford/watt/issues/53)) ([b25e899](https://github.com/ben-ranford/watt/commit/b25e89979dec45439f685f42f51530ddb942fe1d))


### Bug Fixes

* **onboarding:** install helper before choosing components ([#70](https://github.com/ben-ranford/watt/issues/70)) ([b32e769](https://github.com/ben-ranford/watt/commit/b32e769eb4de44334c446d0a935c237b69242d6d))
* **onboarding:** plain the first-run copy ([#69](https://github.com/ben-ranford/watt/issues/69)) ([e9c776c](https://github.com/ben-ranford/watt/commit/e9c776c8bc7e3a03d08dc9d994406f89410f8449))
* render release note headings and bullets on separate lines ([#59](https://github.com/ben-ranford/watt/issues/59)) ([0573c4d](https://github.com/ben-ranford/watt/commit/0573c4d7bea6ac5302d1004571b23906f5bf3208))
* **telemetry:** read signed BatteryPower so panel shows on battery ([#71](https://github.com/ben-ranford/watt/issues/71)) ([bfc15cc](https://github.com/ben-ranford/watt/commit/bfc15ccb831f830d1852cebb369b7a969b4dc9e8))
* **updates:** finish a check when the manifest request completes ([#67](https://github.com/ben-ranford/watt/issues/67)) ([440b392](https://github.com/ben-ranford/watt/commit/440b392f7016d102b6cfe3b954635e68078f3c2d))


### Performance Improvements

* cut idle sampling while the menu bar keeps its cadence ([#57](https://github.com/ben-ranford/watt/issues/57)) ([8f89387](https://github.com/ben-ranford/watt/commit/8f89387b38468f716e4f6bef6a23e53f4cdc279c))

## [1.2.0](https://github.com/ben-ranford/watt/compare/v1.1.1...v1.2.0) (2026-11-11)


### Features

* add low-battery alerts and configurable notification thresholds ([#48](https://github.com/ben-ranford/watt/issues/48)) ([7bc3add](https://github.com/ben-ranford/watt/commit/7bc3add0b9fb6aa04e5fd52f7c548fefcfac7af9))


### Bug Fixes

* don't block launch when the app is in Downloads ([#51](https://github.com/ben-ranford/watt/issues/51)) ([275a497](https://github.com/ben-ranford/watt/commit/275a4979eec8389157558cbb0c716fd92c95b4f2))

## [1.1.1](https://github.com/ben-ranford/watt/compare/v1.1.0...v1.1.1) (2026-11-11)


### Bug Fixes

* modern Homebrew cask and version-agnostic live manifest test ([#44](https://github.com/ben-ranford/watt/issues/44)) ([cddf121](https://github.com/ben-ranford/watt/commit/cddf121e97ea5d099fb22b54b4759c9f81cb329b))
* quit the previous Watt after a successful update handoff ([#46](https://github.com/ben-ranford/watt/issues/46)) ([73fc96e](https://github.com/ben-ranford/watt/commit/73fc96e7d864549a24f0de7a25aa855a49ac2066))

## [1.1.0](https://github.com/ben-ranford/watt/compare/v1.0.1...v1.1.0) (2026-11-11)


### Features

* show release notes in the update prompt ([#40](https://github.com/ben-ranford/watt/issues/40)) ([0c0036e](https://github.com/ben-ranford/watt/commit/0c0036e66a3fbc4cc8ead9d2c509e904fc2ca947))


### Bug Fixes

* first-run polish from fresh-install test ([#42](https://github.com/ben-ranford/watt/issues/42)) ([364379f](https://github.com/ben-ranford/watt/commit/364379fd86141c882f7744c253aee589932a401c))
* ship the real app icon in place of placeholder art ([#41](https://github.com/ben-ranford/watt/issues/41)) ([c9ad867](https://github.com/ben-ranford/watt/commit/c9ad8676a3b96429610f2b3c833896958ca6b782))

## [1.0.1](https://github.com/ben-ranford/watt/compare/v1.0.0...v1.0.1) (2026-11-10)


### Bug Fixes

* compile update endpoints into the release Info.plist ([#30](https://github.com/ben-ranford/watt/issues/30)) ([210ff87](https://github.com/ben-ranford/watt/commit/210ff876405405000b9ae320e3a4296b799bb135))

## [1.0.0](https://github.com/ben-ranford/watt/compare/v1.0.0...v1.0.0) (2026-11-10)


### Features

* initial public release of Watt ([6f7df28](https://github.com/ben-ranford/watt/commit/6f7df28df9f678cf24875eb076b45c1d1b4c69f2))

## Changelog
