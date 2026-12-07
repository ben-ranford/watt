# Watt? Platinum theme: implementation spec

Status: approved prototype, ready to build. Repo: `ben-ranford/watt` (main at `0f048d9`, v1.4.5, SwiftUI plus AppKit, macOS menu-bar app).
Source of truth: Figma file `9DKDgUfEqidZdZQEVlQgLS` (the "Watt" file), page **Platinum theme** (node `85:3146`), plus the **Platinum kit** file `qeRURtj9YC4nhw3wIZ1XyH` (variables, components, pixel icon).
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

| Primitive | Hex |
|---|---|
| `white` | `#FFFFFF` |
| `gray/50` | `#EEEEEE` |
| `gray/100` | `#DDDDDD` |
| `gray/200` | `#CCCCCC` |
| `gray/300` | `#BBBBBB` |
| `gray/400` | `#AAAAAA` |
| `gray/500` | `#999999` |
| `gray/600` | `#888888` |
| `gray/700` | `#777777` |
| `gray/800` | `#666666` |
| `gray/850` | `#555555` |
| `gray/900` | `#444444` |
| `gray/950` | `#222222` |
| `black` | `#000000` |
| `lavender/100` | `#CCCCFF` |
| `lavender/200` | `#9999FF` |
| `lavender/300` | `#6666CC` |
| `lavender/400` | `#333399` |
| `lavender/500` | `#000066` |
| `red/500` | `#DD0000` |
| `yellow/300` | `#FFFF99` |
| `yellow/500` | `#FFCC00` |
| `green/500` | `#00BB00` |
| `orange/500` | `#FF6600` |
| `teal/500` | `#009999` |
| `desktop/blue` | `#5B5BA8` |
| `desktop/teal` | `#397A87` |
| `gray/925` | `#333333` |
| `gray/975` | `#1A1A1A` |
| `gray/990` | `#111111` |
| `desktop/night` | `#26264D` |

Alpha: every colour in the system is fully opaque. There are no alpha tokens. The only translucency is disabled glyph and icon opacity (**0.4**) in the kit.

### 4.2 Colour tokens by mode

Light alias is the primitive the Blue token is bound to. Graphite differs from Blue only in the accent tokens (`control/accent*`, `focus/ring`, `selection/text-bg`, `menu/highlight-bg`, `scroll/thumb`, `progress/fill`, `desktop/bg`).

| Token | Blue (light) | Graphite (light) | Blue Dark | Graphite Dark | Light alias |
|---|---|---|---|---|---|
| `window/bg` | `#DDDDDD` | `#DDDDDD` | `#333333` | `#333333` | `gray/100` |
| `window/content` | `#FFFFFF` | `#FFFFFF` | `#1A1A1A` | `#1A1A1A` | `white` |
| `window/frame` | `#000000` | `#000000` | `#000000` | `#000000` | `black` |
| `window/frame-inactive` | `#888888` | `#888888` | `#555555` | `#555555` | `gray/600` |
| `titlebar/bg` | `#DDDDDD` | `#DDDDDD` | `#333333` | `#333333` | `gray/100` |
| `titlebar/stripe-light` | `#FFFFFF` | `#FFFFFF` | `#555555` | `#555555` | `white` |
| `titlebar/stripe-dark` | `#AAAAAA` | `#AAAAAA` | `#111111` | `#111111` | `gray/400` |
| `bevel/highlight` | `#FFFFFF` | `#FFFFFF` | `#666666` | `#666666` | `white` |
| `bevel/shadow` | `#888888` | `#888888` | `#222222` | `#222222` | `gray/600` |
| `bevel/dark-shadow` | `#555555` | `#555555` | `#000000` | `#000000` | `gray/850` |
| `control/face` | `#DDDDDD` | `#DDDDDD` | `#444444` | `#444444` | `gray/100` |
| `control/face-pressed` | `#666666` | `#666666` | `#888888` | `#888888` | `gray/800` |
| `control/face-disabled` | `#DDDDDD` | `#DDDDDD` | `#333333` | `#333333` | `gray/100` |
| `control/border` | `#000000` | `#000000` | `#000000` | `#000000` | `black` |
| `control/border-disabled` | `#999999` | `#999999` | `#555555` | `#555555` | `gray/500` |
| `control/mark` | `#000000` | `#000000` | `#EEEEEE` | `#EEEEEE` | `black` |
| `control/accent` | `#6666CC` | `#666666` | `#9999FF` | `#999999` | `lavender/300` |
| `control/accent-light` | `#CCCCFF` | `#BBBBBB` | `#6666CC` | `#777777` | `lavender/100` |
| `control/accent-dark` | `#333399` | `#444444` | `#CCCCFF` | `#BBBBBB` | `lavender/400` |
| `field/bg` | `#FFFFFF` | `#FFFFFF` | `#1A1A1A` | `#1A1A1A` | `white` |
| `focus/ring` | `#9999FF` | `#999999` | `#9999FF` | `#888888` | `lavender/200` |
| `text/primary` | `#000000` | `#000000` | `#EEEEEE` | `#EEEEEE` | `black` |
| `text/secondary` | `#555555` | `#555555` | `#BBBBBB` | `#BBBBBB` | `gray/850` |
| `text/disabled` | `#999999` | `#999999` | `#777777` | `#777777` | `gray/500` |
| `text/inverse` | `#FFFFFF` | `#FFFFFF` | `#000000` | `#000000` | `white` |
| `selection/text-bg` | `#CCCCFF` | `#BBBBBB` | `#333399` | `#555555` | `lavender/100` |
| `selection/item-bg` | `#000000` | `#000000` | `#EEEEEE` | `#EEEEEE` | `black` |
| `menu/bg` | `#DDDDDD` | `#DDDDDD` | `#333333` | `#333333` | `gray/100` |
| `menu/highlight-bg` | `#333399` | `#555555` | `#9999FF` | `#BBBBBB` | `lavender/400` |
| `scroll/track` | `#AAAAAA` | `#AAAAAA` | `#222222` | `#222222` | `gray/400` |
| `scroll/thumb` | `#CCCCFF` | `#CCCCCC` | `#6666CC` | `#777777` | `lavender/100` |
| `progress/track` | `#CCCCCC` | `#CCCCCC` | `#222222` | `#222222` | `gray/200` |
| `progress/fill` | `#6666CC` | `#777777` | `#9999FF` | `#999999` | `lavender/300` |
| `desktop/bg` | `#5B5BA8` | `#777777` | `#26264D` | `#222222` | `desktop/blue` |
| `alert/stop` | `#DD0000` | `#DD0000` | `#DD0000` | `#DD0000` | `red/500` |
| `alert/caution` | `#FFCC00` | `#FFCC00` | `#FFCC00` | `#FFCC00` | `yellow/500` |
| `control/face-tracking` | `#999999` | `#999999` | `#222222` | `#222222` | `gray/500` |

Reading the table: `bevel/highlight`, `bevel/shadow` and `bevel/dark-shadow` are the three bevel colours. The kit's effect styles (4.5) hard-code the light-mode greys, so dark boards (which reuse those styles) show light bevels on dark chrome. **Recommended for the app: derive bevels from these three tokens**, which gives subtle dark bevels (#666666 highlight, #222222 shadow, #000000 dark shadow in Dark). See open question 14.4.

### 4.3 Metrics

| Token | Value (pt) |
|---|---|
| `space/xxs` | 2 |
| `space/xs` | 4 |
| `space/sm` | 6 |
| `space/md` | 8 |
| `space/lg` | 12 |
| `space/xl` | 16 |
| `space/2xl` | 20 |
| `radius/none` | 0 |
| `radius/button` | 4 |
| `radius/field` | 0 |
| `size/menu-bar` | 20 |
| `size/menu-item` | 18 |
| `size/title-bar` | 22 |
| `size/utility-title-bar` | 13 |
| `size/scroll-bar` | 16 |
| `size/push-button` | 20 |
| `size/push-button-min-width` | 68 |
| `size/pop-up` | 20 |
| `size/edit-text` | 22 |
| `size/checkbox` | 12 |
| `size/radio` | 12 |
| `size/icon-large` | 32 |
| `size/icon-small` | 16 |
| `size/tab` | 22 |
| `stroke/frame` | 1 |
| `stroke/default-ring` | 3 |
| `stroke/focus` | 2 |

Sizes in use across boards: push button 20 pt tall and at least 68 pt wide; default button 34 pt tall (20 pt button, inset 7 pt on every side: 3 pt ring stroke plus 4 pt padding); checkbox and radio 12 x 12 with 6 pt gap to label; pop-up 20 pt tall, 140 pt wide in Settings; edit text 22 pt; tab 22 pt; scroll bar 16 pt; menu item 18 pt; menu bar 20 pt; title bar 22 pt; list row 18 pt.

### 4.4 Type

| Token | Value |
|---|---|
| `font/system` | Pixelify Sans |
| `font/application` | Pixelify Sans |
| `font/mono` | VT323 |
| `size/system` | 12 |
| `size/application` | 10 |
| `size/small` | 9 |
| `size/large` | 14 |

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
struct PlatinumBevel: ViewModifier {
    var highlight: Color, shadow: Color, deep: Color? = nil   // from bevel/* tokens
    func body(content: Content) -> some View {
        content.overlay(alignment: .topLeading)    { EdgePair(highlight, .topLeft) }
               .overlay(alignment: .bottomTrailing) { EdgePair(shadow, .bottomRight) }
    }
}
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
* Boards: Menu Bar States L `87:1215` / D `87:1925` (all reading modes), Battery matrix `109:3618` (L) and `109:3917` (D) (percent styles, battery glyph, low-battery red, charging), Low Power Mode L `139:7813` / D `139:8164`, No Battery L `139:8518` / D `139:8837`.
* Low Power Mode: the battery glyph turns yellow (`alert/caution`) and wins over the low-battery red; the bolt-only item keeps the default text colour (board copy: "The bolt stays the default menu-bar colour. Low Power Mode takes precedence over low battery."). No-battery desktop Macs offer System Draw (or Per Component) and Icon Only, and never show battery glyphs.

### 7.2 Status panel (`StatusPanelView`, `StatusPanelState`, `SetupPromptPresentation`, `HelperOffPresentation`)

Panel chrome = a menu-like box: fill `menu/bg`, 1 pt `window/frame`, hard shadow (2,2), no arrow, no corner radius, padding 14/12 (mock 290 pt wide, app 320). Content from top: Panel Header; separator; Charger input row (+ description line in `Small/Regular`); System draw row; Battery row with determinate bar (160 x 12 at x offset 100); separator; Components section label and rows (CPU, GPU, Display, Other); separator; footer row with `Settings...` at left and `Quit Watt?` at right (both normal push buttons).

Panel states, by `StatusPanelState` and model flags:

| State | Platinum boards (L / D) | Layout note |
|---|---|---|
| standard, charging | L `87:1675` / D `87:1973` / G `87:2023` / GD `87:2048` | Full height (473 in app). Graphite and Graphite Dark exist only for this board and Settings Menu Bar. Footer: Settings... left, Quit Watt? right |
| standard, on battery | L `87:1767` / D `87:1998` | State row uses the battery glyph and "On battery"; reading negative; detail "64% · about 4 h 10 min left"; Charger input shows "-" with "Unplugged" |
| `optimisedChargingHold` | L `137:6799` / D `137:6898` | Compact (`chargingHoldPanelHeight` 279). State row "Holding at 80%", reading 0.0 W, two-line explanation ("Because Optimised Battery Charging is on...") |
| `fullOnAdapter` | L `137:6601` / D `137:6700` | Compact. State row "Full", detail "100% · running straight off the charger" |
| `insufficientCharger` | L `137:6997` / D `137:7099` | Compact. Yellow warning triangle (`alert/caution`) in the state row, "Charger can’t keep up", negative reading, explanation of the deficit |
| `noReading` | L `137:7201` / D `137:7312` | Compact. State row "No reading", reading "- - W", "Usually right after wake..." and a "Try now" row with a Try Again button. No fabricated zeros |
| desktop Mac | L `137:7423` / D `137:7522` | `desktopPanelHeight` 335. State row "Drawing", "No battery, so it’s all draw", then the Components section directly (no charger or battery rows) |
| setup incomplete | L `138:6679` / D `138:6784` | `setupPanelHeight` 319. Boxed prompt at the top (1 pt border): "Finish setup", "2 steps left", default button "Continue..." |
| setup save failed | L `138:6889` / D `138:6995` | `setupPanelErrorHeight` 347. Adds "Couldn’t save. Try again." inside the prompt box |
| components off | L `138:7101` / D `138:7193` | `panelComponentsOffHeight` 347. Same as Charging with the Components section removed |
| helper switched off | L `138:7285` / D `138:7392` | Components section shows a warning triangle, "Helper is off", "Showing Delta until it’s back." and a Fix... button |
| helper not installed | L `138:7499` / D `138:7601` | Components section shows "Components", "Helper not installed" and an Install Helper... button |
| estimate (no helper) | L `138:7703` / D `138:7800` | CPU and GPU rows only plus a `Small/Regular` footnote ("Apple’s power estimates. Display, SSD and Other are unavailable.") |

### 7.3 Right-click menu (`StatusItemContextMenu`)

Platinum menu with check slot. Items: reading modes under a "Show in Menu Bar" submenu (check on the active mode, disabled "Per Component" with the explanatory state), Icon Only, Turn On Helper... when needed, Open Watt?, Settings... (shortcut Command-comma), About Watt?, Check for Updates... (disabled when the install location blocks updates), Quit Watt? (Command-Q). Width follows `referenceMenuWidth` 230 / readings submenu 190 / unavailable 250 in the app.

* Standard: L `87:1531` / D `87:1953`
* Finish Setup item: L `138:7897` / D `138:8037`
* Components unavailable: L `138:8174` / D `138:8339`
* Proposed (not on main): Low Power Mode items, section 9.3.

NSMenu note: a themed menu cannot be done with a plain `NSMenu` (the system draws it). Either use `NSMenu` items with custom `NSView`s (`NSMenuItem.view`) for the Platinum look, or host the menu in a borderless `NSPanel`. See 11.5.

### 7.4 Onboarding (`OnboardingFlowView`, window id `onboarding`, hidden title bar today)

All windows: Platinum Document Window with an empty title (the `Watt / Step Header` provides the heading), content padding 16, gap 14, a button row at the bottom (a leading spacer then buttons). Default button = the primary action.

| Step (code) | Platinum boards (L / D) | Notes |
|---|---|---|
| 1 Welcome (`WelcomeView`, MacBook) | L `89:2441` / D `89:3194` | Step Header + body + Continue (default) |
| 1b Welcome (desktop copy) | L `140:9563` / D `140:9647` | Desktop wording |
| 2 Offer components (`OfferComponentReadingsView`) | L `89:2526` / D `89:3204` | Not Now + Turn On... (default) |
| 2b Helper unavailable | L `89:2611` / D `89:3215` | Only Continue |
| 2c Install offer (helper not yet installed) | L `140:9731` / D `140:9817` | Longer copy, Not Now + Install Helper... |
| 2d Installing | L `140:9903` / D `140:9991` | Indeterminate bar + "Installing the helper..." ; default button disabled |
| 3 Waiting for approval (`WaitingForApprovalView`) | L `89:2694` / D `89:3225` | Open System Settings (default) |
| 3b with Cancel | L `140:10079` / D `140:10167` | Cancel + Open System Settings |
| 4 Helper is on (`ComponentPreviewView`) | L `89:2777` / D `89:3235` | Live preview rows |
| 5 Pick the number (`ChooseMenuReadingView`) | L `89:2873` / D `89:3249` | Radio group, Back + Continue |
| 5b no battery | L `140:10255` / D `140:10377` | Battery Delta and Charger Input disabled with reason line |
| 6 That's it (`AllSetView`) | L `89:2982` / D `89:3276` | "Open at login" checkbox, Done (default) |
| 6b save failed | L `140:10499` / D `140:10591` | Adds "Couldn't save your preferences. Try again." |
| 7 Coach mark (`CoachMarkView`) | L `89:3069` / D `89:3288` | Callout under the status item, 260 x 136 in app |
| 8 Setup can wait (deferred coach mark) | L `89:3112` / D `89:3298` | 310 x 122 in app; Not Now + Finish Setup |
| 8b save failed | L `140:10863` / D `140:10911` | Adds failure line |
| 0 Setup unavailable | L `140:10683` / D `140:10773` | Utility-style window, titled "Setup", Close only |

The coach marks are small popover-like callouts (menu chrome plus a pointer-free hard-edged box, aligned under the status item).

### 7.5 Settings (`SettingsRootView`, `SettingsHelperRows`, `Settings` scene)

Window: Platinum Document Window titled "Watt? Settings". Body padding 14/12/14/16. Five tabs along the top (Menu Bar, Readings, Helper, Notifications, General) over one Tab Pane (padding 16, content gap 14). In the app's grouped Form, each `Form` section becomes a block of rows separated by Platinum separators; row = `Watt / Setting Label` at the left and the control right-aligned (popup 140 pt, checkbox, button). Footnotes use `Small/Regular` `text/secondary`.

| Tab and state | Platinum boards (L / D) |
|---|---|
| Menu Bar | L `90:3562` / D `90:4180` / G `90:4328` / GD `90:4365` (Graphite and Graphite Dark exist) |
| Readings | L `90:3697` / D `90:4217` |
| Helper (on) | L `90:3797` / D `90:4240` |
| Helper: not installed | L `142:9081` / D `142:9189` |
| Helper: not finished | L `142:9297` / D `142:9405` |
| Helper: switched off | L `142:9513` / D `142:9621` |
| Helper: waiting for approval | L `142:9729` / D `142:9836` |
| Helper: denied | L `142:9943` / D `142:10060` |
| Helper: on, with diagnostic | L `142:10177` / D `142:10291` |
| Helper: removed | L `142:10405` / D `142:10511` |
| Notifications | L `90:3886` / D `90:4259` |
| Notifications unavailable | L `143:10594` / D `143:10726` |
| General | L `90:4011` / D `90:4293` |
| General, update unavailable (install location) | L `143:10110` / D `143:10230` |
| General, messages (removal, save failure) | L `143:10350` / D `143:10472` |
| Battery mode: Menu Bar (percent style, icon) | `108:2741` L, `108:2776` D, `108:2811` G, `108:2846` GD, `108:2881` On L, `108:2916` On D |
| Battery mode: no battery | `108:2951` (L) |

Notes: Settings is 580 wide and 680 tall in the app (`settingsWidth`, `settingsContentHeight`) and scrolls when taller; the board is a 520 pt mock. Tab versus scroll: today Settings is one scrolling grouped form with section headers and the boards show **tabs**; see open question 14.5. Settings window uses the `Settings` scene.

### 7.6 Software update windows (`UpdateRootView`, `SoftwareUpdateContent`, `UpdateAvailableContent`, `UpdateDownloadingContent`, `UpdateReadyContent`, `UpdateCheckingContent`, `UpToDatePresentation`, `CouldntCheckPresentation`, `HelperUpdateSceneContent`)

Window titled "Watt? Update" (440 pt mock), Step Header, optional indented body (44 pt left indent to align under the title text), release notes with `Watt / Release Note`, button row.

| State (`UpdateState`) | Platinum boards (L / D) |
|---|---|
| `checking` | L `92:4735` / D `92:5632` |
| `available` (with notes) | L `92:4822` / D `92:5644` |
| available, save failed | L `144:15625` / D `144:15727` |
| available, no notes | L `144:15829` / D `144:15931` |
| `downloading` | L `92:4921` / D `92:5661` |
| preparing download | L `144:16033` / D `144:16121` |
| download stopped | L `144:16209` / D `144:16297` |
| `staged` (ready to install) | L `92:5009` / D `92:5674` |
| ready, with progress / countdown | L `144:16385` / D `144:16476` |
| up to date | L `92:5094` / D `92:5685` |
| couldn't check (`failed`) | L `92:5177` / D `92:5695` |
| helper changed (after update) | L `92:5262` / D `92:5706` |
| admin required | L `144:16567` / D `144:16652` |
| installing / awaiting relaunch / handoff accepted | L `144:16737` / D `144:16821` |
| recovery (protected update to resume) | L `144:16905` / D `144:16989` |
| helper update waiting for approval | L `144:17073` / D `144:17159` |
| helper update failed | L `144:17245` / D `144:17331` |
| helper update verifying | L `144:17417` / D `144:17503` |

"Up to date" and "Couldn't check" are native alerts today (`NSAlert` driven by `UpToDatePresentation` and `CouldntCheckPresentation`); in Platinum they become the Platinum alert window (6.17), same copy.

### 7.7 What's New and About

| Screen | Platinum boards (L / D) | Notes |
|---|---|---|
| What's New (`WhatsNewView`, window id `whats-new`) | L `92:4645` / D `92:5619` | 520 pt wide in app; Step Header "What's New in Watt? 1.x", summary "You updated to 1.x", "What changed" label, `Release Note` blocks, Done (default) |
| What's New with heading | L `144:17589` / D `144:17682` | Release notes that begin with a heading line |
| Notes unavailable | L `144:17775` / D `144:17870` | "Release notes aren't available for this version." |
| About (`AboutPanel`) | L `144:18169` / D `144:18256` | Small document window: icon, "Watt?", version, What's New and Sponsor links (underlined `Application/Regular`) |

Version strings in boards read "1.2.0", "1.1" and "1.2": **placeholders**. Always bind to the real version (app is 1.4.5).

### 7.8 Dialogs and alerts (`AppRouter` alerts, `LeftoverHelperPresentation`, `HelperUpdatePresentation`, `RootSceneView.makeWindow`)

All are Platinum Alerts (6.17): Caution icon 32 pt, message `System/Emphasized`, detail `Application/Regular`, default button last.

| Dialog | Platinum boards (L / D) |
|---|---|
| Remove the helper (confirm) | L `92:5347` / D `92:5717` |
| Uninstall Watt? (confirm) | L `92:5403` / D `92:5721` |
| Helper from last install (leftover) | L `92:5453` / D `92:5725` |
| Helper setup failed | L `92:5503` / D `92:5729` |
| Helper not approved | L `144:17965` / D `144:18016` |
| Helper diagnostic could not be saved | L `144:18067` / D `144:18118` |

### 7.9 Finish Setup lightning (`FinishSetupStrike*`)

Not a themed surface (a click-through full-screen overlay). It stays as is in both themes; see section 12 for the new trigger.

---

## 8. Parity table

Legend: **Done** = Platinum board existed before this pass. **Added** = created in this pass. **Proposed** = feature exists only as a review proposal (not on main); board labelled "Proposed". **n/a** = not a themed surface.

Default board node ids are from the Watt file: Core Screens (`21:927`), Journeys J1 to J12 (`27:985`), Battery mode (`102:1455`), Review (`123:1479`), Finish Setup lightning (`83:5122`).

| Area | Screen, state or feature | Code | Default board | Platinum boards | Status |
|---|---|---|---|---|---|
| Menu bar | Status item reading modes (Delta charging, on battery, charged on adapter, Charger Input, Charger Input unplugged, System Draw, Per Component, Icon Only, no reading, panel open) | `MenuBarStatusLabel` | `24:389` (12 boards) | L `87:1215` / D `87:1925` | Done |
| Menu bar | Light menu bar variants | `MenuBarStatusLabel` | `24:1711`, `24:1960` | L `87:1215` / D `87:1925` | Done (Platinum bar is always light or dark by mode) |
| Menu bar | Battery glyph, percent style (off, watts + percent, percent only), low and charging | `MenuBarBatteryDisplay` | `104:1065`, `104:1389` | `109:3618` L, `109:3917` D | Done |
| Menu bar | Stable width (width hold, 100 percent slot) | `MenuBarStatusWidth` | `104:2055` | `109:3618`, `109:3917` (same matrix, slot sized for 100%) | Done |
| Menu bar | Low Power Mode glyph (yellow battery) | `MenuBarBatteryDisplay` | `104:1713` | L `139:7813` / D `139:8164` | Added |
| Menu bar | No battery (desktop Mac): Draw and Icon Only only | `MenuBarStatusLabel` | `108:3131` | L `139:8518` / D `139:8837` | Added |
| Menu bar | After Quit: status item gone; relaunch from Applications | `WattApp` | `32:6494`, `35:5599` | n/a (no UI) | n/a |
| Panel | Charging (full) | `StatusPanelView .standard` | `21:928`, `31:2745` | L `87:1675` / D `87:1973` / G `87:2023` / GD `87:2048` | Done |
| Panel | On battery | `StatusPanelView .standard` | `22:130`, `31:5571` | L `87:1767` / D `87:1998` | Done |
| Panel | Charging on hold (Optimised Battery Charging) | `.optimisedChargingHold` | `31:3754` | L `137:6799` / D `137:6898` | Added |
| Panel | Fully charged on adapter | `.fullOnAdapter` | `31:4355` | L `137:6601` / D `137:6700` | Added |
| Panel | Charger can’t keep up | `.insufficientCharger` | `31:4956` | L `137:6997` / D `137:7099` | Added |
| Panel | No reading (e.g. just after wake) | `.noReading` | `32:3451` | L `137:7201` / D `137:7312` | Added |
| Panel | Desktop Mac, system draw only | `StatusPanelModel isDesktop` | `30:2786` | L `137:7423` / D `137:7522` | Added |
| Panel | Finish Setup prompt | `SetupPromptPresentation` | `30:4028` | L `138:6679` / D `138:6784` | Added |
| Panel | Finish Setup, save failed | `setupSaveFailed` | (code state) | L `138:6889` / D `138:6995` | Added |
| Panel | Component readings off | `componentReadingsEnabled false` | `29:2456` | L `138:7101` / D `138:7193` | Added |
| Panel | Helper switched off | `HelperOffPresentation` | `29:5439` | L `138:7285` / D `138:7392` | Added |
| Panel | Install helper row | `helper not installed` | `29:3270` | L `138:7499` / D `138:7601` | Added |
| Panel | Components estimate (no helper) | `includesComponents` | (code state) | L `138:7703` / D `138:7800` | Added |
| Panel | Live panel after first run | `ComponentPreviewView` | `28:2802` | L `87:1675` / D `87:1973` / G `87:2023` / GD `87:2048` | Done |
| Panel | Graphite accent for the panel | `n/a` | n/a | L `87:1675` / D `87:1973` / G `87:2023` / GD `87:2048` | Done (G, GD) |
| Right-click menu | Standard menu with Show in Menu Bar | `StatusItemContextMenu` | `22:1095`, `31:6173` | L `87:1531` / D `87:1953` | Done |
| Right-click menu | Per Component unavailable (components unavailable) | `StatusItemContextMenu` | `29:1549` | L `138:8174` / D `138:8339` | Added |
| Right-click menu | Finish Setup... item | `StatusItemContextMenu` | `30:4788` | L `138:7897` / D `138:8037` | Added |
| Right-click menu | Check for Updates... (also disabled when install location blocks updates) | `router.canCheckForUpdates` | `34:3836` | L `87:1531` / D `87:1953` | Done (disabled style is `text/disabled`) |
| Right-click menu | Low Power Mode items (On, helper required, applying) | `review #68` | `126:2254` | `144:19342`, `144:19614`, `144:19921` (L) | Proposed |
| First run | Welcome (MacBook) | `WelcomeView` | `27:987` | L `89:2441` / D `89:3194` | Done |
| First run | Welcome (desktop copy) | `WelcomeView.Variant` | `30:2275` | L `140:9563` / D `140:9647` | Added |
| First run | Choose a menu bar reading | `ChooseMenuReadingView` | `27:1354` | L `89:2873` / D `89:3249` | Done |
| First run | Choose reading, battery options unavailable | `ChooseMenuReadingView.Variant` | `30:2576` | L `140:10255` / D `140:10377` | Added |
| First run | Offer component readings | `OfferComponentReadingsView` | `27:1584` | L `89:2526` / D `89:3204` | Done |
| First run | Helper unavailable in this build | `OfferComponentReadingsView` | (code state) | L `89:2611` / D `89:3215` | Done |
| First run | Install offer (not yet installed) and installing progress | `OfferComponentReadingsView` | `28:1206` | L `140:9731` / D `140:9817` ; L `140:9903` / D `140:9991` | Added |
| First run | Waiting for approval (system notification) | `WaitingForApprovalView` | `28:1206` | L `89:2694` / D `89:3225` | Done |
| First run | Waiting for approval with Cancel | `WaitingForApprovalView` | `29:3926` | L `140:10079` / D `140:10167` | Added |
| First run | Component readings on (preview) | `ComponentPreviewView` | `28:1598` | L `89:2777` / D `89:3235` | Done |
| First run | All set | `AllSetView` | `28:2199` | L `89:2982` / D `89:3276` | Done |
| First run | All set, save failed | `AllSetView persistenceFailure` | (code state) | L `140:10499` / D `140:10591` | Added |
| First run | Coach mark: where Watt? lives | `CoachMarkView` | `28:2621` | L `89:3069` / D `89:3288` | Done |
| First run | Setup can wait (closed early, deferred coach mark) | `CoachMarkView.Variant` | `30:3675` | L `89:3112` / D `89:3298` | Done |
| First run | Setup can wait, save failed | `CoachMarkView` | (code state) | L `140:10863` / D `140:10911` | Added |
| First run | This step isn’t available | `OnboardingFlowView` | (code state) | L `140:10683` / D `140:10773` | Added |
| First run | Approval not given (timed out or cancelled) | `WaitingForApprovalView` | `29:5253` | L `142:9943` / D `142:10060` ; L `144:17965` / D `144:18016` | Added |
| First run | Finish Setup lightning strike on Done | `FinishSetupStrikeController` | `83:5122` (L1 to L6) | n/a (overlay) | n/a (see section 12) |
| Settings | Menu Bar tab | `SettingsRootView` | `25:787`, `31:7102` | L `90:3562` / D `90:4180` / G `90:4328` / GD `90:4365` | Done |
| Settings | Readings tab | `SettingsRootView` | `31:7102` | L `90:3697` / D `90:4217` | Done |
| Settings | Helper tab, on | `SettingsHelperRows` | `29:4590` | L `90:3797` / D `90:4240` | Done |
| Settings | Helper tab, not installed | `SettingsHelperRows` | `29:3270` | L `142:9081` / D `142:9189` | Added |
| Settings | Helper tab, not finished | `SettingsHelperRows` | (code state) | L `142:9297` / D `142:9405` | Added |
| Settings | Helper tab, off | `SettingsHelperRows` | `29:5439` | L `142:9513` / D `142:9621` | Added |
| Settings | Helper tab, waiting for approval | `SettingsHelperRows` | `29:3926` | L `142:9729` / D `142:9836` | Added |
| Settings | Helper tab, denied | `SettingsHelperRows` | `29:5253` | L `142:9943` / D `142:10060` | Added |
| Settings | Helper tab, on with diagnostic | `SettingsHelperRows` | (code state) | L `142:10177` / D `142:10291` | Added |
| Settings | Helper tab, removed | `SettingsHelperRows` | `32:5844` | L `142:10405` / D `142:10511` | Added |
| Settings | Notifications tab (charger, fully charged, low battery with thresholds) | `SettingsRootView` | `25:787` | L `90:3886` / D `90:4259` | Done |
| Settings | Notifications unavailable (permission off) | `SettingsRootView` | (code state) | L `143:10594` / D `143:10726` | Added |
| Settings | General tab (open at login, updates, uninstall, version) | `SettingsRootView` | `25:787` | L `90:4011` / D `90:4293` | Done |
| Settings | General: update unavailable from this folder (#108) | `UpdateConfiguration .unsupportedLocation` | (code state, main) | L `143:10110` / D `143:10230` | Added |
| Settings | General: removal, admin required and save-failure messages | `removalMessage` | `32:5397` | L `143:10350` / D `143:10472` | Added |
| Settings | Battery mode menu-bar options (percent style, icon) | `SettingsRootView` | `102:1455` page | `108:2741` to `108:2916` | Done |
| Settings | No battery Settings | `SettingsRootView` | `108:3131` | `108:2951` | Done |
| Settings | Opening Watt? again shows Settings | `AppRouter` | `32:4575` | L `90:3562` / D `90:4180` / G `90:4328` / GD `90:4365` | Done |
| Updates | 1 Checking | `UpdateCheckingContent` | `34:4482` | L `92:4735` / D `92:5632` | Done |
| Updates | 2 Available | `UpdateAvailableContent` | `34:4695` | L `92:4822` / D `92:5644` | Done |
| Updates | 2b Available Save Failed | `UpdateAvailableContent` | (code state) | L `144:15625` / D `144:15727` | Added |
| Updates | 2c Available No Notes | `ReleaseNotesBlock` | (code state) | L `144:15829` / D `144:15931` | Added |
| Updates | 3 Downloading | `UpdateDownloadingContent` | `34:5339` | L `92:4921` / D `92:5661` | Done |
| Updates | 3b Preparing Download | `UpdateDownloadingContent` | (code state) | L `144:16033` / D `144:16121` | Added |
| Updates | 3c Download Stopped | `UpdateDownloadingContent` | (code state) | L `144:16209` / D `144:16297` | Added |
| Updates | 4 Ready to Install | `UpdateReadyContent` | `34:5608` | L `92:5009` / D `92:5674` | Done |
| Updates | 4b Ready to Install with Progress | `UpdateReadyContent` | (code state) | L `144:16385` / D `144:16476` | Added |
| Updates | 5 Up to Date | `UpToDatePresentation` | `34:5822` | L `92:5094` / D `92:5685` | Done |
| Updates | 6 Couldn’t Check | `CouldntCheckPresentation` | `34:6003` | L `92:5177` / D `92:5695` | Done |
| Updates | 7 Helper Changed | `HelperUpdateSceneContent` | `29:6181`, `34:6183` | L `92:5262` / D `92:5706` | Done |
| Updates | 8 Admin Required | `SoftwareUpdateContent .adminRequired` | (code state) | L `144:16567` / D `144:16652` | Added |
| Updates | 9 Closing | `.handoffAccepted / awaitingRelaunch` | (code state) | L `144:16737` / D `144:16821` | Added |
| Updates | 10 Recovery | `resumeProtectedUpdate` | (code state) | L `144:16905` / D `144:16989` | Added |
| Updates | 11 Helper Update Waiting | `HelperUpdatePresentation` | (code state) | L `144:17073` / D `144:17159` | Added |
| Updates | 12 Helper Update Failed | `HelperUpdatePresentation` | (code state) | L `144:17245` / D `144:17331` | Added |
| Updates | 13 Helper Update Verifying | `HelperUpdatePresentation busy` | (code state) | L `144:17417` / D `144:17503` | Added |
| Updates | Check for Updates from right-click | `AppRouter.checkForUpdatesFromMenu` | `34:3836` | L `87:1531` / D `87:1953` | Done |
| What’s New | What’s New window (first launch after update) | `WhatsNewView` | (code state) | L `92:4645` / D `92:5619` | Done |
| What’s New | With heading in notes | `ReleaseNotesBlock` | (code state) | L `144:17589` / D `144:17682` | Added |
| What’s New | Notes unavailable | `UpdateReleaseNotes.promptText nil` | (code state) | L `144:17775` / D `144:17870` | Added |
| About | About Watt? panel (version, What’s New, Sponsor) | `AboutPanel` | (native panel) | L `144:18169` / D `144:18256` | Added |
| Dialogs | Remove the helper confirm | `AppRouter alert` | `32:5397`, `35:5144` | L `92:5347` / D `92:5717` | Done |
| Dialogs | Uninstall confirm | `AppRouter alert` | `35:4360`, `35:5144` | L `92:5403` / D `92:5721` | Done |
| Dialogs | Helper from last install (leftover) | `LeftoverHelperPresentation` | `35:5746`, `35:5926` | L `92:5453` / D `92:5725` | Done |
| Dialogs | Helper setup failed | `LeftoverHelperPresentation` | (code state) | L `92:5503` / D `92:5729` | Done |
| Dialogs | Helper not approved | `AppRouter line 1112` | `29:5253` | L `144:17965` / D `144:18016` | Added |
| Dialogs | Helper diagnostic could not be saved | `HelperUpdatePresentation` | (code state) | L `144:18067` / D `144:18118` | Added |
| Dialogs | Uninstalled: nothing left behind (no UI) | `n/a` | `35:5599` | n/a | n/a |
| Proposed | Charger identity row, USB-C and MagSafe (#127) | `review only` | `123:1899` | `144:18356`, `144:18550` (L) | Proposed |
| Proposed | Low Power Mode in panel: confirmed, helper setup, change failed (#68) | `review only` | `126:2254` | `144:18744`, `144:18938`, `144:19140` (L) | Proposed |
| Accessibility | VoiceOver and keyboard walkthrough annotations | `accessibilityLabel and identifiers` | `36:5056`, `36:5186`, `36:5428` | n/a (annotations, no visual change) | n/a (labels and identifiers must not change) |


Totals: every default-theme screen and state found on main has a Platinum board except the Finish Setup lightning overlay (not a themed surface) and the annotation-only VoiceOver boards. Two proposal-only features have Proposed boards.

---

## 9. Boards added for parity, and what could not be built

### 9.1 What was added

Created on Platinum page `85:3146`, below the existing sections (y 6900 and lower). Every board is built from the kit components and variables (Light = Blue mode, Dark = Blue Dark mode explicitly set), follows the existing board conventions (720 pt wide board, desktop fill, faux menu bar, window 420 to 520 pt wide at its usual offset, 40 pt bottom padding), and has a Dark twin. **114 boards in 5 sections, 57 Light/Dark pairs.** Existing boards were not touched.


**Section "Menu bar & status panel"** (`136:7131`, 30 boards, [open](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=136-7131))

| Board | Light | Dark |
|---|---|---|
| Panel / Full on Adapter | [`137:6601`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=137-6601) | [`137:6700`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=137-6700) |
| Panel / Charging Paused | [`137:6799`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=137-6799) | [`137:6898`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=137-6898) |
| Panel / Charger Cannot Keep Up | [`137:6997`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=137-6997) | [`137:7099`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=137-7099) |
| Panel / No Reading | [`137:7201`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=137-7201) | [`137:7312`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=137-7312) |
| Panel / Desktop Mac | [`137:7423`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=137-7423) | [`137:7522`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=137-7522) |
| Panel / Finish Setup | [`138:6679`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=138-6679) | [`138:6784`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=138-6784) |
| Panel / Finish Setup Save Failed | [`138:6889`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=138-6889) | [`138:6995`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=138-6995) |
| Panel / Components Off | [`138:7101`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=138-7101) | [`138:7193`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=138-7193) |
| Panel / Helper Is Off | [`138:7285`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=138-7285) | [`138:7392`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=138-7392) |
| Panel / Install Helper | [`138:7499`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=138-7499) | [`138:7601`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=138-7601) |
| Panel / Components Estimate | [`138:7703`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=138-7703) | [`138:7800`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=138-7800) |
| Menu Bar / Right-click Menu / Finish Setup | [`138:7897`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=138-7897) | [`138:8037`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=138-8037) |
| Menu Bar / Right-click Menu / Components Unavailable | [`138:8174`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=138-8174) | [`138:8339`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=138-8339) |
| Menu Bar / Low Power Mode | [`139:7813`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=139-7813) | [`139:8164`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=139-8164) |
| Menu Bar / No Battery | [`139:8518`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=139-8518) | [`139:8837`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=139-8837) |

**Section "First run"** (`140:9562`, 16 boards, [open](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=140-9562))

| Board | Light | Dark |
|---|---|---|
| First Run / 1b Welcome Desktop | [`140:9563`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=140-9563) | [`140:9647`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=140-9647) |
| First Run / 2c Helper Install Offer | [`140:9731`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=140-9731) | [`140:9817`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=140-9817) |
| First Run / 2d Helper Installing | [`140:9903`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=140-9903) | [`140:9991`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=140-9991) |
| First Run / 3b Allow the Helper with Cancel | [`140:10079`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=140-10079) | [`140:10167`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=140-10167) |
| First Run / 5b Pick the Number No Battery | [`140:10255`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=140-10255) | [`140:10377`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=140-10377) |
| First Run / 6b That’s It Save Failed | [`140:10499`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=140-10499) | [`140:10591`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=140-10591) |
| First Run / 0 Setup Unavailable | [`140:10683`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=140-10683) | [`140:10773`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=140-10773) |
| First Run / 8b Setup Can Wait Save Failed | [`140:10863`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=140-10863) | [`140:10911`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=140-10911) |

**Section "Settings"** (`142:9080`, 20 boards, [open](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=142-9080))

| Board | Light | Dark |
|---|---|---|
| Settings / Helper Not Installed | [`142:9081`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=142-9081) | [`142:9189`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=142-9189) |
| Settings / Helper Not Finished | [`142:9297`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=142-9297) | [`142:9405`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=142-9405) |
| Settings / Helper Off | [`142:9513`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=142-9513) | [`142:9621`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=142-9621) |
| Settings / Helper Waiting for Approval | [`142:9729`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=142-9729) | [`142:9836`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=142-9836) |
| Settings / Helper Denied | [`142:9943`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=142-9943) | [`142:10060`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=142-10060) |
| Settings / Helper On with Diagnostic | [`142:10177`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=142-10177) | [`142:10291`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=142-10291) |
| Settings / Helper Removed | [`142:10405`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=142-10405) | [`142:10511`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=142-10511) |
| Settings / General Update Unavailable | [`143:10110`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=143-10110) | [`143:10230`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=143-10230) |
| Settings / General Messages | [`143:10350`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=143-10350) | [`143:10472`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=143-10472) |
| Settings / Notifications Unavailable | [`143:10594`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=143-10594) | [`143:10726`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=143-10726) |

**Section "Updates, What’s New & dialogs"** (`144:15624`, 32 boards, [open](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-15624))

| Board | Light | Dark |
|---|---|---|
| Update / 2b Available Save Failed | [`144:15625`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-15625) | [`144:15727`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-15727) |
| Update / 2c Available No Notes | [`144:15829`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-15829) | [`144:15931`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-15931) |
| Update / 3b Preparing Download | [`144:16033`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-16033) | [`144:16121`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-16121) |
| Update / 3c Download Stopped | [`144:16209`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-16209) | [`144:16297`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-16297) |
| Update / 4b Ready to Install with Progress | [`144:16385`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-16385) | [`144:16476`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-16476) |
| Update / 8 Admin Required | [`144:16567`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-16567) | [`144:16652`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-16652) |
| Update / 9 Closing | [`144:16737`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-16737) | [`144:16821`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-16821) |
| Update / 10 Recovery | [`144:16905`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-16905) | [`144:16989`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-16989) |
| Update / 11 Helper Update Waiting | [`144:17073`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-17073) | [`144:17159`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-17159) |
| Update / 12 Helper Update Failed | [`144:17245`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-17245) | [`144:17331`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-17331) |
| Update / 13 Helper Update Verifying | [`144:17417`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-17417) | [`144:17503`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-17503) |
| Whats New / With Heading | [`144:17589`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-17589) | [`144:17682`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-17682) |
| Whats New / Notes Unavailable | [`144:17775`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-17775) | [`144:17870`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-17870) |
| Dialog / Helper Not Approved | [`144:17965`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-17965) | [`144:18016`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-18016) |
| Dialog / Helper Diagnostic Not Saved | [`144:18067`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-18067) | [`144:18118`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-18118) |
| About / About Watt | [`144:18169`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-18169) | [`144:18256`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-18256) |

**Section "Proposed, not on main yet"** (`144:18355`, 16 boards, [open](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-18355))

| Board | Light | Dark |
|---|---|---|
| Proposed / Panel / Charger Identity USB-C | [`144:18356`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-18356) | [`144:18453`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-18453) |
| Proposed / Panel / Charger Identity MagSafe | [`144:18550`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-18550) | [`144:18647`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-18647) |
| Proposed / Panel / Low Power Mode Confirmed | [`144:18744`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-18744) | [`144:18841`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-18841) |
| Proposed / Panel / Low Power Mode Helper Setup | [`144:18938`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-18938) | [`144:19039`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-19039) |
| Proposed / Panel / Low Power Mode Change Failed | [`144:19140`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-19140) | [`144:19241`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-19241) |
| Proposed / Right-click Menu / Low Power Mode On | [`144:19342`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-19342) | [`144:19479`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-19479) |
| Proposed / Right-click Menu / Low Power Mode Helper Required | [`144:19614`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-19614) | [`144:19769`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-19769) |
| Proposed / Right-click Menu / Low Power Mode Applying | [`144:19921`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-19921) | [`144:20056`](https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=144-20056) |

### 9.2 Built with caveats (reusable parts versus hand-built frames)

* A few boards use **detached** instances where the kit component could not be resized or have nodes removed: the Panel Header on the long-copy panels, and the progress bars on Update 3b and 4b. They are visually identical to the kit components; implement them with the normal components.
* The panel rows for **Helper Is Off** and **Install Helper** are hand-built frames (a caption plus a push button), not yet promoted to a `Watt / ...` component. In code both are one "helper action row": `Application/Regular` caption, then one push button.
* Existing short mode labels in the older boards (for example "Delta") are left as drawn. The real copy comes from `WattDisplayMode.title` and the strings in code. **Text in boards is illustrative; code strings win.**
* Version placeholders ("1.2.0", "1.1", "1.2") in update, About, What's New and Settings boards are placeholders (app is 1.4.5).

### 9.3 Proposed, not on main yet

Two review proposals have Proposed boards so the theme is ready when they land: **#127 Charger identity** (charger identity row with USB-C or MagSafe connector glyph, serial line) and **#68 Low Power Mode** (a "Low Power Mode on" caption, "Turn on Low Power Mode" with Set Up Helper..., "Couldn't turn on Low Power Mode" with Try Again, and right-click items "Low Power Mode" (checked), "Set Up Helper..." and "Turning on..."). They are labelled "Proposed" and must not block the theme work. They contain no new components.

### 9.4 Not built

* **Finish Setup lightning FX** (default page `83:5122`, boards L1 to L6, 12 FX components). It is a borderless, click-through, full-screen overlay with no chrome and no theme dependency, so a Platinum variant would be a copy. Kept unthemed. Its trigger changes (section 12).
* **VoiceOver and keyboard annotation boards** (`36:5056`, `36:5186`, `36:5428`) are annotation sheets, not screens. Platinum custom controls **must keep the existing accessibility labels, identifiers and traits** (`WattControlLabel`, `accessibilityIdentifier("onboarding.allSet.done")` and similar).
* **Settings > Appearance** (the theme switch itself) has no board, because it is new. Layout is specified in 11.3 using existing components.
* **Release Artwork** page (`60:1026`): app icon, small-size proof sheet, menu-bar symbol sign-off. Out of scope for theming; the pixel icon in `assets/icon/` is the Platinum-flavoured alternative icon and is not used as the app icon unless decided (open question 14.8).

---

## 10. What the app lacks today

* **No theme or appearance setting at all.** `PreferencesStore` and `StoredPreferences` carry display, precision, notification, update and onboarding preferences, but nothing about look. The app follows macOS appearance and the user's accent colour.
* **No custom control layer.** The UI is native SwiftUI controls: 15 `.bordered` and 15 `.borderedProminent` buttons, 4 `.switch` toggles, 5 `.menu` pickers, one `.radioGroup`, `Form` with `.grouped` (5) and `.columns` (1). Platinum needs its own styles for every one of them.
* **No custom window chrome.** Windows use the system title bar (`Window` scenes, `Settings`, and `NSWindow` instances built in `RootSceneView.makeWindow`). The onboarding window already uses `.hiddenTitleBar`.
* **No custom font.** `WattTypography` is system text styles only. Pixelify Sans and VT323 are not bundled.
* **Native alerts.** "Up to date", "Couldn't check", the confirmation and helper dialogs are `NSAlert` or system sheets today.
* **System popover for the panel.** The status panel is an `NSPopover` (`WattFallbackStatusItem`) with a system arrow and material.
* **System `NSMenu`** for the right-click menu.
* **Switches versus checkboxes.** The default theme uses switches for Open at login and similar; Platinum boards use checkboxes.
* **Tabs.** Settings is a single scrolling grouped form; the boards use five tabs (see 14.5).
* **No design tokens beyond five colours.** `WattColors` has 10 properties, only 5 call sites; most colour comes from semantic SwiftUI styles (`.secondary`, `.primary`).
* **A single-launch bolt strike.** `FinishSetupStrikeController.play` runs once per launch, only from the onboarding Done button, and it fades and closes its host window.

---

## 11. Fit with current code

Reference: `DesignSystem/Theme/WattColors.swift`, `WattSpacing.swift`, `WattTypography.swift`, `WattMotion.swift`, `DesignSystem/Components/*`, `Models/WattPreferences.swift`.

### 11.1 Theme model and persistence

```swift
// Models/WattPreferences.swift (new types)
enum WattTheme: String, Codable, CaseIterable, Sendable { case standard, platinum }
enum PlatinumAccent: String, Codable, CaseIterable, Sendable { case blue, graphite }

private struct StoredPreferences: Codable {
    // ...existing fields...
    // Optional so a preferences file written before themes still decodes (same pattern as menuBarIcon).
    var theme: WattTheme? = nil
    var platinumAccent: PlatinumAccent? = nil
}

final class PreferencesStore: ObservableObject {
    @Published var theme: WattTheme = .standard { didSet { save() } }
    @Published var platinumAccent: PlatinumAccent = .blue { didSet { save() } }
    // load():  theme = p.theme ?? .standard ; platinumAccent = p.platinumAccent ?? .blue
    // snapshot for save(): pass both through the existing StoredPreferences initialiser
}
```

* **Default stays `.standard`** so existing users see no change. Platinum is opt-in.
* Appearance (light or dark) is **not** a separate Platinum setting: Platinum follows macOS appearance. `Blue` and `Blue Dark` come from the system `colorScheme`; `Graphite` and `Graphite Dark` likewise.
* Add tests beside the existing preferences tests: decode of a file with no theme keys gives `.standard`; round trip of both values.

### 11.2 Environment injection

```swift
struct WattPalette {            // same role names as WattColors, plus the Platinum-only tokens
    var accent, primaryLabel, secondaryLabel, disabledLabel, windowBackground, rowFill,
        separator, focusRing, success, destructive: Color
    var platinum: PlatinumTokens?   // nil in the standard theme
}
extension EnvironmentValues { @Entry var wattTheme: WattTheme = .standard
                              @Entry var wattPalette: WattPalette = .standard }
```

* `PlatinumTokens` holds the 37 colour tokens from 4.2, built from a table keyed by (accent, colorScheme). Hex values in `assets/kit-dumps/variables-resolved.txt` are the source; put them in one Swift file as `Color(hex:)` constants named after the tokens (`windowBg`, `controlFacePressed`, ...).
* Resolve in one wrapper view, `WattThemeRoot`, applied once per scene: `Settings`, each `Window`, `WhatsNewScene`, the onboarding scene, `MenuBarRootView` (for the popover host), and the `NSHostingView`s in `RootSceneView.makeWindow` and the AppKit helper windows (they sit outside the SwiftUI scene tree, so they need the modifier explicitly). It reads `PreferencesStore.theme`, `PreferencesStore.platinumAccent` and `@Environment(\.colorScheme)`.
* Keep `WattColors` as the **standard** palette (all existing call sites compile). Migrate its 5 call sites to `@Environment(\.wattPalette)`.

### 11.3 Mapping the existing design system to Platinum tokens

**WattColors**

| WattColors | Standard | Platinum token |
|---|---|---|
| `accent` | `Color.accentColor` | `control/accent` (selection and progress), `menu/highlight-bg` (menu and status-item highlight) |
| `primaryLabel` | `.labelColor` | `text/primary` |
| `secondaryLabel` | `.secondaryLabelColor` | `text/secondary` |
| `disabledLabel` | `.disabledControlTextColor` | `text/disabled` |
| `windowBackground` | `.windowBackgroundColor` | `window/bg` |
| `rowFill` | `.quaternaryLabelColor` | `field/bg` (inset wells), `selection/text-bg` (selected row) |
| `separator` | `.separatorColor` | two-line `bevel/shadow` over `bevel/highlight` |
| `focusRing` | `.keyboardFocusIndicatorColor` | `focus/ring` (2 pt outside) |
| `success` | `.systemGreen` | `green/500` `#00BB00` |
| `destructive` | `.systemRed` | `alert/stop` `#DD0000` |

**WattSpacing** (application surface sizes stay; rhythm values map to Metrics)

| WattSpacing | Value | Platinum |
|---|---|---|
| `xxs`, `xs`, `sm`, `md`, `lg`, `xl` | 3, 4, 8, 12, 16, 20 | `space/xs` 4, `space/md` 8, `space/lg` 12, `space/xl` 16, `space/2xl` 20 (Platinum has 2, 4, 6, 8, 12, 16, 20; use the nearest, prefer 4/8/12/16/20) |
| `dividerHeight` | 0.5 | 2 pt etched separator (1 pt shadow plus 1 pt highlight) |
| `sectionRadius`, `windowRadius` | 12 | `radius/none` 0 for windows and sections; 4 for push buttons; 8 for the default ring |
| `buttonHeight` | 24 | `size/push-button` 20 (default button 34) |
| `menuBarHeight` | 24 | `size/menu-bar` 20 (scenery only) |
| `formRowHeight` | 42 | rows are about 20 to 30 pt tall in boards (`Watt / Setting Label` 16 plus 2 plus 12); drop the fixed 42 in Platinum |
| `panelWidth` and the panel heights | 320 and 473, 265, 279, 347, 319, 335 | keep; board heights are mock |
| `settingsWidth`, `settingsContentHeight`, `onboardingWidth` | 580, 680, 480 | keep; boards are 520, 324 and 420 mock |

**WattTypography** (SwiftUI text styles to Platinum text styles)

| WattTypography | Platinum |
|---|---|
| `body` | `System/Regular` (Pixelify 12 / 16) |
| `bodyEmphasized`, `headline` | `System/Emphasized` (Pixelify Bold 12 / 16) |
| `welcomeTitle`, `title`, `largeTitle` | `Large/Emphasized` (Pixelify Bold 14 / 18), used by Step Header; no larger size exists in the kit |
| `subheadline` | `Application/Regular` (10 / 13) |
| `footnote` | `Small/Regular` (9 / 12) |
| (new) `reading` | `Mono/Regular` (VT323 14 / 14) |
| (new) `readingLarge` | `Watt Platinum/Reading Large` (VT323 32 / 30) |

Implement as `WattTypography.font(_ role:, theme:)` or a `View.wattFont(.body)` modifier that reads the theme from the environment. `WattMotion` is theme-independent; Platinum adds no animation except the optional indeterminate progress slide, which must obey Reduce Motion.

### 11.4 Controls: where the work is

The seam already exists in `DesignSystem/Components/`:

* `WattActionButton` (styles `bordered`, `prominent`, `destructive`): in Platinum map to Push Button Normal, Default (prominent), and Normal with the `alert/stop` text colour (destructive). Implement `PlatinumPushButtonStyle` and `PlatinumDefaultButtonStyle` (`ButtonStyle`, with `isPressed`, `isEnabled`). **Also replace the 31 direct `.buttonStyle(...)` call sites** with `WattActionButton` or a themed style modifier (`.wattButtonStyle(.prominent)`) so theme switching is one place.
* `WattFormRow` (`LabeledContent`): Platinum row = `HStack { Watt / Setting Label, Spacer, control }`.
* `WattWindowScaffold`: today only adds a headline; in Platinum it also draws the title bar (6.16) and content padding.
* Toggles: `.toggleStyle(.switch)` (4) becomes `PlatinumCheckboxToggleStyle`; `.checkbox` (1) too.
* Pickers: `.pickerStyle(.menu)` (5) becomes a Platinum pop-up (`Menu` with a custom label: 140 x 20 box, arrow box, bevel). `.radioGroup` (1, `ChooseMenuReadingView`/`ReadingPicker`) becomes Platinum radios.
* `Form` `.grouped` (5): replace with a `PlatinumPane` stack (Tab Pane for Settings; plain 16 pt padded stack for onboarding).
* Progress bars: `ProgressView` becomes `PlatinumProgressBar` (determinate and indeterminate).
* `WattControlLabel` must keep working on the new controls (it stamps AX title and description on the backing NSView). Re-run the UI tests that read `accessibilityIdentifier`s.
* List `Divider()` becomes `PlatinumSeparator`.

### 11.5 Windows, panel, menu, alerts

* **Windows** (`Window`, `Settings`, `makeWindow`): use `styleMask [.titled, .closable, .miniaturizable, .fullSizeContentView]`, `titleVisibility = .hidden`, `titlebarAppearsTransparent = true`, hide the three standard buttons, and draw the Platinum title bar in SwiftUI. Wire the close, zoom and collapse boxes to `performClose`, `zoom` and `miniaturize`. Keep the system window title in `window.title` for accessibility and Mission Control; only the drawn text is custom. Drag by the title bar (`isMovableByWindowBackground` or a drag region). `.windowResizability(.contentSize)` stays. The window shadow is hard: `hasShadow = false` and draw it (5).
* **Status panel**: `NSPopover` cannot lose its arrow or material. For Platinum either (a) host the same SwiftUI view in a borderless `NSPanel` positioned under the status item (preferred; matches the menu-like boards), or (b) keep `NSPopover` and accept the arrow. Behaviour to preserve: transient dismissal, `animates = false`, the `StatusPanelAnchor` registration, reuse versus new SwiftUI tree on close.
* **Right-click menu**: either build `NSMenuItem`s with custom `view`s (Platinum row: 18 pt, check slot, shortcut, submenu arrow) inside the system `NSMenu` (the system still draws the frame and shadow, so the hard frame is approximate), or show a borderless panel. The first option keeps keyboard and VoiceOver menu semantics for free and is the recommended first step.
* **Alerts and dialogs**: introduce `PlatinumAlert` (6.17) as a SwiftUI view in a small modal window, driven by the same presentation structs (`LeftoverHelperPresentation`, `HelperUpdatePresentation`, `UpToDatePresentation`, `CouldntCheckPresentation`) so copy, buttons and default actions do not change. Keep `NSAlert` for the standard theme.
* **Status item**: leave `NSStatusItem` and its button. In Platinum draw the reading in VT323 14 with the pixel bolt (or battery) glyph. The bar behind it is macOS.
* **Settings > Appearance**: a new block at the top of the **General** tab: a `Theme` row (popup: Standard, Platinum) and, only when Platinum is selected, an `Accent` row (popup: Blue, Graphite). Use `Watt / Setting Label` (label plus `Small/Regular` description: "Platinum is a classic Mac look.") and a 140 pt popup, separated from "Open at login" by a Platinum separator. Changing it applies live: every window re-renders from the environment, the open panel closes and reopens on next click.

### 11.6 Graphite

The kit defines Graphite and Graphite Dark (grey accents). Two boards each exist (Panel Charging, Settings Menu Bar). The token table is complete for all four modes, so shipping Graphite is just the `PlatinumAccent` switch above. If it is cut from v1, drop `platinumAccent` and the Accent row.

### 11.7 Fonts

Bundle **Pixelify Sans** (Regular, Bold) and **VT323** (Regular), both under the SIL Open Font License; ship the licence text in the app's acknowledgements and the repository. Register at launch through `ATSApplicationFontsPath` or `CTFontManagerRegisterFontsForURL(.process)`. Only load them when the theme is Platinum. Fall back to `SF Mono` for VT323 and the system font for Pixelify if registration fails. Check the notarised build and the helper targets do not need the fonts (they do not render UI).

### 11.8 Tests and fixtures

The repo has fixture launches (`App/Fixtures/*`, `J*FixtureLaunch`) and UI tests that capture each journey. Add a `theme` launch argument to `WattFixtureLaunchGate` so every fixture can render in Platinum, then compare screenshots to `assets/boards/` (2x, so the app capture at 2x will match board size). Unit tests: palette table (hex for each token and mode against `variables-resolved.txt`), `WattTheme` persistence, button style metrics.

---

## 12. Bolt animation replay after an update (authorised, `pt204u`)

**Requirement (Benjamin):** "after the update the bolt animation should play again when it first starts up with the 'what's new' window triggering it."

**Reading of it:** the "bolt animation" is the J1.6 Finish Setup lightning strike (`FinishSetupStrikeController`, `FinishSetupStrikeTimeline`, a bolt from the top of the screen onto a button, then an arc to the status item). It currently plays once, from the onboarding Done button. After an update, on the first launch of the new version, when the What's New window opens automatically, the strike plays again with that window as the target. It is not related to the theme and works in both themes. If Benjamin meant a different animation, this section needs revisiting (open question 14.1).

**Behaviour**

1. Trigger only on the **automatic** path: `AppRouter.considerWhatsNew(...)` returns `.show` and `present(.whatsNew)` runs. Do **not** play from About > What's New (`showInstalledReleaseNotes`), from a same-version launch, or on a fresh install (`.suppress`).
2. Play once the What's New window is on screen, from `whatsNewDidAppear()` (the same moment the "presented" record is written), so the existing once-per-version guarantee (`WhatsNewRecord.presentedVersion`) is also the once-per-update guarantee. No new persistence is needed; `FinishSetupStrikeController.hasPlayed` additionally keeps it to once per launch.
3. Target: the What's New **Done** button (`whatsNew.done`). Add `.finishSetupStrikeAnchor(anchor)` to that button, exactly as `AllSetView` does, and build the request with `FinishSetupStrikeAnchor.request(router:)`. If the frame is nil, skip silently (the controller already does).
4. The arc continues to the status item when it is visible (`StatusItemPlacement`), as today.
5. **Do not close the window.** The onboarding strike fades and dismisses its host. Add a mode to `FinishSetupStrikeRequest`, for example `hostBehavior: .dismiss | .shakeOnly`, default `.dismiss`. For `.shakeOnly`, the controller keeps `scheduleShake` (window shake at impact) but skips `scheduleFade` and does not call `onDismiss` (pass an empty closure). The window stays open for the user to read and press Done.
6. Reduce Motion: the controller already shows a static glow instead and tears down at `reducedEnd` (0.9 s); keep it, and again do not dismiss the window.
7. Startup ordering: `considerWhatsNew` runs in `AppRouter.launch()` after onboarding and settings decisions; if the onboarding window is also showing (state not complete), What's New is already suppressed (`guard onboardingComplete`), so the two strikes cannot overlap.
8. Accessibility: the overlay panel is already hidden from VoiceOver (`setAccessibilityElement(false)`) and click-through. Nothing else to announce.
9. In the Platinum theme the Done button is the Platinum default button; the anchor view is invisible and sits behind it, so the target frame is the 92 x 34 default button.

**Tests**

* `WhatsNewCenter.evaluate` cases already exist; add an AppRouter-level test with a `FinishSetupStrikePlaying` spy: `.show` plus `whatsNewDidAppear()` calls `play` once; About path never does; a second `whatsNewDidAppear` for the same version never does; Reduce Motion path passes `.shakeOnly` and does not dismiss.
* Extend the controller test: `.shakeOnly` never touches window alpha and never calls the dismiss closure.

---

## 13. Suggested build order

1. Tokens: `PlatinumTokens` table, `WattTheme`, `PlatinumAccent`, preferences fields and tests, environment injection (no visible change).
2. Fonts bundled and registered; `wattFont` modifier.
3. Primitives: bevel, border, stripes, separator, button styles, checkbox, radio, pop-up, progress, tab, pane (build a gallery in `DesignSystem/Verification/WattComponentGallery.swift` and compare to `assets/kit-dumps` and the board PNGs).
4. Window chrome and Settings, with the Appearance row to switch on (General tab). Settings is the densest surface and exercises every control.
5. Onboarding and What's New windows; **bolt replay (section 12)** is independent and can land at any point.
6. Update windows and alerts (`PlatinumAlert`).
7. Status panel and right-click menu; status item glyph and font.
8. Battery-mode extras (battery glyph, Low Power Mode), then the Proposed boards when #127 and #68 land.

---

## 14. Open questions and risks

1. **Which animation?** Section 12 assumes the Finish Setup lightning strike. Confirm.
2. **Font licensing and size.** Pixelify Sans and VT323 are SIL OFL 1.1; confirm bundling and add the licence. Pixelify Sans is a variable font; ship static Regular and Bold instances if the build cannot embed variable fonts.
3. **macOS appearance versus Platinum modes.** Spec says Platinum follows system light or dark. A user may want a fixed Platinum light regardless of system. Add a third value later if requested.
4. **Dark bevels.** The kit effect styles hard-code light greys; dark boards inherit them (visibly lighter bevels). The tokens `bevel/highlight`, `bevel/shadow`, `bevel/dark-shadow` carry proper dark values. Recommended: use the tokens in code. Decide whether to update the boards to match.
5. **Tabbed versus scrolling Settings.** Boards show five tabs; the app scrolls one form. Tabs shrink each page and match Platinum; scrolling keeps current muscle memory and keyboard order. The boards assume tabs.
6. **Panel as popover versus panel.** See 11.5. A borderless panel changes focus and dismissal behaviour and needs testing with full-screen apps and multiple displays.
7. **Right-click menu fidelity.** Custom-view `NSMenuItem`s are approximate; a hard 2 pt shadow and square corners are not achievable inside a system `NSMenu`.
8. **App icon.** The pixel Watt? icon is the Platinum Step Header icon. Whether it also replaces the Dock and About icon in Platinum (an alternate app icon is not supported for unsandboxed macOS apps without runtime `NSApp.applicationIconImage`) is undecided.
9. **Window sizes.** Boards are narrower than the app windows (panel 290 vs 320, onboarding 420 vs 480, Settings 520 vs 580). Spec keeps app sizes; confirm that content should stretch rather than the windows shrink.
10. **Version placeholders** ("1.2.0") in boards. Bind to the real version in code.
11. **Two features not on main.** #127 and #68 Proposed boards may change when the features are finalised.
12. **Accessibility.** Pixel fonts at 9 to 12 pt are small. Check Increase Contrast (`accessibilityDisplayShouldIncreaseContrast`): consider forcing `text/secondary` to `text/primary` and `control/border-disabled` darker. Check Reduce Transparency (no transparency used) and Reduce Motion (only indeterminate progress and the strike).
13. **Dark mode status item.** macOS draws the bar; Platinum text colour must follow the bar's appearance (use template-style tinting or read `button.effectiveAppearance`).
14. **Dynamic Type and larger text.** Fixed pixel sizes ignore the system Text Size preference. If larger text support is a requirement, the theme should expose 1x and 1.25x type scales.

---

## 15. Appendix

### 15.1 Figma node index

| What | Node |
|---|---|
| Watt file | `9DKDgUfEqidZdZQEVlQgLS` |
| Platinum page | `85:3146` |
| Platinum kit file | `qeRURtj9YC4nhw3wIZ1XyH` (library key `lk-35588b3b...`) |
| Components section (12 local components) | `86:3240` |
| Menu bar & status panel (original, 10 boards) | `87:1924` |
| First run (original, 18 boards) | `89:3193` |
| Settings (original, 12 boards) | `90:4179` |
| What's New, updates & dialogs (original, 24 boards) | `92:5618` |
| Added: Menu bar & status panel | `136:7131` |
| Added: First run | `140:9562` |
| Added: Settings | `142:9080` |
| Added: Updates, What's New & dialogs | `144:15624` |
| Added: Proposed, not on main yet | `144:18355` |
| Battery mode page | `102:1455` |
| Review page (#127, #68) | `123:1479` |
| Finish Setup lightning page | `83:5122` |
| Core Screens page | `21:927` |
| Journeys page (J1 to J12) | `27:985` |
| Pixel icon component set (kit) | `26:254` (Size 32 `26:255`, Size 16 `26:263`); imported into the Watt file as `95:1065` |
| Color variable modes (Watt file library ids) | Blue `1:1`, Blue Dark `22:0` |

Link pattern: `https://www.figma.com/design/9DKDgUfEqidZdZQEVlQgLS/?node-id=89-2441` (replace `:` with `-`).

### 15.2 Original boards (64, all 2x PNG in `assets/boards/original/`)


| Node | Name | Mode |
|---|---|---|
| `89:2441` | First Run / 1 Welcome / Light | Color=Blue |
| `89:2526` | First Run / 2 Helper Offer / Light | Color=Blue |
| `89:2611` | First Run / 2b Helper Unavailable / Light | Color=Blue |
| `89:2694` | First Run / 3 Allow the Helper / Light | Color=Blue |
| `89:2777` | First Run / 4 Helper Is On / Light | Color=Blue |
| `89:2873` | First Run / 5 Pick the Number / Light | Color=Blue |
| `89:2982` | First Run / 6 That’s It / Light | Color=Blue |
| `89:3069` | First Run / 7 Coach Mark / Light | Color=Blue |
| `89:3112` | First Run / 8 Setup Can Wait / Light | Color=Blue |
| `89:3194` | First Run / 1 Welcome / Dark | Color=Blue Dark |
| `89:3204` | First Run / 2 Helper Offer / Dark | Color=Blue Dark |
| `89:3215` | First Run / 2b Helper Unavailable / Dark | Color=Blue Dark |
| `89:3225` | First Run / 3 Allow the Helper / Dark | Color=Blue Dark |
| `89:3235` | First Run / 4 Helper Is On / Dark | Color=Blue Dark |
| `89:3249` | First Run / 5 Pick the Number / Dark | Color=Blue Dark |
| `89:3276` | First Run / 6 That’s It / Dark | Color=Blue Dark |
| `89:3288` | First Run / 7 Coach Mark / Dark | Color=Blue Dark |
| `89:3298` | First Run / 8 Setup Can Wait / Dark | Color=Blue Dark |
| `87:1215` | Menu Bar / States / Light | Color=Blue |
| `87:1531` | Menu Bar / Right-click Menu / Light | Color=Blue |
| `87:1675` | Panel / Charging / Light | Color=Blue |
| `87:1767` | Panel / On Battery / Light | Color=Blue |
| `87:1925` | Menu Bar / States / Dark | Color=Blue Dark |
| `87:1953` | Menu Bar / Right-click Menu / Dark | Color=Blue Dark |
| `87:1973` | Panel / Charging / Dark | Color=Blue Dark |
| `87:1998` | Panel / On Battery / Dark | Color=Blue Dark |
| `87:2023` | Panel / Charging / Graphite | Color=Graphite |
| `87:2048` | Panel / Charging / Graphite Dark | Color=Graphite Dark |
| `90:3562` | Settings / Menu Bar / Light | Color=Blue |
| `90:3697` | Settings / Readings / Light | Color=Blue |
| `90:3797` | Settings / Helper / Light | Color=Blue |
| `90:3886` | Settings / Notifications / Light | Color=Blue |
| `90:4011` | Settings / General / Light | Color=Blue |
| `90:4180` | Settings / Menu Bar / Dark | Color=Blue Dark |
| `90:4217` | Settings / Readings / Dark | Color=Blue Dark |
| `90:4240` | Settings / Helper / Dark | Color=Blue Dark |
| `90:4259` | Settings / Notifications / Dark | Color=Blue Dark |
| `90:4293` | Settings / General / Dark | Color=Blue Dark |
| `90:4328` | Settings / Menu Bar / Graphite | Color=Graphite |
| `90:4365` | Settings / Menu Bar / Graphite Dark | Color=Graphite Dark |
| `92:4645` | Whats New / Light | Color=Blue |
| `92:4735` | Update / 1 Checking / Light | Color=Blue |
| `92:4822` | Update / 2 Available / Light | Color=Blue |
| `92:4921` | Update / 3 Downloading / Light | Color=Blue |
| `92:5009` | Update / 4 Ready to Install / Light | Color=Blue |
| `92:5094` | Update / 5 Up to Date / Light | Color=Blue |
| `92:5177` | Update / 6 Couldn’t Check / Light | Color=Blue |
| `92:5262` | Update / 7 Helper Changed / Light | Color=Blue |
| `92:5347` | Dialog / Remove the Helper / Light | Color=Blue |
| `92:5403` | Dialog / Uninstall / Light | Color=Blue |
| `92:5453` | Dialog / Helper From Last Install / Light | Color=Blue |
| `92:5503` | Dialog / Helper Setup Failed / Light | Color=Blue |
| `92:5619` | Whats New / Dark | Color=Blue Dark |
| `92:5632` | Update / 1 Checking / Dark | Color=Blue Dark |
| `92:5644` | Update / 2 Available / Dark | Color=Blue Dark |
| `92:5661` | Update / 3 Downloading / Dark | Color=Blue Dark |
| `92:5674` | Update / 4 Ready to Install / Dark | Color=Blue Dark |
| `92:5685` | Update / 5 Up to Date / Dark | Color=Blue Dark |
| `92:5695` | Update / 6 Couldn’t Check / Dark | Color=Blue Dark |
| `92:5706` | Update / 7 Helper Changed / Dark | Color=Blue Dark |
| `92:5717` | Dialog / Remove the Helper / Dark | Color=Blue Dark |
| `92:5721` | Dialog / Uninstall / Dark | Color=Blue Dark |
| `92:5725` | Dialog / Helper From Last Install / Dark | Color=Blue Dark |
| `92:5729` | Dialog / Helper Setup Failed / Dark | Color=Blue Dark |

### 15.3 Battery mode Platinum boards (page `102:1455`, in `assets/boards/battery-mode/`)

| Node | Name |
|---|---|
| `108:2741` | Settings / Menu Bar / Light |
| `108:2776` | Settings / Menu Bar / Dark |
| `108:2811` | Settings / Menu Bar / Graphite |
| `108:2846` | Settings / Menu Bar / Graphite Dark |
| `108:2881` | Settings / Menu Bar / On / Light |
| `108:2916` | Settings / Menu Bar / On / Dark |
| `108:2951` | Settings / No battery / Light |
| `109:3618` | Menu Bar / Light (percent and battery matrix, 1258 x 313) |
| `109:3917` | Menu Bar / Dark |

### 15.4 Asset index

| File | What |
|---|---|
| `assets/icon/watt-icon-32.svg`, `watt-icon-16.svg` | Pixel Watt? icon, one `rect` per pixel run, colours baked in (`#333333` tile, `#666666` top-left rim, `#111111` bottom-right shadow, `#000000` outline, `#FFFFFF` bolt and question mark, `#00BB00` dot). Render with `shape-rendering: crispEdges` or nearest-neighbour |
| `assets/icon/watt-icon-{32,16}@{1x,4x,8x}.png` | Raster exports, transparent background, nearest-neighbour |
| `assets/icon/watt-icon-preview-4x-light-and-dark-desktop.png` | Preview on both desktops |
| `assets/svg/watt-glyph-*.svg` | Bolt, battery, plug, chip; `currentColor` fill |
| `assets/svg/glyph-*.svg` | Kit glyphs: checkmark, mixed, radio dot, pop-up arrows, arrows (4), disclosure (2), command, grow, system menu |
| `assets/svg/progress-stripes-indeterminate.svg` | 160 x 12 diagonal stripe pattern, fill `progress/fill` (#6666CC); recolour per token |
| `assets/patterns/titlebar-stripes-light-mode.svg`, `...-dark-mode.svg` | 138 x 11 title-bar stripe field (rows `#AAAAAA`/`#FFFFFF` light, `#111111`/`#555555` dark) |
| `assets/boards/**` | 2x board PNGs, 187 files |
| `assets/kit-dumps/` | Component and variable dumps (see section 1) |

Board PNGs are the visual ground truth. Where a PNG and this text disagree on a pixel measurement, take the measurement from the PNG at 2x (divide by 2).
