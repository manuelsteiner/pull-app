# PULL for iPhone, iPad and Apple Watch: design guide

How to build the companion apps in SwiftUI so they look, move and feel like
the hub: the iOS app with its Live Activity and Dynamic Island, the iPad
layout, and the watchOS app with its complications. It is design only: no
Xcode project, and Swift appears only in short snippets.

| File | What it settles |
|---|---|
| [tokens.md](tokens.md) | Every colour, dark and light, with asset names and what each one may mean |
| [type.md](type.md) | SF Pro in two weights, the phone's type scale, tabular numbers, units on the baseline, small caps tags |
| [motion.md](motion.md) | Every animation with duration, delay, curve, meaning and firmware source |
| [components.md](components.md) | The drop, hold pill, bottom slot, status row, rating and cycle drops, sheets, lists, Live Activity and island |
| [haptics.md](haptics.md) | Which haptic for which event on the iPhone and the watch, and the no-sound rule |
| [watchos.md](watchos.md) | The watch: sizes, Always-On, SF Compact, every screen, the Digital Crown, the hold fill, machine controls, complications and the Smart Stack |
| [ipados.md](ipados.md) | The iPad: size classes and columns, popovers, shot detail with room, pointer and keyboard |

The iPhone is the base. The watch and iPad files only say what changes.
They were agreed with the mockup thread that draws
`pull-watch-prototype.html` and `pull-ipad-prototype.html` (30 Nov 2026).
Sources, read only: `pull-hub/design/pull-design-spec.md` (the design
language), `pull-hub/ui/src/screens/*.rs` (the firmware, source of truth for
motion), `pull-hub/design/pull-hub-prototype.html` and `design/mockups/`, and
in this repo `pull-app-prototype.html` (the clickable phone mockup), the watch
and iPad mockups, and `pull-app-notes.md` (screens, Bluetooth limits, what
is left out, open questions).

## The short version

- Pure black, warm text, and three accents that each mean one thing: crema
  is a run in progress (straw in Brew mode), green is confirmed by the
  other side, amber is a problem. No colour without its meaning.
- One family, two weights, one big tabular number per screen with a muted
  unit on its baseline.
- Every animation means something. When everything is fine, the status row
  is empty and nothing moves except the breathing hint.
- Hold to start, never tap: the pill on the iPhone and iPad (the drop draws
  itself while you hold), the hub's hold-anywhere fill on the watch.
- Haptics for events you'd want to feel with your eyes on the cup; sound
  only for a finished shot or brew (the hub's save sound, silent switch
  respected) and, if turned on, brew steps.

## Modes

Two modes, one brand: **Pull** is espresso (the ShotStopper, the hub, the
machine), **Brew** is every other method (pour over, AeroPress, immersion,
moka…), with the phone or watch talking to a Bookoo Themis scale itself.
The brand stays PULL; the mode is a word on a switch, not a second app.

- **Switch.** On the iPhone and in the iPad's Pull column a Pull | Brew
  segmented control sits above the ready screen, in the parent container
  (`PullModeContainer`), not inside either screen. It fades out and stops
  taking touches while either mode runs or shows its result, so a run is
  never left by accident, and it remembers the last mode. On the watch the
  top-trailing toolbar button shows the glyph of the mode it switches to
  (the dripper in Pull, the drop in Brew), on glass lightly washed with
  that mode's accent (Straw to Brew, crema to Pull); the gear stays top
  leading on plain glass. A tap toggles. The Crown and swipes keep changing beans. The two
  devices mirror each other's mode (the later change wins), but a running
  brew or shot keeps its own mode on screen.
- **Same layout.** Both ready screens share one layout, so switching swaps
  only what has to change: the status, the bean's name and origin, the
  big grams (Pull's target, Brew's dose), the lines under them and the
  dots sit at the same y with the same type. Every row has a fixed,
  reserved height, so a status that fades or a line that comes and goes
  never moves the card. On the phone and iPad that is `PhoneReadyLayout`
  and `PhoneReadyCard`: the status in a 32 pt slot (icons, then the text
  line, where Brew's problem also sits), two 14 pt lines under the grams,
  a 30 pt row under the dots (Brew's chips, Pull's "Ready"), and the hold
  pill with the 22 pt line under it reserved in Pull too. On the watch see
  watchos.md "Ready layout".
- **Ready bag.** Both modes run one bag mechanism (`PullReadyBag`): while
  the carousel moves (the Crown, a swipe, the page settling 150 ms after
  it) each bean shows its bag's art in the big number's box; 0.8 s after
  it rests the bag morphs into the numbers (0.4 s, the hub's ease). A tap
  on the bag shows the numbers at once. The slot (`PullReadyTargetSlot`)
  has a fixed height, so the rows stay put in both modes during the morph.
  Pull's numbers are the target (a tap toggles manual), Brew's the dose (a
  tap opens Next brew).
- **Ready issues.** Both modes feed one status row (`PullReadyIssueRow`,
  `PullReadyIssues`): the icons in a fixed order (ShotStopper, scale,
  server, no water), each pulsing for 3 s when it appears, the label
  under them (one issue by name, "No water" above the rest, else
  "Connection issues") shown for 3 s when issues arrive or the row is
  tapped ("No water" stays), the hub's amber, the problem and resolved
  cues. Pull reports the ShotStopper, its scale, the server and the tank;
  Brew the scale (in the ShotStopper's place) and the server. The server
  check is the same in both: the machines list at once, then every 10 s
  while the screen is up and awake; offline means no network, no answer or
  a 502–504.
- **Pickers.** Brewer and recipe list the same on every device:
  "No recipe" first (the brewer has no "None"), then the live ones in the
  server's order (brewers by name, recipes by method, then name), then
  the picked one when it is archived (`brewChoices`). The phone's chip
  menus keep that order when they open upwards (`menuOrder(.fixed)`).
- **Hold fill.** Crema at 30 % (watch, full screen) and 22 % (pill) in
  Pull; Brew's lighter Straw at 26 % and 19 %, so the text on the filled
  hold keeps Pull's contrast (text on the fill: watch 10.75 Pull, 9.81 →
  11.02 Brew; phone dark 13.06, 12.30 → 13.28; phone light 12.04, 11.80 →
  12.25; muted text 3.49, 3.18 → 3.57 on the watch).
- **Glyph.** Pull is the drop. Brew is a dripper drawn like it, with a
  filled drop beneath: outline `M10 12 H54 L40 40 H24 Z`, drop
  `M32 47 C32 47 25.5 55.5 25.5 60 a6.5 6.5 0 0 0 13 0 C38.5 55.5 32 47
  32 47 Z`, on the drop's 64 × 72 box, stroked at 4.4 like the tab drop.
  `BrewTabMark` is the tab's outline; `BrewTabMarkFill` the selected tab,
  as the drop and the other tabs fill when selected: the dripper filled
  (the outline path filled and stroked at 4.4, so its edge matches) over a
  slightly larger drop (`M32 45.6 … a7.6 7.6`), with the gap kept. In the
  app it is `BrewGlyph`, the drop in Straw. The watch shows the glyph only
  as the mode button's destination, never as a selected/unselected pair.
- **Accent.** Straw replaces crema for "running" in Brew (tokens.md).
- **Carousel.** Brew shows filter, omni and untyped bags; Pull espresso,
  omni and untyped. Brew counts a bag as opened by its brews and starts at
  the bag brewed last; the order is the same outward-from-the-middle rule.
- **Ready.** The bag, the dose big (a tap edits it: a sheet on the phone
  where coffee, water and temperature take the decimal pad or a stepper,
  each row "label · value unit · stepper" on one line, or, when any of the
  three doesn't fit (narrow sheet, larger text), all three with the label
  above the value and stepper; Grind is a labelled field, Ratio a read-only
  value, Start on first pour a toggle, the same setting as the chip;
  on the watch a Next brew menu with dose and water on the Crown, brewer,
  recipe and Start on first pour), water and ratio under it, grind and
  temperature; on the phone a brewer chip, a recipe chip and a "First
  pour" chip (Straw outline when on). While the chosen smart kettle
  heats (more than 1.5 °C under its target), the hold pill's slot shows
  "Heating 64 → 93 °C" in Straw with the kettle icon, as Pull's while the
  Micra heats, and the start waits (a tap offers Switch off, asked
  first; ready brings the hold back with Pull's ready haptic). Off, the
  pill reads "Kettle is off, hold to heat" with the kettle icon, like
  Pull's "Hold to wake": the hold heats (no confirmation; VoiceOver's
  "Heat to 93°" asks first), and a brew can't start until it's lifted,
  another kettle is picked, or it has heated. Right after the hold the
  slot says "Heating" until a reading takes over (refused, or still off
  after 10 s: the pill again). Otherwise the line under the pill shows
  the kettle when nothing more important does (no pairing, a message):
  "Kettle ready at 93 °C", "Kettle off the base", "Kettle offline"; a
  tap (44 pt, reaching below the line) on the ready line asks to switch
  off. The rows
  are Pull's: showing or hiding the kettle never moves the card. The
  watch: watchos.md "Ready". "Hold to brew" resets the scale's
  timer to 0:00, then tares and starts it; with "Start on first pour" on
  it says "Hold to arm": reset, tare, and the clock starts when the weight
  passes 2 g and still rises. Without a scale the brew is a clock ("No
  scale: time only"). Coffee, water and temperature come from the recipe
  every time a brew is prepared (after a brew, a new bag, brewer or
  recipe); without a recipe from what was last set in Next brew for that
  brewer on this device, else 15 g and 250 g. A brew's measured water,
  dose or time never becomes the next target; the carry-over gives the
  brewer, grind, prep and recipe only. On the watch's Next brew the coffee
  (Straw) and the water (text colour) take the Crown or a finger dragged
  up or down on the number, in the Crown's steps and limits.
- **Running.** The time big (m:ss, a timer: it never shows tenths), the
  weight smaller under it in Straw with the water target, the ratio so
  far, the recipe step due now and the next one with its time (bigger on
  the phone and iPad, wrapping on the watch). A tap on the clock marks
  bloom, first drip, press or drawdown. The live curve (weight and flow)
  sits where the done strip will be. A lost scale shows in amber while it
  reconnects. Hold to stop. The screen stays awake. A brew running on the
  iPhone is mirrored on the watch.
- **Done.** The time big (truncated like the scale's display), "250 g
  water · 15.0 g in · 1:16.7" with the bean on its own line, the saved row
  as for shots, the curve replaying (weight and flow), and the countdown
  dripper back to ready after the shot's timeout unless touched. At 4.7 s
  the time turns into the difference from the last brew with the same bag,
  brewer and recipe (no recipe matches only no recipe; dose and water
  don't matter), as a shot's does: it fades out over 0.15 s and the
  difference rises in over 0.3 s, Muted, "+16 s" or "−14 s", "+1:16" from
  a minute. Both times are truncated like the clocks, so 3:22.9 and 3:22.0
  are the same and show only the time, as does no comparable brew. No rating
  or note (later, on the record). With a scale and no pour: Discard | Save.
  The finished shot puts its bean on its own line too.
- **Brews tab.** Shots became Brews: one list with All · Pull · Brew. Shot
  rows keep the drop; brew rows get the dripper and read `3:22 · 250 g ·
  1:16.7`.

## Settings, forms and controls

- **Paper and cards.** Every Form and List in Settings, its sub-pages,
  editors and sheets (Next brew included) sits on `Background` with its
  rows on `Card`, as Pull Web's beige page and cream cards: `PullForm { … }`
  (or `.pullForm()` on a List plus `.pullRows()` on its rows). The system's
  grouped greys never show, in light or dark. Beans and Brews keep
  `pullList()`. The watch stays black.
- **On/off is a switch.** A binary setting is a `Toggle`: the label says
  what it controls, the switch shows the state, no "On"/"Off" text next to
  it and no separate "Switch on" button. A few exclusive choices are a
  segmented `Picker` (Steam level 1 · 2 · 3, Count from Power on · Last
  brew, Count by Shots · Days, a prep tool's Espresso · Filter · Both),
  laid out like a switch row (`PullSegmentedRow`): label leading, the
  control trailing at its natural width (at least 150 pt), so it never
  stretches across an iPad row. When the two don't fit on one line, and
  always at accessibility text sizes, the control goes under the label.
  Actions stay buttons (Read again, Request cloud backflush, Add wake-up
  schedule, Pull, Flush).
- **Switches that reach a device** (Machine, Steam boiler, Plumb-in, Smart
  standby, Early start; the steam level too) show what the machine last
  confirmed, never the tap. A tap that needs a confirmation (Machine,
  Plumb-in) asks first and the switch stays put; the confirmation is
  attached to that control, so its popover (iPad, and iPhone on iOS 26+)
  points at the switch that was tapped (a button's at the button); while the command is on
  its way the switch is disabled and a line under the label says
  "Switching on…" with a small spinner; the switch moves only when the
  answer says so. A refusal leaves it where it was and shows the error at
  the top of the page, as before.
- **Machine, not Power.** "Off" is standby on the Micra, so the switch is
  labelled Machine and the line under it says what it does: Standby,
  Heating · ready around 07:42, Ready ("Last reported: …" from an old read).
  That line comes from the coffee boiler's report, so the boiler has no
  status row of its own; in standby it adds the boiler's state only when it
  says more than standby ("Standby · coffee boiler: No water"). The API
  gives the boiler's target, not its temperature: that is Coffee target.
- **Steam.** The machine keeps the steam level while the boiler is off and
  takes the two as separate commands (Pull Web too: an Off/On choice and a
  Level choice), so the boiler is a switch and the level a segmented
  control under it, not one Off · 1 · 2 · 3 control.
- **Read-only states** stay text (the Micra's Bluetooth readings, a wake-up
  schedule's "Disabled"). Automatic updates, which Pull Web can't change,
  is a disabled switch with "Set in the La Marzocco app" under it.

## Where the phone differs from the hub

On purpose, each for a reason:

1. **Rating restarts the countdown.** On the hub a bean swipe on the done
   screen restarts the countdown drop. The phone has no bean swipe there;
   it has the rating, so each rating tap restarts it. Opening "Grind, dose,
   note" stops it; saving restarts it.
2. **The done check turns green when the server confirms.** The hub knows at
   once whether it saved to the server and draws the check green or muted.
   The phone often learns it later, so the check draws muted ("Saving" for
   a shot this phone started and saves, "The hub saves it" for a hub or
   paddle shot) and turns green with "Saved" when the shot is on the server.
   A rating on a hub-saved shot is held on the phone ("Waits for the hub")
   until the hub's record is there.
3. **A bean picker sheet instead of the carousel.** A list with photos is
   quicker on a phone than paging. The bag morph still plays whenever Pull
   appears or the bean changes.
4. **The screen behind a sheet scales to 0.94.** The hub prototype did this;
   the hub firmware dropped it for speed (`BEHIND_SHRINK = 0`) and only dims.
   iOS sheets do it natively, so the phone keeps it.
5. **"Hold to start" instead of "Move paddle or hold to start".** The phone
   isn't next to the paddle, and the shorter label fits the pill.
6. **Phone-only states and strings.** "Bluetooth is off", "Out of reach: the
   hub still times shots", "Saving", "The hub saves it", "Saved on this
   phone", "Syncs when the hub is back online", "Waits for the hub", "Picked
   on this phone", "From this phone" / "From the hub" on the shot screen, the
   bean under the clock, the rating, the Shots tab with "Started from" and
   "Ended" in shot detail, and the Live Activity.
7. **The hold pill, where the hub now fills the screen.** The hub replaced
   its pill with a hold-anywhere fill (`fill.rs`, 2026-11). The iPhone
   keeps the pill for now (agreed with the mockup thread); the watch uses
   the fill. Whether the iPhone follows later is open.
8. **The pull curve has its own setting on the phone.** The hub's is under
   Settings; the phone has no settings screen, so "Pull curve" is a row in
   Info, not synced with the hub's.
9. **Launch, not wake and sleep.** A cold launch plays the hub's wake
   animation, without a bottom line. There is no sleep animation: iOS
   suspends the app.
10. **A remote shot's clock counts from the hold**, as on the hub; a paddle
   shot's counts from FF12 status 1, so it can trail the hub by a few tenths.

Not a difference: the running paddle shot. With the app open at the start
the phone shows the hub's warm shot (big paddle over a small clock, the lever
swing at the latch, the paddle lifting away 1.6 s later); opened during a
paddle shot it shows the hub's cold shot (full clock, mini paddle in the
line), just as the hub does when awake or woken by the reed switch.

Everything else follows the hub. Where the hub has a string, the phone uses
it.

The watch and the iPad differ from the iPhone in their own files; the
biggest ones: the watch has no history, no Info and no launch animation,
always uses the cold-shot label, rates with the Crown and has machine
controls; the iPad shows Pull and Shots side by side and uses popovers.

## Depends on open questions

The guide doesn't decide these (see `pull-app-notes.md`, "Open questions"):

- Q1's rest: right after a pick changes, how the phone (or the watch) knows
  the hub has written the new target before a "Hold to start" uses it.
- Q7, Live Activity reliability: when the card, and with it the watch's
  Smart Stack entry, exists at all.
- Q10, whether the phone is ever the only screen: how much weight the
  running-shot screen deserves next to Shots. A paddle shot while the hub is
  unplugged is lost (notes, "Saving"); what the done screen's saved row says
  then is not designed yet (the mockup shows "Saved on the hub").
- The watch's Bluetooth: whether it keeps its ShotStopper connection with
  the wrist down, and the handover with the iPhone ("Asking your
  iPhone…"). The notes' watchOS section; the guide only draws the states.
- Pre-infusion under the Bluetooth-only machine rule (see below).

Settled since the first version of this guide: Q1 (the hub owns the target,
from the shared pick), Q2 to Q4 (notes, "Saving": one writer per shot,
either side may stop, nobody records who), Q6 (the pick syncs both ways)
and Q9 (whole drops, 1 to 5).

## Inconsistencies

Found between the spec, the hub prototype, the firmware and the phone
mockup. Where it matters, the guide follows the firmware.

**Strings**

- The ShotStopper's status word: the spec and firmware say "Stopper not
  found" (`status.rs:169`); the phone notes and mockup say "ShotStopper not
  in reach". The guide uses the hub's.
- Refusals: the firmware says "The Stopper is busy, try again" and "No
  answer from the Stopper" (`ready.rs:42-47`); the mockup says "ShotStopper"
  in both. The firmware also has three the mockup lacks: "Manual is on:
  start with the paddle", "The Stopper refused to start", "No water: is the
  machine on?". The guide uses all seven in the hub's wording.
- The saved line offline: firmware "Saved on hub" (`done.rs:280`), notes and
  mockup "Saved on the hub". The guide uses the hub's.
- The done details: hub "36.2 g, Gatomboya" with a comma (and the mockup's
  done screen too); the notes write "36.2 g · bean". The guide keeps the
  comma on the done screen and uses " · " only in the Live Activity and
  lists, as the mockup does.

**Timings**

- Bag morph: the notes say the bag shows for 0.9 s; firmware and spec say
  0.8 s, then a 0.4 s morph (`ready.rs:21-22`).
- Hold pill curve: the spec only says "ease-out", which elsewhere means
  `cubic-bezier(.2, .8, .2, 1)`. The firmware and both mockups use cubic out,
  `1 − (1 − t)³` (`hold.rs:27-29`). The hold pill's label changes colour
  instantly in the firmware, over 200 ms in the phone mockup.
- Rises: the spec gives no curve; the firmware uses CSS `ease`
  (`common.rs:25-31`), not the standard ease-out. Durations vary (400 to
  800 ms), not only the spec's 600.
- Toast: the spec says about 2.5 s; the firmware holds it 2.6 s, then 0.5 s
  out (`status.rs:153, 251-263`).
- Cold shot clock: the spec says it appears after about 0.4 s; the firmware
  fades it in over 300 ms after 380 ms (`shot.rs:276`).
- The done countdown in the hub prototype still fades the screen to black
  and sleeps (`pull-hub-prototype.html:253-256`); the spec and firmware go
  back to ready instead (`done.rs:218-219`).
- The ready hint's breathing: the spec gives 2.6 s; the firmware shifts it
  half a period so it starts at full opacity after the slot morph
  (`ready.rs:309-311`); the phone mockup starts it after 0.42 s.
- The target's colour change (auto-stop on or off) is instant in the
  firmware and a 300 ms transition in the phone mockup.

**Drawing and sizes**

- Empty cycle drops use the inactive page-dot colour `#3A3936` in the
  firmware (`clean.rs:81`); the spec lists no colour for them.
- The cleaning done check: the firmware draws its dash from 40
  (`clean.rs:288-289`, the path is about 40 long) with the standard curve;
  the mockup uses 44, which adds a short pause before it starts. The shot
  done check uses CSS `ease` instead (`done.rs:450`). Check stroke 1.5 on
  the hub, 1.6 in the phone mockup.
- Rise distance: the mockup scales the done lift to the phone (30 → 51) but
  keeps rises at 6 px. The guide scales both (rises become 10 pt).
- The warm shot's paddle group uses 2× the hub prototype (paddle 180 × 160,
  clock offset 108, lift 20), not the 1.7 of the text scale. The guide keeps
  the mockup's values.
- The status row and toast sit at different heights in the phone mockup
  (row under the nav buttons, toast between them); on the hub the toast
  takes the row's place. The guide follows the hub.
- Sheets: the notes say the screen behind scales "like the hub's system
  center"; the hub firmware doesn't scale it (`BEHIND_SHRINK = 0`,
  `ui/src/lib.rs:609`) and dims it by 80 % (`lib.rs:461`), where the mockup
  dims to 42 % opacity.

**New with the pull curve, the hold fill, the watch and the iPad (30 Nov)**

- The hold fill: the spec's text says the disc's colour is 42 % into the
  background with two soft rings ahead of its edge; the firmware uses 30 %
  and no rings (`fill.rs:29-33`, the rings dropped for speed). The guide
  follows the firmware.
- The hub's remote-shot line is now "36 g or hold to stop" (spec); the
  iPhone still says "Stopping at 36 g" and "Hold to stop" on its pill. The
  watch uses the hub's.
- The pull curve on the iPhone done screen: the notes said "No curve on the
  done screen" until 30 Nov; the user wants it on iOS too, and the mockup
  thread is changing the notes to point here.
- The phone's done curve uses the shot detail's strokes (weight 2, flow
  1.5) rather than the hub's 1.5 / 1 scaled; the shot detail draws weight in
  `Text`, the done strip in `Crema` (the run replaying, as on the hub).
- Machine controls on the watch and iPad are Bluetooth only (the user, 30
  Nov), but the hub changes pre-infusion through the server, not over
  Bluetooth (`machine.rs:7-8`), because the Micra's Bluetooth commands don't
  cover it. Either pre-infusion is read-only on the watch and iPad, or it
  is the one setting that goes through pull-web. Not decided.
- iPad run and done: the two threads' messages crossed on whether they take
  the Pull column or the whole window. The last word was the Pull column
  (ipados.md); check `pull-ipad-prototype.html` against it.
- The mockup thread first proposed a 46 mm watch base with a 58 pt clock, a
  pill on the watch with a "1.0 s" hold, and an iPad layout with the run
  taking the whole window; both threads settled on the values in
  watchos.md and ipados.md.
- `done.rs` has moved since the first guide; its references are updated to
  pull-hub `74ef7e5`. The other firmware references are at `a3bf247` and
  some have shifted (motion.md says which).

**Can't be built as drawn**

- The Live Activity and Dynamic Island show a breathing drop and tenths of a
  second in the mockup. WidgetKit doesn't run repeating animations, and the
  system timer text may not show tenths. The guide draws the drop static and
  leaves the tenths to a device test.
- Native sheets scale the screen behind only at the large detent. The guide
  accepts dimming alone for the short sheets (Target, Clean, Info).
