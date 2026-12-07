exec(open('/workspace/watt-platinum-spec/work/gen/build.py').read())
T=json.load(open(W+'work/gen/tokens_md.txt'))
journeys=json.load(open(W+'work/journeys.json'))

def L(n,mode='L'):
    return f'`{n}`'

out=[]
w=out.append

w(f'''# Watt? Platinum theme: implementation spec

Status: approved prototype, ready to build. Repo: `ben-ranford/watt` (main at `0f048d9`, v1.4.5, SwiftUI plus AppKit, macOS menu-bar app).
Source of truth: Figma file `{FILE}` (the "Watt" file), page **Platinum theme** (node `85:3146`), plus the **Platinum kit** file `qeRURtj9YC4nhw3wIZ1XyH` (variables, components, pixel icon).
This document is written for a coding agent that has **no Figma access**. Everything needed is either in this file or in `assets/` next to it.

Contents

1. How to use this spec and folder layout
2. Authorised scope and the bolt animation requirement
3. Design language in one page
4. Tokens (colour per mode, metrics, type, effects)
5. Rendering recipes (bevels, ring, stripes, shadows, pixel snapping)
6. Components: anatomy and states
7. Screens: default-theme screen to Platinum board, with layout notes
8. Parity table (every default screen, state and feature)
9. Boards added for parity, and what could not be built
10. What the app lacks today
11. Fit with current code
12. Bolt animation replay after an update
13. Suggested build order
14. Open questions and risks
15. Appendix: node index and asset index

---

## 1. How to use this spec and folder layout

* Light = the **Blue** mode of the Color collection (the default Platinum look, lavender accent). Dark = **Blue Dark**. Two further modes, **Graphite** and **Graphite Dark** (grey accent), exist in the kit and in a few boards (Panel Charging, Settings Menu Bar). Treat them as an accent variant (section 11.6).
* Every board has a Light and a Dark twin. Dark boards are structural clones of the Light ones with the Blue Dark variable mode set, so **layout is identical between modes and only token values change**.
* Boards are drawn at 1x. All PNGs in `assets/boards/` are **2x exports** (so a 720 pt wide board is 1440 px wide). The file name carries the Figma node id after a double underscore, for example `first-run-1-welcome-light__89-2441.png` is node `89:2441`.
* Board names are the Figma names. Light and Dark names end in `/ Light` and `/ Dark`.
* All dimensions in this spec are points (1 Figma px = 1 pt at 1x).

```
watt-platinum-spec/
  SPEC.md                         this file
  assets/
    boards/original/              64 approved boards (32 pairs), 2x PNG
    boards/added/                 114 boards added for parity (57 pairs), 2x PNG
    boards/battery-mode/          9 Platinum boards from the Battery mode page, 2x PNG
    icon/                         pixel Watt? icon, SVG (32, 16) and PNG (1x, 4x, 8x), nearest-neighbour
    svg/                          kit glyphs (checkmark, mixed, radio dot, arrows, disclosure, command, grow,
                                  system menu), Watt glyphs (bolt, battery, plug, chip), progress stripes
    patterns/                     title-bar stripe patterns (light and dark mode)
    kit-dumps/                    machine-readable dumps of every kit component (fills with bound token names,
                                  strokes, radii, effects, geometry) and the resolved variable table
  work/                           build scripts and working files (not needed to implement)
```

`assets/kit-dumps/c_kit_*.txt` is the lowest-level reference. Each line is `node type, name, size, @position, auto-layout (AL:H/V, gap, padding, alignment), fills (token name and value), stroke (token, weight, side), radius, effects`. When this spec and a dump disagree, the dump wins.

---

## 2. Authorised scope and the bolt animation requirement

Benjamin approved the prototype ("it lgtm") and asked for two things:

1. Start adding the Platinum theme to the app.
2. After an update, **the bolt animation should play again when the app first starts up, with the What's New window triggering it.**

Benjamin also required complete parity first, because features were added after the mockups. Section 8 is that parity table; section 9 lists the boards created to close the gaps. Item 2 is specified in section 12.

---

## 3. Design language in one page

Classic Mac OS 8/9 "Platinum", rendered on the pixel grid.

* **Surfaces**: mid grey `window/bg` (#DDDDDD) with white content wells. Everything is square except push buttons (4 pt radius), the default-button ring (8 pt radius) and the small round radio.
* **Borders**: 1 pt solid black (`window/frame`, `control/border`). Disabled controls use `control/border-disabled`.
* **Depth**: no blur anywhere. Raised controls get a 1 pt white top-left and 1 pt grey bottom-right inner bevel; inset wells reverse it; pressed controls go dark grey (`control/face-pressed`) with white text. Windows get a hard 1 pt offset shadow, menus a 2 pt one.
* **Title bars**: 22 pt tall (13 pt for utility windows), horizontal 1 pt stripes alternating light and dark either side of a centred title, with a close box on the left and zoom and collapse boxes on the right.
* **Default button**: the push button wrapped in a 3 pt black ring (8 pt outer radius) with 4 pt padding.
* **Accent**: lavender in Blue modes (`control/accent` #6666CC, `control/accent-dark` #333399 for menu highlight), neutral grey in Graphite modes.
* **Type**: Pixelify Sans for interface text, VT323 for power readings. Fixed pixel sizes, no tracking.
* **Desktop**: boards sit on a solid `desktop/bg` (blue #5B5BA8, night #26264D in dark) with the Platinum menu bar across the top (20 pt, 1 pt black bottom rule). The desktop and the faux menu bar are **board scenery only; do not implement them**. The real menu bar is macOS's.
* **Pixel icon**: the Watt? app icon is a 32 pt pixel-art "?" bolt tile, with a 16 pt variant (`assets/icon/`).

Real UI (not scenery) is: windows and their chrome, the status panel, the right-click menu, the status item contents, dialogs and alerts.

---

## 4. Tokens

Figma variable collections (kit file): **Primitives** (31), **Color** (37 semantic tokens, 4 modes), **Metrics** (27), **Type** (7). A resolved dump is in `assets/kit-dumps/variables-resolved.txt`.

### 4.1 Primitives

{T['pt']}
Alpha: every colour in the system is fully opaque. There are no alpha tokens. The only translucency is disabled glyph and icon opacity (**0.4**) in the kit.

### 4.2 Colour tokens by mode

Light alias is the primitive the Blue token is bound to. Graphite differs from Blue only in the accent tokens (`control/accent*`, `focus/ring`, `selection/text-bg`, `menu/highlight-bg`, `scroll/thumb`, `progress/fill`, `desktop/bg`).

{T['ct']}
Reading the table: `bevel/highlight`, `bevel/shadow` and `bevel/dark-shadow` are the three bevel colours. The kit's effect styles (4.5) hard-code the light-mode greys, so dark boards (which reuse those styles) show light bevels on dark chrome. **Recommended for the app: derive bevels from these three tokens**, which gives subtle dark bevels (#666666 highlight, #222222 shadow, #000000 dark shadow in Dark). See open question 14.4.

### 4.3 Metrics

{T['mt']}
Sizes in use across boards: push button 20 pt tall and at least 68 pt wide; default button 34 pt tall (20 pt button, inset 7 pt on every side: 3 pt ring stroke plus 4 pt padding); checkbox and radio 12 x 12 with 6 pt gap to label; pop-up 20 pt tall, 140 pt wide in Settings; edit text 22 pt; tab 22 pt; scroll bar 16 pt; menu item 18 pt; menu bar 20 pt; title bar 22 pt; list row 18 pt.

### 4.4 Type

{T['tt']}
Text styles (no tracking, no case change, all left-aligned unless noted):

| Style | Font | Weight | Size | Line height | Used for |
|---|---|---|---|---|---|
| `System/Regular` | Pixelify Sans | Regular | 12 | 16 | Body, buttons, menu items, checkbox and radio labels, tab labels (back) |
| `System/Emphasized` | Pixelify Sans | Bold | 12 | 16 | Window headings, selected tab, alert message, state label in panel header, release-note title |
| `Application/Regular` | Pixelify Sans | Regular | 10 | 13 | Secondary copy, list rows, edit text, release-note detail |
| `Application/Emphasized` | Pixelify Sans | Bold | 10 | 13 | Section labels ("Components") |
| `Small/Regular` | Pixelify Sans | Regular | 9 | 12 | Footnotes, setting descriptions, charger description line |
| `Large/Emphasized` | Pixelify Sans | Bold | 14 | 18 | Step header title (first run and update windows) |
| `Mono/Regular` | VT323 | Regular | 14 | 14 | Menu-bar status reading, panel reading values |
| `Watt Platinum/Reading Large` | VT323 | Regular | 32 | 30 | The big panel reading ("+42.1 W") |

Colour of text is by role: `text/primary`, `text/secondary` (descriptions, details), `text/disabled`, `text/inverse` (on pressed buttons and highlighted menu rows).

### 4.5 Effect styles

| Style | Definition |
|---|---|
| `Bevel/Raised` | inner shadow #FFFFFF offset (1,1) blur 0; inner shadow #888888 offset (-1,-1) blur 0 |
| `Bevel/Raised Deep` | #FFFFFF (1,1); #888888 (-2,-2); #555555 (-1,-1), all inner, blur 0 (bevel buttons) |
| `Bevel/Inset` | inner #888888 (1,1); inner #FFFFFF (-1,-1) (wells, tracks, progress) |
| `Bevel/Pressed` | inner #555555 (1,1); inner #888888 (-1,-1) |
| `Shadow/Window` | drop #555555 (1,1) blur 0 spread 0 |
| `Shadow/Menu` | drop #555555 (2,2) blur 0 spread 0 |
| `Focus/Ring` | drop #9999FF (0,0) blur 0 **spread 2** (a 2 pt outside ring; token `focus/ring`) |

A positive inner-shadow offset (1,1) paints the **top and left** edge; (-1,-1) paints the **bottom and right** edge.

---

## 5. Rendering recipes

SwiftUI/AppKit sketches. Names are suggestions.

```swift
// 1 pt edge bevel as two inset strokes (no blur). Top/left = highlight, bottom/right = shadow.
struct PlatinumBevel: ViewModifier {{
    var highlight: Color, shadow: Color, deep: Color? = nil   // from bevel/* tokens
    func body(content: Content) -> some View {{
        content.overlay(alignment: .topLeading)    {{ EdgePair(highlight, .topLeft) }}
               .overlay(alignment: .bottomTrailing) {{ EdgePair(shadow, .bottomRight) }}
    }}
}}
// EdgePair draws two 1 pt rectangles (a horizontal and a vertical one) INSIDE the border.
```

* **Border** is an *inside* 1 pt stroke: `rect.inset(by: 0.5).stroke(lineWidth: 1)` or `strokeBorder`.
* **Raised button**: face `control/face`, border `control/border`, radius 4, bevel Raised. **Pressed**: face `control/face-pressed`, text `text/inverse`, bevel Pressed. **Disabled**: face `control/face-disabled`, border `control/border-disabled`, text `text/disabled`, no bevel.
* **Default button**: outer box = `window/bg`, 3 pt inside stroke `control/border`, radius 8, padding 4; inside it a normal push button. Pressed state darkens only the inner button.
* **Inset well** (list box, progress track, scroll track): `Bevel/Inset` (grey top-left, white bottom-right).
* **Title bar stripes**: 11 pt tall region, 11 one-point rows, row 0 dark, row 1 light, alternating (`assets/patterns/titlebar-stripes-*.svg`). Left stripes start 6 pt after the close box and end 6 pt before the title; right stripes start after the title and end before the zoom box. Clip, do not scale.
* **Progress, determinate**: track `progress/track` with Inset bevel and 1 pt black frame drawn on top; fill `progress/fill` with Raised bevel. **Indeterminate**: diagonal stripes (6 pt wide, 12 pt pitch, 12 pt tall, slope 6 over 12), `assets/svg/progress-stripes-indeterminate.svg`, animated by sliding 12 pt per cycle; Reduce Motion freezes it.
* **Hard shadows**: `.shadow(color:radius:0,x:1,y:1)` for windows, 2,2 for menus. For `NSWindow` use `hasShadow = false` and draw the offset rectangle inside the view, because the system shadow is soft.
* **Pixel snapping**: draw on integer points; avoid fractional 0.5 offsets except the documented inside strokes; set `interpolation(.none)` on pixel icons and render them at integer multiples (1x, 2x on Retina handled by the screen).
* **Fonts**: Pixelify Sans (variable, Regular and Bold instances) and VT323. Both are SIL OFL. Bundle as `ATSApplicationFontsPath` resources or register with `CTFontManagerRegisterFontsForURL`. Keep Pixelify at 12/10/9/14 and VT323 at 14/32 so the grid stays crisp; do not use Dynamic Type scaling in this theme.
* **Focus**: keyboard focus draws `Focus/Ring` (2 pt, `focus/ring`) outside the control.

---

## 6. Components: anatomy and states

All coordinates are relative to the component, in points. States are named as in Figma. Fills name the token. Full per-variant data is in `assets/kit-dumps/`.

### 6.1 Push Button (`Push Button`: Type Normal or Default; State Enabled, Pressed, Disabled)

* Normal: 20 pt tall, min width 68, padding 12 horizontal, radius 4, border 1 pt inside. Label `System/Regular` centred.
  * Enabled: fill `control/face`, border `control/border`, bevel Raised, text `text/primary`.
  * Pressed: fill `control/face-pressed`, bevel Pressed, text `text/inverse`.
  * Disabled: fill `control/face-disabled`, border `control/border-disabled`, text `text/disabled`.
* Default: 34 pt tall; outer frame fill `window/bg`, 3 pt inside stroke `control/border` (`control/border-disabled` when disabled), radius 8, padding 4; inner button as above. In a button row, a leading Spacer fills, buttons are 8 to 12 pt apart, the default button is last (rightmost).

### 6.2 Bevel Button (Value Off or On; State)

48 x 47, vertical stack gap 4, padding 8/6, 16 pt icon over an `Application/Regular` label. Enabled uses `Bevel/Raised Deep`. On and Pressed use `control/face-pressed` with `Bevel/Pressed` and `text/inverse`. Disabled fades the icon to 0.4. Not used on any Watt? screen today; kept for completeness.

### 6.3 Checkbox (Value Off, On, Mixed; State Enabled, Pressed, Disabled)

Row: 12 x 12 box then 6 pt gap then label (`System/Regular`). Box fill `field/bg`, 1 pt border `control/border`. Pressed: box fill `control/face-tracking`. Disabled: fill `control/face-disabled`, border `control/border-disabled`, label `text/disabled`, mark 0.4 opacity. On: 10 x 10 checkmark glyph (`assets/svg/glyph-checkmark.svg`, fill `control/mark`). Mixed: 6 x 2 bar glyph.

### 6.4 Radio Button

Same as checkbox but the box is a 12 pt circle (radius 6) with a 6 x 6 `control/mark` dot at (3,3) when On.

### 6.5 Pop-up Menu (State Enabled, Pressed, Disabled)

Optional title ("Show:") then a 140 x 20 menu box: padding-left 8, value text, then an 18 x 18 arrow box separated by a 1 pt left border holding the 7 x 10 up/down arrows glyph. Box fill `control/face`, border `control/border`, radius 4, bevel Raised. Pressed: `control/face-pressed`, bevel Pressed, `text/inverse`. In Settings the popups are 140 pt wide and right-aligned in a 456 pt row.

### 6.6 Edit Text (Enabled, Focused, Disabled)

160 x 22 (width varies), fill `field/bg`, 1 pt `control/border`, padding 4, `Application/Regular` text. Focused adds `Focus/Ring` and a 1 x 12 caret in `control/mark`. Disabled fill `control/face-disabled`.

### 6.7 Scroll Bar (Vertical or Horizontal; Active or Inactive)

16 pt wide, 1 pt black frame. Arrow buttons 16 x 16 (raised, 7 x 4 arrow glyph). Track 14 pt wide, fill `scroll/track`, Inset bevel. Thumb 14 pt wide, fill `scroll/thumb`, 1 pt border, Raised bevel, with a 8 x 7 grip made of four 1 pt rows (shadow, highlight, shadow, shadow). Inactive greys out.

### 6.8 Slider

Track 140 x 5, fill `scroll/track`, 1 pt border, radius 2. Fill portion `progress/fill`, radius 2 on the left. Thumb is a 10 x 15.5 pointer shape (fill `control/face`, 1 pt centred `control/border`, Raised bevel) at the end of the fill. Pressed uses `control/accent-light` and no bevel; Disabled uses `control/face-disabled` and `control/border-disabled`. Not used on current screens.

### 6.9 Progress Bar (Determinate or Indeterminate; Active or Inactive)

160 x 12 (stretch to fit), fill `progress/track`, 1 pt `control/border` frame on top, Inset bevel. Determinate fill `progress/fill` with Raised bevel; Inactive fill `control/border-disabled`. Indeterminate: stripes (see section 5). In the panel the "Battery" row uses a determinate bar 160 pt wide at the right of the label.

### 6.10 Tab and Tab Pane (State Front, Back, Disabled)

Tab: 22 pt tall, padding 12, top corners radius 4. **Front**: fill `window/bg`, border `control/border` on top, left and right only (so it merges into the pane), `System/Emphasized` label, bevel Raised. **Back**: fill `control/face`, full 1 pt border, `System/Regular`, bevel Pressed. Tabs overlap by 1 pt (gap -1) and start 8 pt in from the pane edge. Pane: fill `window/bg`, 1 pt border, bevel Raised, padding 16, content gap 8 (14 in Settings). Settings uses this for its five tabs: Menu Bar, Readings, Helper, Notifications, General.

### 6.11 Group Box (Primary or Secondary)

Primary: 1 pt `bevel/shadow` border with a 1 pt `bevel/highlight` etch just inside; title sits on the top edge on a `window/bg` plate with 4 pt horizontal padding, 8 pt in from the left. Secondary: single `control/border-disabled` line.

### 6.12 Separator

Horizontal: two stacked 1 pt lines, `bevel/shadow` on top and `bevel/highlight` below (2 pt total height). Vertical mirrors this with left and right.

### 6.13 Little Arrows and Disclosure Triangle

Little arrows: 13 x 22 stepper, two stacked raised halves (7 x 9.5 and 7 x 10.5) in a 1 pt frame with radius 3, pressed half uses `control/face-pressed`. Disclosure triangle: 9 x 9 right or down glyph plus 4 pt gap plus label.

### 6.14 List Row, Column Header, List Box

List row: 18 pt tall, padding 6, gap 6, optional 9 pt disclosure glyph, 16 pt icon, name (`Application/Regular`), right-aligned detail in `text/secondary`. Selected row: fill `selection/text-bg`, detail turns `text/primary`. List box: fill `field/bg`, 1 pt border, Inset bevel. Column header is a raised 18 pt strip.

### 6.15 Menu, Menu Item, Menu Separator, Menu Title, Menu Bar

* Menu: fill `menu/bg`, 1 pt `control/border`, 2 pt vertical padding, **Shadow/Menu (2,2)**, no radius.
* Menu Item: 18 pt tall, 16 pt check slot at the left (10 x 10 check), label `System/Regular`, optional shortcut (9 x 9 command glyph plus key), 4 x 7 submenu arrow at the right, right padding 12. States: Normal (`menu/bg`, `text/primary`), Highlighted (`menu/highlight-bg`, `text/inverse`), Disabled (`text/disabled`, glyphs 0.4).
* Menu Separator: 8 pt tall holder, 1 pt line `control/border-disabled`, 1 pt side inset.
* Menu Title and Menu Bar (scenery): title 20 pt tall, padding 8; highlighted title uses `menu/highlight-bg` and `text/inverse`. Menu bar 20 pt, `menu/bg`, 1 pt black bottom rule.

### 6.16 Window Control, Title Bar, Document Window, Utility Window, Grow Box

* Window control (close, zoom, collapse): 11 x 11, fill `control/face`, 1 pt `control/border`, bevel Raised; Pressed uses the pressed fill. Zoom has an inner 6 x 6 square outline. Collapse has a 9 x 2 bar at y 4.
* Title Bar (Document): 22 pt tall, padding 6, gap 6, fill `titlebar/bg`, 1 pt `window/frame` rule at the bottom. Close box at left, stripes left, title (`System/Regular`, `text/primary`, centred), stripes right, zoom, collapse. Inactive: fill `window/bg`, bottom rule and borders `control/border-disabled`, no stripes (the two stripe fields become empty spacers) and the title in `text/disabled`.
* Title Bar (Utility): 13 pt tall, padding 3, gap 3, 9 x 9 close box, stripe fields 7 rows tall (rows at y 0 to 6, dark first), title in `Small/Regular` (9 pt). Same Active and Inactive rules.
* Document Window: fill `window/bg`, 1 pt `window/frame`, **Shadow/Window (1,1)**; inactive frame `window/frame-inactive`. Content area fill `window/content` for document windows; Watt? windows use `window/bg` content with 16 pt padding (setting panes use 16 pt padding inside a bevelled pane).
* Grow box: 16 x 16 raised square with the grow glyph.

### 6.17 Alert and Dialog

* Alert (Stop, Caution, Note): 380 wide, fill `window/bg`, 1 pt `window/frame`, Shadow/Window, padding 20, gap 16. Body: 32 pt icon (`Icon/32/Alert *`) then a text stack (message `System/Emphasized`, detail `Application/Regular`, gap 6). Button row right-aligned, gap 12, default button last. **Modal border**: an extra 2 pt `control/border` inset frame 3 pt inside the edge, drawn above the content.
* Dialog (Modal or Movable): same chrome, heading `System/Emphasized`, form rows, button row. Movable dialogs carry a title bar.

### 6.18 Watt?-specific components (local components in the Watt file, section "Platinum / Watt components", node `86:3240`)

| Component (node) | Anatomy |
|---|---|
| `Watt / Glyph / Bolt` (`86:3105`) 12x12 | Pixel bolt vector, fill follows text colour. SVG: `assets/svg/watt-glyph-bolt.svg` (uses `currentColor`) |
| `Watt / Glyph / Battery` (`86:3109`) 16x12 | Outline battery with a 2 pt nub; interior bar is drawn separately for level. `watt-glyph-battery.svg` |
| `Watt / Glyph / Plug` (`86:3112`) 12x12, `Watt / Glyph / Chip` (`86:3116`) 12x12 | `watt-glyph-plug.svg`, `watt-glyph-chip.svg` |
| `Watt / Status Item` (`86:3117`), State Normal or Highlighted | 68 x 20 (hugs content), padding 6/0, gap 4: 12 x 12 bolt glyph + reading in `Mono/Regular` (VT323 14). Highlighted = fill `menu/highlight-bg`, glyph and text `text/inverse` (used while the panel is open) |
| `Watt / Reading Row` (`86:3126`) 260 x 20 | Label `System/Regular`, flexible spacer, value `Mono/Regular`; padding 2 vertical, gap 8 |
| `Watt / Panel Header` (`86:3130`) 260 x 67 | State row (bolt 12 + state label `System/Emphasized`, gap 6), reading in `Watt Platinum/Reading Large` (VT323 32, line 30), detail `Application/Regular` `text/secondary`; gap 4 |
| `Watt / Section Label` (`86:3137`) | `Application/Emphasized`, `text/secondary` ("Components") |
| `Watt / Setting Label` (`86:3139`) 220 wide | Label `System/Regular`, optional description `Small/Regular` `text/secondary`, gap 2 |
| `Watt / Step Header` (`86:3142`) 340+ wide | 32 pt Watt? pixel icon (`Icon/Watt?` Size 32) + 12 pt gap + text stack (title `Large/Emphasized`, message `System/Regular`, gap 4). Used for every onboarding and update window heading |
| `Watt / Release Note` (`86:3153`) | Title `System/Emphasized`, detail `Application/Regular` `text/secondary`, gap 2 |
| `Watt / Menu Bar` (`86:3194`) | Scenery only (faux Platinum menu bar with a Status Item). Not to be implemented |

Battery-mode glyphs (Battery page `102:1455`, component sets `102:1262` Platinum battery glyph and `102:1430` Status Item / Battery mode): the Platinum battery glyph is a 16 x 12 outline with a 2 pt nub and a solid interior bar whose width tracks the level. Tint follows `MenuBarBatteryTint`: default `text/primary`; **low battery** (unplugged and at or below 20 percent, `lowBatteryThreshold`) draws outline and bar in `alert/stop` (`#DD0000`); **Low Power Mode** draws it in `alert/caution` (`#FFCC00`) and wins over low battery; while **charging** a small bolt sits inside the outline (see the matrix boards `109:3618` and `109:3917`). The bolt-only item (battery icon off) always stays `text/primary`.

---

## 7. Screens: default-theme screen to Platinum board

How to read a row: *Default* is where the current UI lives in code; *Platinum boards* are node ids (L = Light, D = Dark, G = Graphite, GD = Graphite Dark). Every id has a PNG in `assets/boards/` (file name contains the node id with `-` for `:`).

Window sizes in the boards are **design widths**, not the app's current sizes. The app keeps its own window and panel sizes (`WattSpacing`) unless noted. Where a board is narrower than the app (panel 290 vs 320 pt, onboarding 420 vs 480, Settings 520 vs 580), keep the app size and let the content stretch. Fixed widths inside rows (popups 140 pt, buttons) stay as drawn.

### 7.1 Status item and menu bar (`MenuBarStatusLabel`, `MenuBarBatteryDisplay`, `MenuBarStatusWidth`, `WattFallbackStatusItem`)

* Status item content in Platinum is the bolt glyph (or battery glyph in battery mode) plus VT323 14 reading, `text/primary`, on whatever bar macOS draws. The Platinum menu bar in the boards is scenery. The status-item **image or attributed title** is what themes: VT323 is used for the figures, tabular, with the same width-hold slots as today (two-digit signed watt slot, percent slot sized for 100%).
* Boards: Menu Bar States {P('Menu Bar / States')} (all reading modes), Battery matrix `109:3618` (L) and `109:3917` (D) (percent styles, battery glyph, low-battery red, charging), Low Power Mode {P('Menu Bar / Low Power Mode')}, No Battery {P('Menu Bar / No Battery')}.
* Low Power Mode: the battery glyph turns yellow (`alert/caution`) and wins over the low-battery red; the bolt-only item keeps the default text colour (board copy: "The bolt stays the default menu-bar colour. Low Power Mode takes precedence over low battery."). No-battery desktop Macs offer System Draw (or Per Component) and Icon Only, and never show battery glyphs.

### 7.2 Status panel (`StatusPanelView`, `StatusPanelState`, `SetupPromptPresentation`, `HelperOffPresentation`)

Panel chrome = a menu-like box: fill `menu/bg`, 1 pt `window/frame`, hard shadow (2,2), no arrow, no corner radius, padding 14/12 (mock 290 pt wide, app 320). Content from top: Panel Header; separator; Charger input row (+ description line in `Small/Regular`); System draw row; Battery row with determinate bar (160 x 12 at x offset 100); separator; Components section label and rows (CPU, GPU, Display, Other); separator; footer row with `Settings...` at left and `Quit Watt?` at right (both normal push buttons).

Panel states, by `StatusPanelState` and model flags:

| State | Platinum boards (L / D) | Layout note |
|---|---|---|
| standard, charging | {P('Panel / Charging')} | Full height (473 in app). Graphite and Graphite Dark exist only for this board and Settings Menu Bar. Footer: Settings... left, Quit Watt? right |
| standard, on battery | {P('Panel / On Battery')} | State row uses the battery glyph and "On battery"; reading negative; detail "64% · about 4 h 10 min left"; Charger input shows "-" with "Unplugged" |
| `optimisedChargingHold` | {P('Panel / Charging Paused')} | Compact (`chargingHoldPanelHeight` 279). State row "Holding at 80%", reading 0.0 W, two-line explanation ("Because Optimised Battery Charging is on...") |
| `fullOnAdapter` | {P('Panel / Full on Adapter')} | Compact. State row "Full", detail "100% · running straight off the charger" |
| `insufficientCharger` | {P('Panel / Charger Cannot Keep Up')} | Compact. Yellow warning triangle (`alert/caution`) in the state row, "Charger can’t keep up", negative reading, explanation of the deficit |
| `noReading` | {P('Panel / No Reading')} | Compact. State row "No reading", reading "- - W", "Usually right after wake..." and a "Try now" row with a Try Again button. No fabricated zeros |
| desktop Mac | {P('Panel / Desktop Mac')} | `desktopPanelHeight` 335. State row "Drawing", "No battery, so it’s all draw", then the Components section directly (no charger or battery rows) |
| setup incomplete | {P('Panel / Finish Setup')} | `setupPanelHeight` 319. Boxed prompt at the top (1 pt border): "Finish setup", "2 steps left", default button "Continue..." |
| setup save failed | {P('Panel / Finish Setup Save Failed')} | `setupPanelErrorHeight` 347. Adds "Couldn’t save. Try again." inside the prompt box |
| components off | {P('Panel / Components Off')} | `panelComponentsOffHeight` 347. Same as Charging with the Components section removed |
| helper switched off | {P('Panel / Helper Is Off')} | Components section shows a warning triangle, "Helper is off", "Showing Delta until it’s back." and a Fix... button |
| helper not installed | {P('Panel / Install Helper')} | Components section shows "Components", "Helper not installed" and an Install Helper... button |
| estimate (no helper) | {P('Panel / Components Estimate')} | CPU and GPU rows only plus a `Small/Regular` footnote ("Apple’s power estimates. Display, SSD and Other are unavailable.") |

### 7.3 Right-click menu (`StatusItemContextMenu`)

Platinum menu with check slot. Items: reading modes under a "Show in Menu Bar" submenu (check on the active mode, disabled "Per Component" with the explanatory state), Icon Only, Turn On Helper... when needed, Open Watt?, Settings... (shortcut Command-comma), About Watt?, Check for Updates... (disabled when the install location blocks updates), Quit Watt? (Command-Q). Width follows `referenceMenuWidth` 230 / readings submenu 190 / unavailable 250 in the app.

* Standard: {P('Menu Bar / Right-click Menu')}
* Finish Setup item: {P('Menu Bar / Right-click Menu / Finish Setup')}
* Components unavailable: {P('Menu Bar / Right-click Menu / Components Unavailable')}
* Proposed (not on main): Low Power Mode items, section 9.3.

NSMenu note: a themed menu cannot be done with a plain `NSMenu` (the system draws it). Either use `NSMenu` items with custom `NSView`s (`NSMenuItem.view`) for the Platinum look, or host the menu in a borderless `NSPanel`. See 11.5.

### 7.4 Onboarding (`OnboardingFlowView`, window id `onboarding`, hidden title bar today)

All windows: Platinum Document Window with an empty title (the `Watt / Step Header` provides the heading), content padding 16, gap 14, a button row at the bottom (a leading spacer then buttons). Default button = the primary action.

| Step (code) | Platinum boards (L / D) | Notes |
|---|---|---|
| 1 Welcome (`WelcomeView`, MacBook) | {P('First Run / 1 Welcome')} | Step Header + body + Continue (default) |
| 1b Welcome (desktop copy) | {P('First Run / 1b Welcome Desktop')} | Desktop wording |
| 2 Offer components (`OfferComponentReadingsView`) | {P('First Run / 2 Helper Offer')} | Not Now + Turn On... (default) |
| 2b Helper unavailable | {P('First Run / 2b Helper Unavailable')} | Only Continue |
| 2c Install offer (helper not yet installed) | {P('First Run / 2c Helper Install Offer')} | Longer copy, Not Now + Install Helper... |
| 2d Installing | {P('First Run / 2d Helper Installing')} | Indeterminate bar + "Installing the helper..." ; default button disabled |
| 3 Waiting for approval (`WaitingForApprovalView`) | {P('First Run / 3 Allow the Helper')} | Open System Settings (default) |
| 3b with Cancel | {P('First Run / 3b Allow the Helper with Cancel')} | Cancel + Open System Settings |
| 4 Helper is on (`ComponentPreviewView`) | {P('First Run / 4 Helper Is On')} | Live preview rows |
| 5 Pick the number (`ChooseMenuReadingView`) | {P('First Run / 5 Pick the Number')} | Radio group, Back + Continue |
| 5b no battery | {P('First Run / 5b Pick the Number No Battery')} | Battery Delta and Charger Input disabled with reason line |
| 6 That's it (`AllSetView`) | {P('First Run / 6 That’s It')} | "Open at login" checkbox, Done (default) |
| 6b save failed | {P('First Run / 6b That’s It Save Failed')} | Adds "Couldn't save your preferences. Try again." |
| 7 Coach mark (`CoachMarkView`) | {P('First Run / 7 Coach Mark')} | Callout under the status item, 260 x 136 in app |
| 8 Setup can wait (deferred coach mark) | {P('First Run / 8 Setup Can Wait')} | 310 x 122 in app; Not Now + Finish Setup |
| 8b save failed | {P('First Run / 8b Setup Can Wait Save Failed')} | Adds failure line |
| 0 Setup unavailable | {P('First Run / 0 Setup Unavailable')} | Utility-style window, titled "Setup", Close only |

The coach marks are small popover-like callouts (menu chrome plus a pointer-free hard-edged box, aligned under the status item).

### 7.5 Settings (`SettingsRootView`, `SettingsHelperRows`, `Settings` scene)

Window: Platinum Document Window titled "Watt? Settings". Body padding 14/12/14/16. Five tabs along the top (Menu Bar, Readings, Helper, Notifications, General) over one Tab Pane (padding 16, content gap 14). In the app's grouped Form, each `Form` section becomes a block of rows separated by Platinum separators; row = `Watt / Setting Label` at the left and the control right-aligned (popup 140 pt, checkbox, button). Footnotes use `Small/Regular` `text/secondary`.

| Tab and state | Platinum boards (L / D) |
|---|---|
| Menu Bar | {P('Settings / Menu Bar')} (Graphite and Graphite Dark exist) |
| Readings | {P('Settings / Readings')} |
| Helper (on) | {P('Settings / Helper')} |
| Helper: not installed | {P('Settings / Helper Not Installed')} |
| Helper: not finished | {P('Settings / Helper Not Finished')} |
| Helper: switched off | {P('Settings / Helper Off')} |
| Helper: waiting for approval | {P('Settings / Helper Waiting for Approval')} |
| Helper: denied | {P('Settings / Helper Denied')} |
| Helper: on, with diagnostic | {P('Settings / Helper On with Diagnostic')} |
| Helper: removed | {P('Settings / Helper Removed')} |
| Notifications | {P('Settings / Notifications')} |
| Notifications unavailable | {P('Settings / Notifications Unavailable')} |
| General | {P('Settings / General')} |
| General, update unavailable (install location) | {P('Settings / General Update Unavailable')} |
| General, messages (removal, save failure) | {P('Settings / General Messages')} |
| Battery mode: Menu Bar (percent style, icon) | `108:2741` L, `108:2776` D, `108:2811` G, `108:2846` GD, `108:2881` On L, `108:2916` On D |
| Battery mode: no battery | `108:2951` (L) |

Notes: Settings is 580 wide and 680 tall in the app (`settingsWidth`, `settingsContentHeight`) and scrolls when taller; the board is a 520 pt mock. Tab versus scroll: today Settings is one scrolling grouped form with section headers and the boards show **tabs**; see open question 14.5. Settings window uses the `Settings` scene.

### 7.6 Software update windows (`UpdateRootView`, `SoftwareUpdateContent`, `UpdateAvailableContent`, `UpdateDownloadingContent`, `UpdateReadyContent`, `UpdateCheckingContent`, `UpToDatePresentation`, `CouldntCheckPresentation`, `HelperUpdateSceneContent`)

Window titled "Watt? Update" (440 pt mock), Step Header, optional indented body (44 pt left indent to align under the title text), release notes with `Watt / Release Note`, button row.

| State (`UpdateState`) | Platinum boards (L / D) |
|---|---|
| `checking` | {P('Update / 1 Checking')} |
| `available` (with notes) | {P('Update / 2 Available')} |
| available, save failed | {P('Update / 2b Available Save Failed')} |
| available, no notes | {P('Update / 2c Available No Notes')} |
| `downloading` | {P('Update / 3 Downloading')} |
| preparing download | {P('Update / 3b Preparing Download')} |
| download stopped | {P('Update / 3c Download Stopped')} |
| `staged` (ready to install) | {P('Update / 4 Ready to Install')} |
| ready, with progress / countdown | {P('Update / 4b Ready to Install with Progress')} |
| up to date | {P('Update / 5 Up to Date')} |
| couldn't check (`failed`) | {P('Update / 6 Couldn’t Check')} |
| helper changed (after update) | {P('Update / 7 Helper Changed')} |
| admin required | {P('Update / 8 Admin Required')} |
| installing / awaiting relaunch / handoff accepted | {P('Update / 9 Closing')} |
| recovery (protected update to resume) | {P('Update / 10 Recovery')} |
| helper update waiting for approval | {P('Update / 11 Helper Update Waiting')} |
| helper update failed | {P('Update / 12 Helper Update Failed')} |
| helper update verifying | {P('Update / 13 Helper Update Verifying')} |

"Up to date" and "Couldn't check" are native alerts today (`NSAlert` driven by `UpToDatePresentation` and `CouldntCheckPresentation`); in Platinum they become the Platinum alert window (6.17), same copy.

### 7.7 What's New and About

| Screen | Platinum boards (L / D) | Notes |
|---|---|---|
| What's New (`WhatsNewView`, window id `whats-new`) | {P('Whats New')} | 520 pt wide in app; Step Header "What's New in Watt? 1.x", summary "You updated to 1.x", "What changed" label, `Release Note` blocks, Done (default) |
| What's New with heading | {P('Whats New / With Heading')} | Release notes that begin with a heading line |
| Notes unavailable | {P('Whats New / Notes Unavailable')} | "Release notes aren't available for this version." |
| About (`AboutPanel`) | {P('About / About Watt')} | Small document window: icon, "Watt?", version, What's New and Sponsor links (underlined `Application/Regular`) |

Version strings in boards read "1.2.0", "1.1" and "1.2": **placeholders**. Always bind to the real version (app is 1.4.5).

### 7.8 Dialogs and alerts (`AppRouter` alerts, `LeftoverHelperPresentation`, `HelperUpdatePresentation`, `RootSceneView.makeWindow`)

All are Platinum Alerts (6.17): Caution icon 32 pt, message `System/Emphasized`, detail `Application/Regular`, default button last.

| Dialog | Platinum boards (L / D) |
|---|---|
| Remove the helper (confirm) | {P('Dialog / Remove the Helper')} |
| Uninstall Watt? (confirm) | {P('Dialog / Uninstall')} |
| Helper from last install (leftover) | {P('Dialog / Helper From Last Install')} |
| Helper setup failed | {P('Dialog / Helper Setup Failed')} |
| Helper not approved | {P('Dialog / Helper Not Approved')} |
| Helper diagnostic could not be saved | {P('Dialog / Helper Diagnostic Not Saved')} |

### 7.9 Finish Setup lightning (`FinishSetupStrike*`)

Not a themed surface (a click-through full-screen overlay). It stays as is in both themes; see section 12 for the new trigger.

---

## 8. Parity table

Legend: **Done** = Platinum board existed before this pass. **Added** = created in this pass. **Proposed** = feature exists only as a review proposal (not on main); board labelled "Proposed". **n/a** = not a themed surface.

Default board node ids are from the Watt file: Core Screens (`21:927`), Journeys J1 to J12 (`27:985`), Battery mode (`102:1455`), Review (`123:1479`), Finish Setup lightning (`83:5122`).
''')

rows=[]
def R(area,item,code,default,plat,status):
    rows.append(f'| {area} | {item} | `{code}` | {default} | {plat} | {status} |')
HD='| Area | Screen, state or feature | Code | Default board | Platinum boards | Status |\n|---|---|---|---|---|---|\n'
# Status item
R('Menu bar','Status item reading modes (Delta charging, on battery, charged on adapter, Charger Input, Charger Input unplugged, System Draw, Per Component, Icon Only, no reading, panel open)','MenuBarStatusLabel','`24:389` (12 boards)',P('Menu Bar / States'),'Done')
R('Menu bar','Light menu bar variants','MenuBarStatusLabel','`24:1711`, `24:1960`',P('Menu Bar / States'),'Done (Platinum bar is always light or dark by mode)')
R('Menu bar','Battery glyph, percent style (off, watts + percent, percent only), low and charging','MenuBarBatteryDisplay','`104:1065`, `104:1389`','`109:3618` L, `109:3917` D','Done')
R('Menu bar','Stable width (width hold, 100 percent slot)','MenuBarStatusWidth','`104:2055`','`109:3618`, `109:3917` (same matrix, slot sized for 100%)','Done')
R('Menu bar','Low Power Mode glyph (yellow battery)','MenuBarBatteryDisplay','`104:1713`',P('Menu Bar / Low Power Mode'),'Added')
R('Menu bar','No battery (desktop Mac): Draw and Icon Only only','MenuBarStatusLabel','`108:3131`',P('Menu Bar / No Battery'),'Added')
R('Menu bar','After Quit: status item gone; relaunch from Applications','WattApp','`32:6494`, `35:5599`','n/a (no UI)','n/a')
# panel
R('Panel','Charging (full)','StatusPanelView .standard','`21:928`, `31:2745`',P('Panel / Charging'),'Done')
R('Panel','On battery','StatusPanelView .standard','`22:130`, `31:5571`',P('Panel / On Battery'),'Done')
R('Panel','Charging on hold (Optimised Battery Charging)','.optimisedChargingHold','`31:3754`',P('Panel / Charging Paused'),'Added')
R('Panel','Fully charged on adapter','.fullOnAdapter','`31:4355`',P('Panel / Full on Adapter'),'Added')
R('Panel','Charger can\u2019t keep up','.insufficientCharger','`31:4956`',P('Panel / Charger Cannot Keep Up'),'Added')
R('Panel','No reading (e.g. just after wake)','.noReading','`32:3451`',P('Panel / No Reading'),'Added')
R('Panel','Desktop Mac, system draw only','StatusPanelModel isDesktop','`30:2786`',P('Panel / Desktop Mac'),'Added')
R('Panel','Finish Setup prompt','SetupPromptPresentation','`30:4028`',P('Panel / Finish Setup'),'Added')
R('Panel','Finish Setup, save failed','setupSaveFailed','(code state)',P('Panel / Finish Setup Save Failed'),'Added')
R('Panel','Component readings off','componentReadingsEnabled false','`29:2456`',P('Panel / Components Off'),'Added')
R('Panel','Helper switched off','HelperOffPresentation','`29:5439`',P('Panel / Helper Is Off'),'Added')
R('Panel','Install helper row','helper not installed','`29:3270`',P('Panel / Install Helper'),'Added')
R('Panel','Components estimate (no helper)','includesComponents','(code state)',P('Panel / Components Estimate'),'Added')
R('Panel','Live panel after first run','ComponentPreviewView','`28:2802`',P('Panel / Charging'),'Done')
R('Panel','Graphite accent for the panel','n/a','n/a',P('Panel / Charging'),'Done (G, GD)')
# menu
R('Right-click menu','Standard menu with Show in Menu Bar','StatusItemContextMenu','`22:1095`, `31:6173`',P('Menu Bar / Right-click Menu'),'Done')
R('Right-click menu','Per Component unavailable (components unavailable)','StatusItemContextMenu','`29:1549`',P('Menu Bar / Right-click Menu / Components Unavailable'),'Added')
R('Right-click menu','Finish Setup... item','StatusItemContextMenu','`30:4788`',P('Menu Bar / Right-click Menu / Finish Setup'),'Added')
R('Right-click menu','Check for Updates... (also disabled when install location blocks updates)','router.canCheckForUpdates','`34:3836`',P('Menu Bar / Right-click Menu'),'Done (disabled style is `text/disabled`)')
R('Right-click menu','Low Power Mode items (On, helper required, applying)','review #68','`126:2254`','`144:19342`, `144:19614`, `144:19921` (L)','Proposed')
# first run
R('First run','Welcome (MacBook)','WelcomeView','`27:987`',P('First Run / 1 Welcome'),'Done')
R('First run','Welcome (desktop copy)','WelcomeView.Variant','`30:2275`',P('First Run / 1b Welcome Desktop'),'Added')
R('First run','Choose a menu bar reading','ChooseMenuReadingView','`27:1354`',P('First Run / 5 Pick the Number'),'Done')
R('First run','Choose reading, battery options unavailable','ChooseMenuReadingView.Variant','`30:2576`',P('First Run / 5b Pick the Number No Battery'),'Added')
R('First run','Offer component readings','OfferComponentReadingsView','`27:1584`',P('First Run / 2 Helper Offer'),'Done')
R('First run','Helper unavailable in this build','OfferComponentReadingsView','(code state)',P('First Run / 2b Helper Unavailable'),'Done')
R('First run','Install offer (not yet installed) and installing progress','OfferComponentReadingsView','`28:1206`',P('First Run / 2c Helper Install Offer')+' ; '+P('First Run / 2d Helper Installing'),'Added')
R('First run','Waiting for approval (system notification)','WaitingForApprovalView','`28:1206`',P('First Run / 3 Allow the Helper'),'Done')
R('First run','Waiting for approval with Cancel','WaitingForApprovalView','`29:3926`',P('First Run / 3b Allow the Helper with Cancel'),'Added')
R('First run','Component readings on (preview)','ComponentPreviewView','`28:1598`',P('First Run / 4 Helper Is On'),'Done')
R('First run','All set','AllSetView','`28:2199`',P('First Run / 6 That’s It'),'Done')
R('First run','All set, save failed','AllSetView persistenceFailure','(code state)',P('First Run / 6b That’s It Save Failed'),'Added')
R('First run','Coach mark: where Watt? lives','CoachMarkView','`28:2621`',P('First Run / 7 Coach Mark'),'Done')
R('First run','Setup can wait (closed early, deferred coach mark)','CoachMarkView.Variant','`30:3675`',P('First Run / 8 Setup Can Wait'),'Done')
R('First run','Setup can wait, save failed','CoachMarkView','(code state)',P('First Run / 8b Setup Can Wait Save Failed'),'Added')
R('First run','This step isn\u2019t available','OnboardingFlowView','(code state)',P('First Run / 0 Setup Unavailable'),'Added')
R('First run','Approval not given (timed out or cancelled)','WaitingForApprovalView','`29:5253`',P('Settings / Helper Denied')+' ; '+P('Dialog / Helper Not Approved'),'Added')
R('First run','Finish Setup lightning strike on Done','FinishSetupStrikeController','`83:5122` (L1 to L6)','n/a (overlay)','n/a (see section 12)')
# settings
R('Settings','Menu Bar tab','SettingsRootView','`25:787`, `31:7102`',P('Settings / Menu Bar'),'Done')
R('Settings','Readings tab','SettingsRootView','`31:7102`',P('Settings / Readings'),'Done')
R('Settings','Helper tab, on','SettingsHelperRows','`29:4590`',P('Settings / Helper'),'Done')
for nm,d in (('Not Installed','`29:3270`'),('Not Finished','(code state)'),('Off','`29:5439`'),('Waiting for Approval','`29:3926`'),('Denied','`29:5253`'),('On with Diagnostic','(code state)'),('Removed','`32:5844`')):
    R('Settings',f'Helper tab, {nm.lower()}','SettingsHelperRows',d,P('Settings / Helper '+nm),'Added')
R('Settings','Notifications tab (charger, fully charged, low battery with thresholds)','SettingsRootView','`25:787`',P('Settings / Notifications'),'Done')
R('Settings','Notifications unavailable (permission off)','SettingsRootView','(code state)',P('Settings / Notifications Unavailable'),'Added')
R('Settings','General tab (open at login, updates, uninstall, version)','SettingsRootView','`25:787`',P('Settings / General'),'Done')
R('Settings','General: update unavailable from this folder (#108)','UpdateConfiguration .unsupportedLocation','(code state, main)',P('Settings / General Update Unavailable'),'Added')
R('Settings','General: removal, admin required and save-failure messages','removalMessage','`32:5397`',P('Settings / General Messages'),'Added')
R('Settings','Battery mode menu-bar options (percent style, icon)','SettingsRootView','`102:1455` page','`108:2741` to `108:2916`','Done')
R('Settings','No battery Settings','SettingsRootView','`108:3131`','`108:2951`','Done')
R('Settings','Opening Watt? again shows Settings','AppRouter','`32:4575`',P('Settings / Menu Bar'),'Done')
# updates
for nm,code,d,st in (('1 Checking','UpdateCheckingContent','`34:4482`','Done'),('2 Available','UpdateAvailableContent','`34:4695`','Done'),('2b Available Save Failed','UpdateAvailableContent','(code state)','Added'),('2c Available No Notes','ReleaseNotesBlock','(code state)','Added'),('3 Downloading','UpdateDownloadingContent','`34:5339`','Done'),('3b Preparing Download','UpdateDownloadingContent','(code state)','Added'),('3c Download Stopped','UpdateDownloadingContent','(code state)','Added'),('4 Ready to Install','UpdateReadyContent','`34:5608`','Done'),('4b Ready to Install with Progress','UpdateReadyContent','(code state)','Added'),('5 Up to Date','UpToDatePresentation','`34:5822`','Done'),('6 Couldn’t Check','CouldntCheckPresentation','`34:6003`','Done'),('7 Helper Changed','HelperUpdateSceneContent','`29:6181`, `34:6183`','Done'),('8 Admin Required','SoftwareUpdateContent .adminRequired','(code state)','Added'),('9 Closing','.handoffAccepted / awaitingRelaunch','(code state)','Added'),('10 Recovery','resumeProtectedUpdate','(code state)','Added'),('11 Helper Update Waiting','HelperUpdatePresentation','(code state)','Added'),('12 Helper Update Failed','HelperUpdatePresentation','(code state)','Added'),('13 Helper Update Verifying','HelperUpdatePresentation busy','(code state)','Added')):
    R('Updates',nm.replace('’','\u2019'),code,d,P('Update / '+nm),st)
R('Updates','Check for Updates from right-click','AppRouter.checkForUpdatesFromMenu','`34:3836`',P('Menu Bar / Right-click Menu'),'Done')
# whats new
R('What\u2019s New','What\u2019s New window (first launch after update)','WhatsNewView','(code state)',P('Whats New'),'Done')
R('What\u2019s New','With heading in notes','ReleaseNotesBlock','(code state)',P('Whats New / With Heading'),'Added')
R('What\u2019s New','Notes unavailable','UpdateReleaseNotes.promptText nil','(code state)',P('Whats New / Notes Unavailable'),'Added')
R('About','About Watt? panel (version, What\u2019s New, Sponsor)','AboutPanel','(native panel)',P('About / About Watt'),'Added')
# dialogs
R('Dialogs','Remove the helper confirm','AppRouter alert','`32:5397`, `35:5144`',P('Dialog / Remove the Helper'),'Done')
R('Dialogs','Uninstall confirm','AppRouter alert','`35:4360`, `35:5144`',P('Dialog / Uninstall'),'Done')
R('Dialogs','Helper from last install (leftover)','LeftoverHelperPresentation','`35:5746`, `35:5926`',P('Dialog / Helper From Last Install'),'Done')
R('Dialogs','Helper setup failed','LeftoverHelperPresentation','(code state)',P('Dialog / Helper Setup Failed'),'Done')
R('Dialogs','Helper not approved','AppRouter line 1112','`29:5253`',P('Dialog / Helper Not Approved'),'Added')
R('Dialogs','Helper diagnostic could not be saved','HelperUpdatePresentation','(code state)',P('Dialog / Helper Diagnostic Not Saved'),'Added')
R('Dialogs','Uninstalled: nothing left behind (no UI)','n/a','`35:5599`','n/a','n/a')
# proposed
R('Proposed','Charger identity row, USB-C and MagSafe (#127)','review only','`123:1899`','`144:18356`, `144:18550` (L)','Proposed')
R('Proposed','Low Power Mode in panel: confirmed, helper setup, change failed (#68)','review only','`126:2254`','`144:18744`, `144:18938`, `144:19140` (L)','Proposed')
R('Accessibility','VoiceOver and keyboard walkthrough annotations','accessibilityLabel and identifiers','`36:5056`, `36:5186`, `36:5428`','n/a (annotations, no visual change)','n/a (labels and identifiers must not change)')
w(HD+'\n'.join(rows)+'\n')
w('''
Totals: every default-theme screen and state found on main has a Platinum board except the Finish Setup lightning overlay (not a themed surface) and the annotation-only VoiceOver boards. Two proposal-only features have Proposed boards.
''')
open(W+'work/gen/part1.md','w').write('\n'.join(out))
print(len(rows))
