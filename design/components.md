# Components

Sizes in points on a 393 × 852 pt iPhone (the mockup's frame). Colours are
token names from [tokens.md](tokens.md), type roles from [type.md](type.md),
timings from [motion.md](motion.md). Strings are the hub's wherever the hub
has the same thing; phone-only strings are marked. Sample data in this file
is made up.

## The drop

The one motif: launch, the running-shot icon, the hold pill, the countdown,
cycle drops, rating drops, the Pull tab icon.

### Geometry

Two paths in a 64 × 72 box (spec, "The drop logo"; `theme.rs` `paths`):

- Outline: `M32 6 C32 6 14 30 14 44 a18 18 0 0 0 36 0 C50 30 32 6 32 6 Z`.
  It starts at the tip, runs down the left side, round the bottom, up the
  right side. Length about 150.
- Crema curve: `M24 46 a8 8 0 0 0 8 8`, the lower left quarter of a circle
  inside the bottom. Length about 14.

```swift
struct DropOutline: Shape {
    func path(in r: CGRect) -> Path {
        let s = min(r.width / 64, r.height / 72)
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + x * s, y: r.minY + y * s) }
        var path = Path()
        path.move(to: p(32, 6))
        path.addCurve(to: p(14, 44), control1: p(32, 6), control2: p(14, 30))
        // Bottom half circle, centre (32, 44), left to right through the bottom.
        path.addArc(center: p(32, 44), radius: 18 * s,
                    startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
        path.addCurve(to: p(32, 6), control1: p(50, 30), control2: p(32, 6))
        path.closeSubpath()
        return path
    }
}

struct DropCrema: Shape {
    func path(in r: CGRect) -> Path {
        let s = min(r.width / 64, r.height / 72)
        var path = Path()
        path.addArc(center: CGPoint(x: r.minX + 32 * s, y: r.minY + 46 * s), radius: 8 * s,
                    startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
        return path
    }
}
```

SwiftUI's `clockwise` is inverted in its y-down space; render both shapes
over the SVG once and compare before trusting the flags.

Draw-in and unwind use `.trim`, not dash offsets: `trim(from: 0, to: p)`
draws from the start of the path; `trim(from: 0, to: 1 − u)` unwinds it
back toward the start (what the hub's dash offset 0 → 150 does). Round line
caps, round joins. Strokes are given in 64-box units below; multiply by
`width / 64` for points.

### States

| State | Size (pt) | Outline | Crema curve | Stroke (box units) | Motion |
|---|---|---|---|---|---|
| Launch logo | 80 × 90 | `Text`, draws in | `Crema`, draws in | 1.5 | Launch |
| Running (label icon) | 12 × 14 | `Crema` | none | 6 | Breathes, 1.6 s |
| Hold pill | 15 × 18 | `Muted` (`Text` while held), then `Crema` drawn over it | `Crema`, drawn at the end | 6.4 (crema over it 7) | Follows the hold |
| Countdown | 22 × 25 | `Track` underneath, `Muted` on top, unwinds | `Crema`, drains first | 6 | Done screens |
| Cycle, empty | 15 × 18 | `DotInactive` | none | 6 | |
| Cycle, current | 15 × 18 | `Text` | none | 6 | Breathes, 1.6 s |
| Cycle, done | 15 × 18 | `Crema`, filled `Crema` | none | 6 | |
| Rating | 30, 16 or 11 wide | see [Rating drops](#rating-drops) | none | 6 (4 at 30) | |
| Pull tab icon | 24 × 27 | `currentColor` (`Text` / `Muted`) | none | 4.5 | |
| Live Activity | 16 × 19; 12 × 14 compact | `Crema` (dark value) | none | 6 (7 compact) | Static |

## Hold pill

The one way to start (and stop) a run from the phone. Hold, never tap:
the screen gets touched while placing the cup, and the user must mean it.

**Anatomy.** Capsule, 50 tall, radius 25, 1.5 border. Inside, left to right:
optional drop (15 × 18), 10 gap, label (17 pt). Padding 18 left, 22 right
(22 both sides without the drop). Width fits the widest label the pill can
show, so it doesn't change size between "Stopping at 36 g" and "Hold to
stop" (firmware sizes it for "Stopping at 999 g", `shot.rs:130`). Under the
label: the fill layer, clipped to the capsule.

**Variants.**

| Variant | Label | Drop | Fill and border accent |
|---|---|---|---|
| Start | "Hold to start" (phone wording; the hub's is "Move paddle or hold to start") | yes | `Crema` |
| Start a program | "Hold to start" on the prep screen, "Hold to backflush with water" on the detergent done screen | yes | `Crema` |
| Stop a remote shot | "Stopping at 36 g", reads "Hold to stop" while held | no | `Muted` |
| Stop a program | "Hold to stop" | no | `Muted` |

**States.** Idle (`Hairline` border, `Muted` label), holding (fills, label
`Text`), full (stays full 400 ms, then empty), running back, hidden (slot
shows text instead). Timings in [motion.md](motion.md#hold-pill).

**Touch.** The hit area extends 8 pt beyond the capsule on every side (the
hub uses 16 × 24 px, `hold.rs:207-211`). Track the press with a
`DragGesture(minimumDistance: 0)`: touch down starts filling, touch up or
moving more than 24 pt outside the hit area runs it back. Call
`prepare()` on the impact generator at touch down. VoiceOver: label "Hold
to start", hint "Double-tap and hold". VoiceOver passes a double-tap-and-hold
through as a long press, so the same gesture works.

**After full.** The pill doesn't start anything visible by itself. The
command goes to the ShotStopper (FF17); the shot screen appears only when
FF18 answers, about 0.15 s later, so a refusal never flashes the shot
screen. A refusal shows in the bottom slot (below).

## Bottom slot

One place at the bottom of every full-screen state, 56 tall, centred
118 pt above the bottom edge (just above the tab bar on Pull, and at the
same height on the shot, done and cleaning screens, so the pill and the label
never jump between screens).

What it shows on Pull, in priority order:

| Condition | Content | Colour |
|---|---|---|
| A refusal, for 4 s | "Move the paddle back first", "No scale: start with the paddle", "The Stopper is busy, try again", "No answer from the Stopper", "Manual is on: start with the paddle", "The Stopper refused to start", "No water: is the machine on?" (`ready.rs:40-50`) | `Amber`, still |
| ShotStopper out of reach | "Out of reach: the hub still times shots" (phone only) | `Muted`, breathing |
| No scale | "No scale: start with the paddle" | `Muted`, breathing |
| Manual next shot armed | "Manual: stop with the paddle" | `Muted`, breathing |
| Otherwise | Hold pill "Hold to start" | |

The mockup writes "ShotStopper" in the refusals ("The ShotStopper is busy,
try again"). Use the hub's "Stopper" wording above.

Between pill and text it plays the slot morph ([motion.md](motion.md#pull-ready)).
On the running shot it holds the shot label (icon + text) or the stop pill;
on cleaning, "Hold to stop" or "Flushing".

## Status row

Problems only, in a fixed order left to right: ShotStopper, scale, server.

**Anatomy.** A centred row, 24 tall, 16 pt from each screen edge, under the
Clean and Info buttons. Each chip is an amber icon and, while announced, its
word (13 pt `Amber`, 7 pt after the icon). Chips 12 pt apart.

| Chip | Icon (pt) | Word | Mockup wording |
|---|---|---|---|
| ShotStopper | paddle wedge, 13 × 15 | "Stopper not found"; "Bluetooth is off" (phone only) when the phone's Bluetooth is off | "ShotStopper not in reach" |
| Scale | rounded rectangle with a dash, 18 × 13 | "Scale not found" | same |
| Server | cloud with a slash, 18 × 13 | "Server offline" | same |
| Crowded | the icons alone, then one word | "Connection issues" | same |

"Bluetooth is off" is needed because the hub has no such state. The
ShotStopper word follows the hub ("Stopper not found", `status.rs:169`);
the mockup's "ShotStopper not in reach" describes the same condition in
other words. See the [README](README.md#inconsistencies).

The scale chip is not shown while the ShotStopper is out of reach: the scale
state is then unknown, not missing.

**Effects** (not part of the row, but caused by it): no ShotStopper → target
`Muted`, no hold pill, Clean button at 35 % opacity and inactive; no scale →
target `Muted`, no hold pill, Clean still works; server offline → lists from
cache with a dim "last synced 07:41".

**Toast.** "3 shots synced" ("1 shot synced"): 13 pt `Green` in a capsule
with a 1 pt `ToastBorder` border, 5 × 12 padding, radius 20. It takes the
row's place while it shows.

## Pull (ready) screen

Top to bottom: nav row (Clean button left, Info button right, 44 × 44 each,
`Muted` icons), status row, then the column centred at 150 pt from the top:
tag (small caps), bean name (30 medium, 8 above), origin (16 `Muted`, 3
above), the slot (170 tall, 22 above) holding the target or the bag, the
dial-in line ("18 g in · grind 2.5", 16 `Muted`), and the bottom slot.

- Tap the tag, name or origin: bean picker sheet.
- Tap the target: Target sheet. A tap while the bag shows only skips to the
  grams.
- The bag: the bean's cutout image, at most 118 pt wide, centred in the slot.

Tag strings: "Picked on this phone", "New bag", "Pulled today", "Pulled
yesterday", "Pulled 4 days ago". The tag depends on open question 6 (a pick
made on the hub doesn't reach the phone yet).

## Running shot

Full screen, tab bar hidden. Small caps source tag at 150 pt from the top,
only when the paddle didn't start it ("From this phone", "From the hub").
The clock (96 pt, tenths) centred. The bean (16 `Muted`) 62 pt below centre.

A paddle shot takes the hub's warm path when the app was open at its
start, and the cold path when the app was opened (or reopened) during it.
Timings in [motion.md](motion.md#running-shot).

| Shot | Picture | Bottom slot |
|---|---|---|
| Warm, before the latch | Big paddle above centre, lever 35°; clock at 0.45, 108 pt down; bean 92 pt down | "Keep the paddle left" (no icon) |
| Warm, latched | Lever swings to −35° | "Move the paddle back" (`Green`) |
| Warm, 1.6 s later | Paddle fades and lifts away; clock and bean back to full size and place | Running drop + "Stopping at 36 g" |
| Cold, before the latch | Full clock | Mini paddle (`Text`, 35°) + "Keep the paddle left" |
| Cold, latched | Full clock | Mini paddle swings to −35°, `Green` + "Move the paddle back" (`Green`) |
| Cold, 1.5 s later | Full clock | Running drop + "Stopping at 36 g" |
| Remote (phone or hub) | Full clock | Stop pill "Stopping at 36 g" / "Hold to stop" |
| No scale, or manual | Full clock | Running drop + "Timing" or "Manual: stop with the paddle" |

**Big paddle.** The hub's top-down Linea Micra paddle (spec, "Paddle
drawing"), 180 × 160 pt (the 90 × 80 box at 2×), its centre 190 pt above the
screen centre. Ribbed cap, four ribs and the dotted travel arc (dash 2 4) in
`Hairline`; the lever wedge filled `Background` with a `Text` outline and the
`Chamfer` line; pivot screw (r 2.2) `Background` with a `Muted` outline;
1.5 strokes in box units. The lever rotates about the pivot (45, 16). Paths
in `pull-hub/ui/src/theme.rs` (`paths::PADDLE_*`).

**Mini paddle.** 18 × 18 in a 24 box. Wedge
`M10.6 3.5 L13.4 3.5 L15.6 17.2 Q15.8 18.5 14.6 18.5 L9.4 18.5 Q8.2 18.5 8.4 17.2 Z`,
1.5 stroke, rotated about the pivot (12, 5); pivot circle radius 1.4, filled
`Background`, 1.2 stroke. Colour `Text`, `Green` from the latch.

No live weight yet (a crema line from FF1A is planned for later, notes
"Later"). Either side
may stop any remote run, so "Hold to stop" shows on shots started from the
phone and from the hub (notes, question 3).

## Done screen

Full screen. The time where the clock was, lifting 51 pt. Under the centre
(6 pt below): details "36.2 g, Kiamba Ridge" (17 `Muted`; the yield appears
when it arrives), the saved row (12 above: 16 pt check, 7 gap, 15 pt text),
the dim sub line (13 `Dim`, 4 above), the rating drops (34 above), "Grind,
dose, note" (15 `Muted`, 14 above, opens Edit shot). Countdown drop 40 pt
above the bottom.

Saved row states. Whoever started the shot saves it (notes, "Saving"): the
phone saves the shots it started, the hub saves hub and paddle shots, and the
other device only shows the run.

| Started from | State | Check and text | Sub line |
|---|---|---|---|
| This phone | Uploading | `Muted` check, "Saving" | |
| This phone | On the server | `Green` check, "Saved" | |
| This phone | Server offline | `Muted` check, "Saved on this phone" (phone only) | "Syncs when the server is back" |
| Hub or paddle | Until the hub's record is on the server | `Muted` check, "The hub saves it" (phone only) | |
| Hub or paddle | The phone found the hub's record on the server | `Green` check, "Saved" | |
| Hub or paddle | The hub hasn't uploaded, server up | `Muted` check, "Saved on hub" | "Syncs when the hub is back online" (phone only) |
| Hub or paddle | Server offline | `Muted` check, "Saved on hub" | "Syncs when the server is back" |

With the pull curve (next section) the time lifts 95 pt instead of 51, the
details, saved row and sub line sit 44 pt higher, the strip goes 28 pt under
the last of them (14 in the mockup; doubled so the curve reads apart from the texts), and the rating drops sit 20 pt under the strip.

"Saved on hub" is the firmware's wording (`done.rs:280`); the mockup writes
"Saved on the hub". The check draws in muted either way and turns green in
place when the server confirms (400 ms, CSS ease).

**A rating on a hub-saved shot.** The phone finds the hub's record by the
same FF13 time and a start within a few seconds, and holds the rating until
then. While it waits, the nav-bar confirmation that usually reads green
"Saved" (see Shot detail) reads `Muted` "Waits for the hub" (phone only),
with no haptic. The mockup shows that confirmation only in shot detail; a
rating on the done screen itself gets no line of its own, the saved row
already says "The hub saves it". When the
record arrives, the held rating goes up without another message.

## Pull curve (done screen)

The hub's trendline on the done screen (spec "Done", 2026-11-29;
`pull-hub/ui/src/screens/done.rs:42-169`, `core/src/curve.rs`). It shows how
the shot pulled, in the moment, without asking for a tap. The full chart
with axes stays in shot detail ([Weight curve](#weight-curve)).

**Anatomy.** A strip with no axes, labels, grid or background, centred
under the saved row. Two lines, each scaled to its own maximum (they share
no scale, so their heights don't compare):

- Weight: `Crema`, round caps and joins, drawn on top.
- Flow: `Muted`, thinner, the weight's change over ±1 s (a 2 s window,
  `curve.rs:33-34`), clamped at 0.
- While it draws: a round `Crema` dot at the weight line's head.

80 points across the strip (`curve.rs:24`), from 0 to the shot's end, so a
long pre-infusion shows as a flat start. Crema here is the shot replaying as
it draws in; once whole it stays as the record of that run until the
countdown ends, as on the hub.

| | Hub (proto px) | iPhone (pt) | iPad (Pull pane) | Watch 45 mm (pt) |
|---|---|---|---|---|
| Strip | 160 × 42 | 272 × 70 | 272 × 70 | 166 × 36 |
| Weight stroke | 1.5 | 2 | 2 | 1.5 |
| Flow stroke | 1 | 1.5 | 1.5 | 1 |
| Head dot (diameter) | 4 | 6 | 6 | 4 |
| Texts moved up | 26 | 44 | 44 | 22 |
| Time lift, without / with the strip | 30 / 56 | 51 / 95 | 51 / 95 | 25 / 47 |

The phone uses the same 2 / 1.5 strokes as the shot detail chart, so the
two read as the same drawing at two sizes.

**When it shows.** Only when the samples are whole enough to tell the truth
(`curve.rs:25-32`): no more than a fifth of the ShotStopper's samples lost,
no gap over 1 s between two samples, and samples within 2 s of both the
start and the end. Otherwise the screen is laid out exactly as without it,
with no placeholder and no "no curve" note. The decision is made once, when
the done screen appears. A curve that arrives later (for example with the
hub's upload) is never slid in under the texts; it is in Shots.

Where the samples come from depends on who records them: the hub records
FF1A for every shot it sees and uploads them with its record; the phone and
the watch need their own FF1A subscription (notes, "Later": live curve, and
the watchOS section on the ShotStopper handover). Without samples at the
moment the done screen appears, there is no strip.

**Setting.** "Pull curve", on by default. The hub has it under Settings →
Shots ("Weight and flow" / "Off"). The phone has no settings screen, so it is
a row in the Info sheet: "Pull curve" with a value "Weight and flow" or
"Off" (tap toggles, selection haptic). It is the phone's own setting, not
synced with the hub's. The watch follows the iPhone's setting.

Motion in [motion.md](motion.md#done-screen).

## Weight curve

In shot detail between the yield line and the bean card. A segmented
control ("This shot" / "Same bean": `Divider` track, the selected segment
`Card` with a `CardBorder` ring, 13 pt), a legend line (12 pt), the chart
(full width, 210 pt), a line of derived values (13 `Muted`).

- **Lines:** weight `Text` 2 pt; flow `Muted` 1.5 pt on a right-hand g/s
  scale; the drip tail after the stop `Dim`. Grid lines `Divider`, axis
  labels 11 pt `Dim` (flow labels `Muted`), the last x label carries the
  unit ("30 s"). Round joins. Swift Charts: `LineMark` with
  `.interpolationMethod(.catmullRom)` for weight, `.linear` would show the
  quantisation steps.
- **Markers:** dashed `Hairline` rules (2/3) with an 11 pt `Dim` label at
  the top: "Latch", "Stop" or "Paddle".
- **Flow:** least-squares slope over ±1 s of raw samples, clamped at 0.
- **Samples:** "1964 of 1966 samples" under the curve, footnote `Muted`,
  also with none missing ("292 of 292 samples"); always "samples". More
  than 5 % missing (lost × 20 > total) adds " · ⚠ 73 lost over
  Bluetooth" with the amber warning mark (Pull Web: an amber dot). No
  total, or one below the count: "292 samples". Shots and filter brews
  alike (`CurveSamples`). Lost samples are not drawn as gaps.
- **Scrub:** long press and drag; a `Muted` rule and two dots (weight
  `Text`, flow `Muted`); the legend becomes "13.5 s · 10.9 g · 2.0 g/s";
  selection haptic on touch-down; letting go restores the legend.
- **Same bean:** this shot `Text` 2 pt over up to four earlier shots `Dim`
  1.5 pt, weight only; below, one row per shot (when; time · grind), this
  shot in `Text`, the rest `Dim`.

## Bean trends

A sheet (760 pt, scrolls) from the bean card in shot detail: bean name,
"roaster · 17 days off roast · 18 shots", then three charts (112 pt):
Shot time (s), Ratio (1 : x), Mean flow (g/s), x = days off roast with the
unit on the last label. Points 3 pt `Muted` joined by a 1 pt `Hairline`
line; the shot you came from 5 pt `Text` with a `Card` ring; hand-stopped
shots are 3 pt rings in `Dim`, left out of the line. Grind changes: dashed
`Hairline` rule, "grind 2.5" in 11 `Dim` (the older label is dropped when
two are closer than about 70 pt). The y range never shrinks below a sane
span (8 s, 0.3, 0.8 g/s), so noise doesn't look like a trend. A footnote:
"Dashed: grind change · Ring: stopped by hand".

## Rating drops

Five drops, 14 pt apart on the done screen and in Edit shot (30 pt wide), 5
apart in shot detail (16), 3 apart in the Shots list (11).

| Drop state | Fill | Outline |
|---|---|---|
| Empty | none | `Hairline` |
| Full | `Text` | `Text` |

Whole drops only, 1 to 5 (open question 9, settled 26 Nov); not rated is
no value, never 0. A tap on drop *n* sets *n*; tapping the drop of the
current value clears it (same rule as the web). Each tap: selection haptic,
saved to the shot, and on the done screen the countdown restarts. VoiceOver:
one adjustable element ("Rating, 3 of 5"), swipe up and down in steps of 1,
down from 1 clears it. The list shows drops only when a shot is rated
(nothing, not five empty drops, when it isn't).

The rating drops are `Text`, not crema: a rating is not a run in progress.

## Cycle drops

One drop per cycle (5 for a backflush, 8 with detergent), 15 × 18, 12 apart,
centred at 188 pt from the top on the cleaning screen. States: empty,
current, done (see [The drop](#states)). A flush has none.

## Cleaning screens

**Running.** Small caps title ("Backflush", "Detergent backflush", "Flush")
at 150 pt, cycle drops, seconds left as the big number, "Water on" (`Text`)
or "Pause" (`Muted`) 17 pt under it, bottom slot "Hold to stop" (or
"Flushing" with the running drop).

**Prep** (in the Clean sheet). The blind basket from above (112 pt: outer
circle r 44 `Text`, inner r 34 `Hairline`, 1.5 stroke; detergent specks in
`Crema` for the detergent program), one sentence (17 pt): "Lock in the blind
basket with a quarter teaspoon of detergent." / "Lock in the blind basket." /
"Take the portafilter out. Water runs 2 s into the drip tray." (flush, no
drawing), the duration in `Dim` 14 pt ("5 × 10 s on, 10 s off · about
1.5 min"), then a "Back" outline pill and the hold pill side by side. A
refusal shows under them in `Amber` 14 pt.

**Done.** Check 64 pt (`Green`), title 22 medium ("Backflush done",
"Detergent backflush done", "Backflush stopped"), the next step 16 `Muted`
("Swap back to your basket." / "Rinse the blind basket, then backflush with
water to wash the detergent out." / "Stopped before the last cycle."), the
water pill after a full detergent run, the countdown drop.

## Sheets

All secondary screens are sheets over the two tabs: Next bean, Target,
Clean, Info, Edit shot.

**Anatomy.** `Card` background, 38 pt top corners, 1 pt `SheetEdge` top
edge, grab bar 36 × 5 `Hairline` 7 pt from the top, header row (title 20
medium left, a 30 pt round close button in `Divider` with a `Muted` ✕
right), content, 34 pt bottom padding.

**Behind.** The screen behind scales to 0.94, moves down 8 pt, dims to 42 %
and rounds its corners to 38 pt, in 450 ms with the standard curve. A tap on
the dimmed area closes the sheet.

**Building it.** Use native `.sheet` with
`.presentationBackground(Color.pullCard)`,
`.presentationCornerRadius(38)` and `.presentationDragIndicator(.visible)`,
rather than a custom container. iOS scales and dims the screen behind only
at the large detent. Use `.large` for Next bean and Edit shot (long
content); Target, Clean and Info fit their content (`.presentationDetents`
with a fitted height), and there iOS only dims. That is a small difference
from the mockup, and cheaper than rebuilding sheet physics. If the scale
turns out to matter for the short sheets too, build one custom presenter for
all five, not one per sheet.

**Main action.** A filled capsule, 50 tall, radius 25, `Text` fill,
`Background` label 17 medium, 20 pt side margins: "Done" (Target), "Save"
(Edit shot). One per sheet at most. Secondary actions are outline pills
(15 pt `Muted`, 1.5 `Hairline` border, radius 22, 9 × 18 padding): "Back".

**Fields** (Edit shot). `Background` fill, sunk into the card, 1 pt
`CardBorder`, radius 12, 17 pt text, at least 46 tall; labels 13 `Muted`, 16
above.

**Stepper** (Target). Two 56 pt round buttons with a 1.5 `Hairline` border
and 28 pt "−" / "+", the 80 pt number between them in a fixed 150 pt width.
"For Kiamba Ridge from now on" 14 `Muted` under it. Where the target is saved
is open question 1; the mockup saves it to the bean on the server and lets
the hub write FF11.

**Switch** (Manual next shot). Native `Toggle` tinted `Text`. The row is at
40 % opacity and inactive when auto-stop isn't available.

## Lists

**Shots tab.** Large title "Shots" (34 medium, 104 pt from the top), grouped
by day with small caps headers ("Today", "Yesterday", "Mon 23 Nov"). Row:
time column 76 wide (22 pt + 14 pt unit), then bean (16) and
"36.2 g · 07:42 · grind 2.5" (14 `Muted`), rating drops on the right if
rated. 12 × 20 padding, 14 gap, `Divider` separator inset 20, `Card`
press highlight. Offline: a dim "Server offline: last synced 07:41" under
the title.

**Bean picker** ("Next bean"). Sections "New bags", then "Pulled", most
recent first. Row: 60 pt thumbnail (radius 12, `Background`, the bag
cutout), name 17 medium, roaster 14 `Muted`, "17 days off roast · 5 shots
left" 13 `Dim`, target on the right (17 pt + 14 pt unit), a 22 pt check
column. Separator inset 94. Picking: `Muted` check at once, `Green` when
the server stored it, then the sheet closes. Offline: "Server offline: the
list is from 07:41. Picking waits for the server." in `Dim`.

**Shot detail.** Nav row: "‹ Shots" (`Muted`) left, a transient
confirmation in the middle after an edit or rating (green check + "Saved";
`Muted` "Saved on this phone" when the server is offline; `Muted` "Waits for
the hub" while a hub-saved shot isn't on the server yet; fades in 400 ms,
out after 2.2 s), "Edit" (`Text`) right. Small caps date ("Yesterday,
07:51"), the time at 80 pt, "36.1 g out of 36 g" (17 `Muted`), the bean card
(`Card`, `CardBorder`, radius 18, 12 padding, thumbnail + name + "roaster ·
origin"), then label/value rows (16 pt, `Muted` label left, value right,
`Divider` under each): Dose, Grind ("not set" in `Dim`), Ratio ("1:2.0"),
Started from ("Paddle", "The hub", "This phone"), Ended ("ShotStopper"
when it ended the shot, "By hand" otherwise; it doesn't know whether the
weight, the 50 s limit or a lost scale did it), Rating (16 pt drops or "not
rated" in `Dim`). Then "Note" (13 `Muted`) and the note (16, or "No note" in
`Dim`). The record keeps who started a shot (who also saved it) and how it
ended, not who pressed stop; there is no "Stopped by" row.

**Info.** Label/value rows as in shot detail: Server, ShotStopper (FF19:
"build 12", "build 13 at power-on", "downloading 40%", "Wi-Fi failed"),
Scale ("unknown" in `Dim` while the ShotStopper is out of reach), Hub ("seen
just now · 0.3.2"), Queued on this phone, Pull curve ("Weight and flow" or
"Off", the one setting here: a tap toggles it), Appearance ("follows the
iPhone").
A 7 pt dot before the value: `Green` working, `Amber` failing. Footer, 13
`Dim`: "Wi-Fi, server and the ShotStopper's update host are set on the
hub's setup page, not here."

**Clean.** Rows: 32 pt icon, title 17 medium, description 14 `Muted`
("Water only, blind basket. 5 × 10 s."). A due program shows a 7 pt `Crema`
dot and "Due · last one 9 days ago" in `Crema` instead of the description.
Separator inset 66.

Build lists with `List` and `.listStyle(.plain)`, `Background` row
backgrounds and `Divider` separator tint, so swipe, Dynamic Type and
VoiceOver come for free.

## Tab bar

Two tabs, "Pull" (drop icon) and "Shots" (three lines), 90 pt apart. 83 tall,
1 pt `Divider` top line, `Background` fill, labels 11 pt, `Muted`, `Text`
when current. Hidden on the full-screen states (shot, done, flush, cleaning,
launch). A native `TabView` with a custom tab bar appearance is fine if it
can match this; otherwise draw it.

## Brew done

The brew's done screen uses the shot's sizes (`Done` in
`PullFinishedShot.swift`) and paces like a finished shot: the time big as
m:ss (truncated, as the scale shows it), "250 g water · 15.0 g in · 1:16.7"
with the bean on its own line under it, the saved row, then the curve
strip replaying from the left over 2.4 s: weight in Straw, flow (g/s,
smoothed over ±1 s like the brew page) as a thinner Straw line at 55 % on
its own scale (at least 4 g/s high), the pours shaded at 14 % and the taps
as dotted hairlines; on the phone a time axis under it (0:00, a tick each
minute, the stop), on the watch none, so the screen fits. At the bottom
the countdown dripper (its drop drains, then the outline unwinds) goes
back to ready at `Done.end` (7.1 s), as a shot does. Any tap or drag on the
screen stops it and shows Done instead; a failed save shows Retry and Done.
No rating, no note: they happen later on the brew's page, as for shots.

**No pour.** With a scale on and the net weight never past 2 g, the
record isn't saved by itself: "No pour on the scale" in amber, no curve,
and Discard | Save. Saved, it carries no water.

**Running.** The step due now in Title 2 semibold (Title 3 when long) and
the next one in Title 3 on the iPhone and iPad (the phone lies on the
counter); on the watch footnote, caption 2 when long, wrapping to four
lines. A scale lost mid-brew shows its last weight muted and "Scale lost,
reconnecting" in amber where the ratio was; the clock keeps going. If the
scale comes back reading about 0 g after at least 5 g, it restarted and
tared itself: the last weight is carried over as an offset, and the done
screen says so.

## Figures

The big numbers at the top of the bean, shot and filter brew pages share
one layout (`PullFigureRow`, `PullFigure`), so moving between them the
numbers don't jump:

- Always three equal columns, 12 pt apart, set apart by space only (no
  rules). A missing third value (no ratio) leaves its place empty, so the
  first two stay put. On iPad the row keeps the phone's width (at most
  480 pt) instead of spreading out.
- Label footnote medium `Muted`, 3 pt over the value; value 34 pt,
  tracking -0.7, monospaced digits; unit 15 pt `Muted`; a lead ("1:")
  17 pt `Muted`. The three sizes grow with Dynamic Type (as the bean page
  had them) so the numbers stay bigger than their labels; a value shrinks
  (down to 40 %) instead of wrapping.
- Shots and brews have a dim caption line under the value ("goal 36 g",
  "drawdown 1:09", "92 °C", "15,0 g in"), reserved when empty. Beans have
  none and no empty line; they keep their "Espresso" and "Filter ·
  Origami, Sunday" headings.
- The shot page's digits count up once when it opens (not with Reduce
  Motion).

## Dial-in

A card on the bean page, right above "Recent brews": grind against time
from `GET /stats/beans/{id}` (`dial_in`), as Pull Web draws it. The server
groups the brews into setups (grinder for espresso; brewer, recipe and
grinder for filter), names and orders them and picks the one to open on;
the app shows what it gets. No setups, an older server without `dial_in`
or a failed request: no card, and no error on the page. It loads beside
the bean and its brews and never holds them up.

- An Espresso block and a Filter block, each only with setups. The
  "Espresso" / "Filter" subheads (the figure groups' heading style) show
  only when both are there.
- More than one setup: a chip (capsule, `Line` hairline, footnote medium,
  chevron.down) with the setup's label opens a native menu, a checkmark on
  the current one and "1 brew" / "7 shots" under each. It sits right on
  the heading's line when it fits, under it when it doesn't; its target is
  44 pt tall. A pick survives a reload while that setup is still there.
  One setup: no chip, its label goes in the caption.
- Caption: "Grind and time" subheadline semibold, then in `Dim` "seconds by
  grind setting" / "total time by grind setting" and " · " what the setups
  share (or the only setup's label), when there is any.
- Scatter, 160 pt: grind on x, time on y, gridlines `Divider` on y only,
  labels `Muted`, x labels centred under their ticks. Axes as on the web:
  the grind padded by a tenth of its spread (half a step at least), about
  four ticks on a 0.1 / 0.2 / 0.5 / 1 / 2 / 5 / 10 step; espresso in whole
  seconds, 2 s around the shots and 6 s wide at least; filter 5 s around
  the brews, 45 s wide at least, lines on quarter, half or whole minutes
  ("3:15"). One dot alone sits in the middle of a sane range.
- Tap or drag picks the nearest dot (bigger, `Text`); the line under the
  chart reads "Grind 12: 3:08, drawdown 0:41, Sunday" (espresso
  "Grind 2.4: 27.8 s, Monday"), else "Tap or drag across the chart to
  inspect". VoiceOver reads each dot ("Grind 12", "3:08, Sunday"); the chip
  reads its setup and announces a new pick.

## Pictures

Drawings of brewers, machines, prep tools, grinders and kettles, the same
as Pull Web's (design/pictures/pictures.py; `scripts/import-pictures.sh`
puts them in `Native/Pictures.xcassets` as `Pictures/KEY`, light and dark,
vector data kept; the watch target leaves the catalogue out). The server
matches names to drawings: `picture` is the chosen key (nil: automatic),
`picture_shown` the one to draw. The app keeps no matching rules; a key
it has no art for draws the kind's plain one (`dripper`, `machine`,
`tools`, `grinder`, `kettle-stove`). An older server without the fields
or `GET /pictures`: no drawing and no pencil.

- Settings lists (brewers, machines, prep tools, grinders, kettles): the
  drawing left of the row, 46 pt (a little more with Dynamic Type),
  archived ones at 45 %. Hubs and devices have none.
- A page that only shows the thing (the kettle page): the drawing, 88 pt,
  by the name, as the bean page's header, on the page background; no
  pencil.
- Add and edit forms: the same header, and the drawing is the picture
  picker. A small round pencil sits at its bottom right (28 pt, `Card`
  fill, `CardBorder` line, `Muted` pencil); the whole drawing is the tap
  target, with the pointer's highlight on iPad. It opens a page of tiles
  (card, 14 pt corners, 64 pt drawing, caption name, the same hover),
  Automatic first with the matched name under it, the picked one
  outlined 2 pt in `Crema`; a tap picks and goes back, the pick shows at
  the top at once, and the form saves it with the rest ("" sends
  automatic). There is no Picture row.
- Titles: an add form's header says "New grinder", "New brewer" and so on,
  so the bar shows no title (it stays the screen's name for VoiceOver).
  An edit form's header names the thing: the bar says what it is
  ("Brewer", "Machine") or keeps its "Edit grinder" / "Edit kettle", as
  the bean page's "Bean" over the bean's name. Kettles: the pencil is on
  Add kettle and the kettle's Edit form.
- While Automatic, the drawing follows what's typed:
  `GET /pictures/match?kind&name&note&model&method&type` (a machine's
  model, a brewer's method, a kettle's type), 300 ms after the last change;
  a newer change cancels the older request and a late answer is dropped.
  The query is percent-encoded by hand (`&`, `+`, `=`, accents). A failure
  or an older server's 404 keeps the last drawing (a new record: the
  kind's plain one); it never holds up typing or saving. A pick by hand
  stays while typing; the Automatic tile still follows. No matching rules
  in the app (`GearPictureDraft`, `GearPictureMatch`).
- Larger accessibility text sizes put the name under the drawing.
- VoiceOver: drawings in rows and headers are decorative. On a form the
  drawing is a button, "Picture", valued "Automatic, Niche Zero" or the
  picked name, hint "Changes the picture."; the header's name is a
  heading. The tiles are buttons named after the drawing, the picked one
  with the selected trait.
- The brew and Ready screens show no drawings.

## Brew page

From the Brews tab: time (m:ss), water and ratio as the shared figures
("Figures"; drawdown, temperature and dose as their notes), the
date and quick rating, the bean card with the brewer, then "Brew curve":
poured water and pour rate, each with the pours shaded and the taps
marked, the axis in m:ss; bloom, pours, drawdown, pour and peak rate; then
Setup (brewer, method, coffee, water, beverage, temperature, grind, prep,
source), the recipe as brewed, the note. Edit (`PATCH /brews/{id}`) and
delete with undo as on the shot page. The editor's recipe text field has
the cue rule as its footer.

## Live Activity and Dynamic Island

Started when a run begins while the app is open. Whether that is reliable
enough, or needs server push, is open question 7. Always dark colours (see
[tokens.md](tokens.md#dynamic-island-and-live-activity)).

**Lock screen card.** Radius 24, 16 × 18 padding, dark `Card` at 92 %, 1 pt
dark `CardBorder`. Left: a 22 pt icon column, then line 1 (16 medium `Text`)
and line 2 (14, `Muted` or `Green`). Right: the number, 44 pt tabular, unit
18 `Muted`.

| State | Icon | Line 1 | Line 2 | Number |
|---|---|---|---|---|
| Shot running | drop 16 × 19 `Crema` | "Kiamba Ridge" | "Stopping at 36 g" | seconds counting up |
| Latched (1.5 s) | drop | "Kiamba Ridge" | "Move the paddle back" (`Green`) | seconds |
| Manual | drop | "Kiamba Ridge" | "Manual" | seconds |
| Done, saved | check 20 `Green` | "36.2 g · Kiamba Ridge" | "Saved" (`Green`) | "28.6 s" |
| Done, not on the server yet | check `Muted` | same | "Saving" / "The hub saves it" | "28.6 s" |
| Done, server or hub offline | check `Muted` | same | "Saved on hub" / "Saved on this phone" | "28.6 s" |
| Backflush | drop | "Backflush" | "2 of 5 · water on" / "2 of 5 · pause" | seconds left |
| Flush | drop | "Flush" | "Flushing" | seconds left |

**Compact island.** Leading: the drop 12 × 14 (the check 16 when done).
Trailing: the seconds, 15 medium tabular, then " s" regular `Muted`.

**Expanded island.** Leading: icon + line 1 (16 medium); below it line 2
(14). Trailing: the number at 48 pt + unit 18 `Muted`. A tap opens the app.

**Minimal** (another app's activity is also running): the drop alone.

**A brew.** The same activity with `mode: "brew"`: the dripper with its
Straw drop instead of the drop, "Brew", the weight over the water target
("191.2 / 250 g"), the recipe step due now as a third line, and the clock
running to 60 minutes. A shot's activity is unchanged.

As built (Dec 2026): 20 × 16 insets with a 30 pt glyph column; the timer
is the system's `Text(timerInterval:)` sized by a hidden "00:00", never
`fixedSize` (that left the card and the island without a timer). The
dimmed (Always On) card turns secondary and keeps the system timer. The
watch's Smart Stack uses the `.small` family: glyph and timer on one
line, the weight, the step, leading-aligned.

The breathing drop in the mockup can't be built in WidgetKit; see
[motion.md](motion.md#live-activity-and-dynamic-island). The activity ends
with the done state, about as long as the done screen would show; a longer
stay on the lock screen is a later choice.
