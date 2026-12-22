# watchOS

The watch is closer to the hub than the iPhone is: you start a shot on the
wrist, follow it to "Saved", rate it, and change the machine. It has no
history or bean management. Everything below
builds on [tokens.md](tokens.md), [type.md](type.md), [motion.md](motion.md),
[components.md](components.md) and [haptics.md](haptics.md); this file only
says what changes on the wrist.

Agreed with the mockup thread (`pull-watch-prototype.html`, 30 Nov 2026).
How the watch reaches the ShotStopper, and what happens when it can't, is
researched in `pull-app-notes.md` (watchOS section); this guide doesn't
repeat it.

## Screen sizes

Designed at 45 mm. The other sizes scale from it and round to whole points.

| Case | Screen (pt) | Factor | Used for |
|---|---|---|---|
| 41 mm (and 40, 42 mm) | 176 × 215 | 0.9 | smallest layout, check every screen here |
| 45 mm (and 44, 46 mm) | 198 × 242 | 1 | the design size |
| 49 mm Ultra | 205 × 251 | 1.04 | |

The newer 42 and 46 mm cases (187 × 223, 208 × 248) use the 41 and 45 mm
values; their extra points go to margins, not bigger type.

Content sits in the safe area, edge to edge on black. Text gets no extra
side gutter beyond the system's; lists use the system list insets.

## Tokens

watchOS is dark only, so the watch uses the dark values of every token in
the shared colour sets: true black `Background` (the OLED pixels are off),
`Crema #C9A97A`, `Green #A9C9A4`, `Amber #E3A65B`. Meanings are unchanged.
On a small OLED screen the rules matter more:

- **No large lit areas.** The only large coloured area is the hold fill,
  and it stops at a 30 % mix into black and lasts under a second.
- **Crema stays small:** the running drop, the cycle drops, the curve.
- **Amber only for problems.** On the wrist an amber mark is read as "look
  at this", so the status row stays empty whenever things work.

### Recording a watch-started shot

Keep the app executing and the ShotStopper connected through final yield.
Subscribe to FF1A before starting and persist the watch's samples with its
shot record. Wrist down reduces the display without interrupting capture.

### Always-On and wrist down

When `isLuminanceReduced` is true (wrist down with Always-On, or a covered
screen):

| Element | Awake | Always-On |
|---|---|---|
| `Text` | `#F2EEE7` | the `Muted` value |
| `Muted`, `Dim` | unchanged | unchanged |
| `Crema`, `Green`, `Amber` | unchanged | unchanged: they carry the state |
| Running clock | tenths, 10 updates a second | whole seconds with the system timer text, no tenths |
| Breathing (hint, running drop, current cycle drop) | breathes | still, at full opacity |
| Pull curve | draws in | hidden |
| Hold fill | grows under the finger | hidden; a touch wakes the screen first |
| Countdown drop | drains | keeps draining at the reduced update rate |

```swift
@Environment(\.isLuminanceReduced) private var dimmed

Text(dimmed ? clockWholeSeconds : clockTenths)
    .foregroundStyle(dimmed ? Color.pullMuted : Color.pullText)
```

Whether the app is still frontmost and connected when the wrist drops is a
Bluetooth question (notes, watchOS section). The table says how it looks if
it is.

## Type

SF Compact, the watch's system font, in `.regular` and `.medium`, with
`.monospacedDigit()` on every changing number. The rules from
[type.md](type.md) hold: units on the baseline, uppercase small caps tags
with tracking, no semibold.

| Role | 41 mm | 45 mm | 49 mm | Weight | Colour |
|---|---|---|---|---|---|
| Big number (clock, target, seconds left, done time), tracking −2 % | 44 | 48 | 50 | regular | `Text` or `Muted` |
| Unit next to it | 14 | 15 | 16 | regular | `Muted` |
| Bean name (one line, truncates at the tail) | 16 | 17 | 18 | medium | `Text` |
| Body, details, list values | 14 | 15 | 16 | regular | `Text` or `Muted` |
| Hint, bottom line | 13 | 14 | 15 | regular | `Muted` |
| Small caps tag (+0.08 em) | 11 | 11 | 12 | regular | `Muted` |
| Status word | 12 | 13 | 14 | regular | `Amber` |

Dynamic Type: let list rows and body text scale; keep the big number fixed.
Cap the full-screen states at `.xxLarge`.

## Navigation

One `NavigationStack` with Pull (ready) as its root. No tabs and no
vertical paging: the Digital Crown belongs to the bean on the ready screen.

- Toolbar, top leading: **Settings** (the gear). Machine settings and
  Clean are inside it, Clean as the Cleaning row, the way the hub's
  system center has it.
- Tap the bean name: the bean list. Tap the target: the Target screen.
- The running shot, done, flush and the cleaning screens take over the
  whole screen, from anywhere in the app, as on the phone.
- From idle, open **Settings** for **Machine settings**, **Info**, pairing, and
  the local **Show pull curve** toggle. Info shows the installed version, build,
  and available connection state. The finished ShotStopper capture shows weight
  from received samples, with gaps left open. Machine controls are labelled
  **Pull Web cloud** and require a paired Watch and a fresh idle-machine read.
- Toolbar, top trailing: the **mode button**, showing the glyph of the
  mode a tap switches to (the dripper in Pull, the drop in Brew; read as
  "Switch to Brew" / "Switch to Pull"), drawn as paths in set colours (the
  template assets came out as an empty tinted circle on the watch). Its
  glass is lightly washed with the destination's accent: Straw to Brew,
  crema to Pull, at 35 % so the cream outline still reads. A tap toggles;
  it mirrors the phone. It hides with the bar while a shot or brew is on
  screen (README.md "Modes").
- Toolbar, top leading: **Settings** (the gear) on plain system glass,
  not the app's mocha tint (`Palette.watchControl`), which the rest of
  the watch keeps.
- Wrist down (Always On), both toolbar buttons go grey alike: the gear
  and the mode glyph in Muted, the mode button's wash gone.
- The ready screen's status row sits below the toolbar's buttons, never
  in the clock's row (see "Ready layout").
- No launch animation. A watch app is opened for seconds at a time, and
  2.8 s of logo would be most of that.

## Ready layout

Pull's and Brew's ready screens share one layout (`WatchReadyLayout`:
`WatchReadyHeader`, `WatchReadyCarousel`, `WatchReadyCard`, and
`PullReadyStatus`), so the mode button swaps only what has to change: the
status, the bean name, the origin, the big grams, the line under them and
the dots sit at the same y in both modes, dimmed or not. Pull moved down
to where Brew sat, which gives the status more air above the name.

From the top:

- **Toolbar clearance**: the clock and the two buttons. Nothing of the
  screen shares their row.
- **Status slot**, reserved whether anything shows: one row of issue
  icons, then one line of `caption2` text in amber: the same row in both
  modes (`PullReadyIssueRow`; README.md "Ready issues"), Pull with the
  ShotStopper, scale, server and tank, Brew with the scale and server. The
  label shows for 3 s when issues arrive or the row is tapped. The text may shrink to
  70 % and uses the width less 12 pt a side. Its coming and going never
  moves the card.
- **Card**, centred between the status and the action line: the name
  (`headline` medium) and origin (`caption2`, Muted), each one line,
  reserved; the grams (the target in Pull, the dose in Brew), 132 pt wide;
  one line under them (Pull's "ShotStopper at 36 g" or "Ready", Brew's
  "250 g water · 1:16.7"), reserved.
- **Dots**, then the action line (hold label or context) at the bottom,
  20 pt. It is also where heating shows: Pull's "Heating 47 → 93 °C"
  with the machine icon in Crema while the Micra heats, Brew's
  "Heating 64 → 93 °C" with the kettle icon (14 pt tall, as Pull's) in
  Straw while the chosen smart kettle heats ("Heating" alone when a value
  is missing). Both block the start the same way. The status slot above
  is for issue icons only.

Sizes by screen height, so the 40 mm watch shows the whole screen instead
of pushing the status under the clock and the action line off the bottom:

| Screen | Clearance | Icons | Status | Grams box | Grams | Line | Dot gap |
|---|---|---|---|---|---|---|---|
| ≥ 240 pt (45, 46, 49 mm) | 30 | 15 | 30 | 66 | 50 pt | 14 | 10 |
| 215–239 pt (41, 42, 44 mm) | 27 | 14 | 28 | 54 | 44 pt | 13 | 8 |
| < 215 pt (40 mm) | 24 | 13 | 26 | 44 | 38 pt | 12 | 6 |

Pull's standby screen keeps the same header; its temperature is 4 pt
under the grams.

To check, `-BrewSnapshot ready` (Brew) and `-BrewSnapshot ready
-BrewSnapshotVariant pull` (Pull; La Palma has a 36 g target), with
`-BrewSnapshotDimmed` for the wrist down, at the same size: the rows
must match pixel for pixel.

## Screens

Brew mode's screens follow Pull's on the watch: ready (the bag, the dose
big, "250 g water · 1:16.7"; a tap on the dose opens **Next brew**: Coffee
and Water on the Crown, 0.1 g and 1 g per detent, Temperature on the Crown
too, Brewer and Recipe to pick or clear, Kettle, and Start on first pour),
armed, running (m:ss, the weight in
Straw, the recipe step wrapping to four lines), done (the time, the
summary, the bean, saved row, the curve replaying, the countdown dripper
back to ready, as on the phone). A brew stopped by hand plays one sound,
`.success`.

**The smart kettle** on Brew's ready screen lives in the action line:

- Heating (water more than 1.5 °C under the target, Pull's rule for the
  Micra; heating without a readable temperature counts): "Heating 64 →
  93 °C" in Straw, and the start waits: hold, arm, double tap and the
  accessibility action. A tap on the line offers Switch off, asked first.
  When it turns ready the hold label comes back with `.success`, as when
  the Micra is ready (screen active, wrist up, ready screen).
- Off: the hold label reads "Kettle is off, hold to heat", like Pull's
  standby "Hold to wake" (state, then what to do; never a "·"). Holding
  heats to the target with the hold's own fill and completion, no
  confirmation; the double tap does the same. A brew can't start or arm
  while it's off. VoiceOver's action is "Heat to 93°", asked first, as
  Pull's wake. A short tap on the line does nothing. Once Heat is sent
  the line says "Heating" at once and the start stays blocked until a
  reading takes over; refused, or still off after 10 s: "Kettle is off,
  hold to heat" again. Any Heat (hold, double tap, VoiceOver, the Kettle
  page, the line's dialog) does this; a Switch off on its way never shows
  "Heating": the line keeps what it showed until the next reading. A hold kept down after heating never becomes a
  brew: a new hold is needed. `KettleText.primary` decides for the hold,
  the double tap and VoiceOver.
- Ready, off the base, offline, other, no reading yet: the hold label,
  and the double tap brews (or arms) as always. To brew without heating,
  lift the kettle or pick another in Next brew (a tap on the dose opens
  it in every state).
- Only a current reading blocks: readings older than 10 s (the poll is
  every 3 s) end the block, so a lost kettle never keeps the start
  waiting. A brew running or armed is never affected. A plain kettle or
  "No kettle": nothing shows and nothing is read.

Next brew's **Temperature** row sets the same temperature as the phone's
(per brewer without a recipe; a recipe's own wins when it is picked):
"93", "92,5" (the half only when there is one) °C, "—" when none is set.
Unset, the page starts at 93 and sets nothing until the value moves.
With a smart kettle chosen, a change goes to it as its target once the
Crown settles (0.7 s after the last detent); it never starts heating,
and a reload never sends. The ready screen's "Heating 64 → 93 °C" and
"Heat to 93°" follow the kettle's new target.

Next brew's **Kettle** page lists "No kettle" and the kettles; with a
smart kettle chosen it also shows its status (the dot, "Heating 64 →
93 °C", "Kettle ready at 93 °C"; off it says just "Kettle off", with
Heat right below) and Heat or Switch off, asked first, so a ready kettle can be switched
off too.

A brew running on the **iPhone** shows on the watch too, "ON IPHONE" over
the time, the weight in Straw and the step (`BrewMirror`, over
WatchConnectivity: a message each second while reachable, the context at
the start, at each step and at the end). It is read only; step changes
buzz. It goes away when the phone ends the brew or stops sending for five
minutes.
During a brew a self-care extended runtime session keeps the app running
with the wrist down, so the scale keeps reporting and the step haptics
play; the start is a wall-clock time and gaps in the readings are counted.

Positions are at 45 mm, from the top of the screen.

### Ready

| Element | Position | Notes |
|---|---|---|
| Status row | under the toolbar | icons and words as on the phone; on a 45 mm screen two words don't fit, so two or more problems use the shared "Connection issues" |
| Tag | 50 | the phone's tags, with the device named from the watch's side: "Picked on this watch", "Picked on your iPhone", "New bag", "Pulled yesterday" |
| Bean name | 66 | |
| Target | centred at 121 | big number + "g"; `Muted` when it won't stop the shot |
| Dial-in line | 152 | "18 g in · grind 2.5", 14 `Muted` |
| Bottom line | 20 above the bottom edge | "Hold to start", breathing; or the one-line states ("Manual: stop with the paddle", "No scale: start with the paddle", "Out of reach: the hub still times shots"); amber refusals for 4 s |
| Bean dots | trailing edge, beside the bean and target | a short vertical column, current 5 pt `Text`, others 3 pt `DotInactive` |

The bag image takes the target's place for 0.8 s when the screen appears or
the bean changes, then morphs (motion as on the phone), at most 96 pt tall.

While the ShotStopper slot is held by the iPhone, the bottom line reads
"Asking your iPhone…" (`Muted`, breathing) until the watch has it or gives
up; see the notes' handover section.

### Hold to start and stop

The hub's hold-anywhere fill ([motion.md](motion.md#hold-fill-the-hub-now-and-the-watch)),
not the iPhone's pill: a 44 pt pill on a 198 pt screen is too small a
target and leaves too little else.

- Ready: hold anywhere outside the toolbar. Taps still work: a release
  before a fifth of the fill is a tap on whatever is under the finger (bean,
  target).
- Running remote shot: hold anywhere to stop, with the brick-red fill. The
  bottom line reads "36 g or hold to stop" (the hub's wording).
- Clean prep and running backflush: the same, start and stop.
- A manual shot armed, no scale, or no ShotStopper: holding does nothing, as
  on the hub; the bottom line says why.

### Running shot

Full screen. Small caps source on top only when the paddle didn't start it
("From your iPhone", "From the hub", "From this watch"; see the strings note
below). The clock at the big size, centred. The bean under it, 14 `Muted`.
Bottom line:

- Paddle shot: always the hub's cold path, the mini paddle (14 pt) + "Keep
  the paddle left", turning green with the swing at the latch, then the drop
  + "Stopping at 36 g". The big warm paddle doesn't fit with a legible clock.
- Remote shot: drop + "36 g or hold to stop".
- No scale or manual: drop + "Timing" / "Manual: stop with the paddle".

No live curve on the watch.

### Done

| Element | Without the curve | With the curve |
|---|---|---|
| Time | lifts 25 pt | lifts 47 pt |
| Details "36.2 g, Kiamba Ridge" (15 `Muted`, truncates the bean) | 8 below centre | 22 pt higher |
| Saved row (14 pt check, 14 pt text) and sub line (12 `Dim`) | under the details | 22 pt higher |
| Pull curve strip, 166 × 36 | | 10 under the saved block |
| Countdown drop, 14 × 16 | 8 above the bottom edge | same |

The pull curve: weight `Crema` 1.5 pt, flow `Muted` 1 pt, a 4 pt head dot,
the same rules for when it shows ([components.md](components.md#pull-curve-done-screen)).

No rating on the watch's done screen (dropped 11 Dec 2026): the coffee
hasn't been tasted yet when it shows. Rate the shot later on the phone.
When the drop is empty the screen goes back to ready, wrist down or not,
as on the hub. Saved-line strings are the phone's, with "this watch" for
"this phone".

### Target

The big number with − and + (32 pt round buttons, 1.5 `Hairline` border);
the Crown changes it by 1 g per detent. "Manual next shot" as a toggle row
under it. Done saves to the bean, as on the phone.

### Bean list

A plain list: thumbnail 32 pt, name 15 medium, "17 days off roast" 13 `Dim`,
target on the right. New bags first, then pulled. A tap picks it (muted
check, green when the server stored it), then back to ready with the bag
morph.

### Machine

A list of tiles in the hub's Machine-page style (`Card` fill, `CardBorder`
edge, 16 pt corners), under a status line:

| Row | Control | Values |
|---|---|---|
| Status line | text | "Heating 47 → 93 °C" (`Crema`), "Ready" (`Green`), "In standby" (`Muted`), "Looking for the Micra" (`Muted`), and the hub's link lines ("Not set up: the server has no token", "The Micra did not take the token", "In pairing mode: switch it off and on") |
| Power, Steam | two half-width tiles side by side, tap to switch | icon + name, state under it ("On", "Standby"; "On · level 2", "Off"); `Crema` icon and state when on |
| Coffee | − value + (the Crown when focused) | 80.0–100.0 °C in 0.5 °C steps (`pull-hub/core/src/micra.rs:35-37`); "92.4 °C now" under it, `Muted` |
| Steam level | segments | 1 · 2 · 3 |
| Pre-infusion | segments, then time steppers | Off · Pre-brew · Pre-infuse; see the note below |
| Standby after | − value + | Off, 15, 30, 45, 60, 90, 120 min (`machine.rs:34`) |
| Cleaning | a row to Clean | "Flush and backflush", or "Backflush due" in `Crema` |

How it talks to the Micra (decided by the user, 30 Nov 2026): **Bluetooth
only.** While the Machine screen is open, and never during a shot, the
watch connects briefly (1–2 s) with the Micra's token from pull-web, reads,
and lets go, as the hub does. Changes are sent 1 s after the last tap or
Crown detent, so a run of changes is one command (`machine.rs:9-10`). The
screen shows what it read, with its age in `Dim` ("read 1 min ago"). Out of
reach: the status line reads "Looking for the Micra", the last values stay
at 0.6 opacity, and the controls are disabled. No amber: a machine that's
off or far away is not a problem with the next shot. The iPhone and iPad add
a link to pull-web's machine page in that state ("Away from the machine? Use
PULL on the web"); the watch has no browser, so it shows only the status
line. The same Bluetooth-only rule holds on the iPhone and the iPad (the
user, 30 Nov 2026).

What ships today (Dec 2026) is the Pull Web cloud version of this screen
(Settings → Machine settings → the machine): Coffee target with − value +
and Apply, then **Machine** and **Steam boiler** as the watch's `Toggle`
(the line under Machine says what it reported: Standby, Ready, Heating) and
**Steam level** as a `Picker` (Level 1 · 2 · 3). The same rules as the
iPhone: a switch shows the state the machine confirmed, a change asks
first ("Change Linea Micra?"), the switch is disabled with "Switching on…"
and a spinner under its label while the command is on its way, and moves
only on the machine's answer; a failure clears the reading and says "The
machine did not confirm the change. Read again before retrying." Changes
need a paired watch and a fresh read of the idle machine, as before.
Debug: `-BrewSnapshot machine -PullDebugOrigin <stand-in>` opens it on the
first machine (`-WatchMachineSnapshotSend` sends the power change as if
confirmed).

Pre-infusion: the hub changes it through the server, not over Bluetooth
(`machine.rs:7-8`, `PreChange`), because the Micra's Bluetooth commands
don't cover it. Under a Bluetooth-only rule the watch can't change it. Until
that is decided, show the row read-only (from the last read) or leave it
out; see the README.

### Clean

Reached from Machine → Cleaning.

- **List:** Flush, Backflush, Detergent backflush, with the hub's one-line
  descriptions, or "Due · 22 shots since the last" (`Crema`) / "In 38 shots"
  (`Muted`).
- **Prep:** the blind basket drawing (64 pt), one sentence, the duration in
  `Dim`, and "Hold to start" as the breathing bottom line. Hold anywhere.
- **Running:** small caps title, the cycle drops (12 pt, 6 apart; eight fit
  on 41 mm), the seconds left as the big number, "Water on" / "Pause", bottom
  line "Hold to stop" (red fill), or "Flushing" for a flush.
- **Done:** green check (40 pt), title, next step (14 `Muted`, up to three
  lines), countdown drop; after the detergent run, "Hold to backflush with
  water" as the bottom line, and the 6× countdown that pauses while held.

### Flush

"Flush" (small caps) and "Not logged" (`Dim`), 1.6 s, as everywhere.

### Strings on the watch

The phone's strings, with the device named from the watch's side: "From
this watch" for its own starts, "From your iPhone" for the phone's, "Saved
on this watch" when it queued the record. Which device saves a watch-started
shot follows the "Saving" rule (whoever starts it); whether the watch can
upload by itself or hands it to the iPhone is in the notes.

## Digital Crown

| Screen | The Crown does | Detent |
|---|---|---|
| Ready (Pull and Brew) | steps through the beans, one per detent, each showing its bag; 0.8 s after it rests the bag morphs into the numbers (Pull sends the pick then) | one bean |
| Brew's Next brew, Coffee, Water or Temperature | the value; a finger dragged up or down on the number moves it too (8 pt a step, a click each, the same limits) | 0.1 g coffee, 1 g water, 0.5 °C (60–100 °C) |
| Target | target weight | 1 g |
| Done | nothing | |
| Machine, Coffee focused | coffee temperature | 0.5 °C |
| Machine, Standby focused | standby time | one choice |
| Lists (bean list, Machine, Clean) | scrolls | system |
| Running shot, cleaning run | nothing | |

The Crown never starts, stops or confirms anything. Use
`.digitalCrownRotation(_:from:through:by:sensitivity:isContinuous:isHapticFeedbackEnabled:)`
with `isHapticFeedbackEnabled: true`: the system's detent clicks are the
haptic for every step, so the app adds none of its own.

On the ready screen the card (tag, name, target or bag, dial-in line) slides
with the hub's carousel motion, turned vertical: out 180 ms (ease-in, with
CSS-ease opacity), in 340 ms (standard), 20 pt. The hub's rubber band at the
ends (0.25× and an overshoot spring back, 450 ms) becomes the system's end
bounce of the Crown.

## Motion on the watch

Durations, delays and curves are the hub's and the phone's. Distances scale
from the hub prototype (240 × 292) by the watch's height, 0.83 at 45 mm:

| Distance | Hub (proto px) | Watch 45 mm (pt) |
|---|---|---|
| Rise | 6 | 5 |
| Done time lift | 30 (56 with the curve) | 25 (47) |
| Texts up for the curve | 26 | 22 |
| Bean card slide | 44 | 20 (vertical; the full 37 pt would leave the screen) |
| Toast drop-in | 6 | 5 |

Everything else in [motion.md](motion.md) applies unchanged: the bag morph,
the status row's announce and fold, the countdown, the cycle drops, the
paddle swing on the mini paddle, the check draw.

**Reduce Motion:** as on the phone. Rises and lifts become fades, breathing
stops at full opacity, the bean card cross-fades instead of sliding, the
pull curve appears whole. The hold fill and the countdown stay: they are
feedback and a timer.

## Complications

WidgetKit accessory families. They show the next shot, not the last one:
what you'd want to know glancing at the wrist on the way to the machine.

| Family | Content |
|---|---|
| `accessoryCircular` | the drop (outline) with the target "36" inside, unit omitted |
| `accessoryRectangular` | bean name (medium), "36 g · grind 2.5", and a third line with the last shot "28.6 s · 07:42" in `Muted` |
| `accessoryInline` | "Kiamba Ridge · 36 g" |
| `accessoryCorner` | the drop, with "36 g" as the curved label |

While a problem stands (ShotStopper, scale or server), the rectangular and
circular families add the problem's icon. On tinted and monochrome faces
colours disappear, so meaning comes from shape: the problem icon's own
shape, the check's shape for "Saved". Mark the drop and problem icons
`.widgetAccentable()`; never encode a state in colour alone.

Complications update on the timeline the iPhone or the server gives them
(a new pick, a new shot). They never show a running shot: that's the Smart
Stack's job.

## Smart Stack

Since watchOS 11 the iPhone's Live Activity appears in the watch's Smart
Stack by itself. Give the Live Activity a small layout for it with
`.supplementalActivityFamilies([.small])` and read
`@Environment(\.activityFamily)`:

- Content as the compact Dynamic Island: the drop (static), the bean, line 2
  ("Stopping at 36 g", green "Move the paddle back", "2 of 5 · water on"),
  the seconds on the right with the system timer text.
- Dark colours, as on the island.
- A tap opens the watch app if it's installed (it then shows the run), the
  iPhone's otherwise.

When the watch app itself started the run, the watch app is frontmost and
the Smart Stack entry is redundant but harmless. A relevance widget for the
Smart Stack outside of runs (the next bean, a backflush due) is left for
later: the complication already says it.

## Haptics

See [haptics.md](haptics.md#watchos).
