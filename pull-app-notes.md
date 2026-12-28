# PULL for iPhone: screens, flows, open questions

Design only. The mockup is `pull-app-prototype.html` (open it in a browser; the
controls on the right drive the machine, the conditions and the jumps). It
follows `pull-hub/design/pull-design-spec.md`: same tokens (dark and light),
one family in two weights with tabular numbers, units on the baseline, amber
for problems only, green for "confirmed", crema for a running shot. Motion
uses the firmware's values (`pull-hub/ui/src/screens/*.rs`), not only the
older prototype: the hold pill (`hold.rs`), the countdown drop (`done.rs`),
the bag morph and slot morph (`ready.rs`), the cycle drops and the clean done
screen (`clean.rs`), the wake (`wake.rs`), and the status row (`status.rs`).
Only sizes are scaled to the phone.

## Native app testing

Both Xcode configurations use normal pairing and the live Pull screens.
The HTML prototypes are separate design references.

## Screens

Two tabs, **Pull** and **Shots**. Everything else is a sheet over them. When a
sheet opens, the screen behind scales to .94 and dims, like the hub's system
center (which is also what iOS sheets do).

0. **Launch.** The hub's wake animation on a cold launch: the drop outline
   draws in (1.4 s), the crema curve follows from 0.8 s, "PULL" rises at 1 s,
   then it cross-fades to ready at 2.8 s. The ready screen then plays the bag
   morph, and any existing problems announce once more, as on every hub wake.
   The iOS launch screen is just the background colour (it has to be static),
   so the outline draws in from nothing with no flash. BLE and the server
   connect while it plays. A tap skips it. Launching while a shot runs goes
   straight to the clock with no animation, like the hub waking on the reed
   switch. Coming back from the background never plays it.
1. **Pull (ready).** The hub's ready screen, bigger. Status row (problems only,
   the same announce-then-fold animation), small caps tag ("Picked on this
   phone", "New bag", "Pulled yesterday"), bean, origin, the target as the big
   number, and under it what to set before the shot: "18 g in · grind 2.5".
   The bag image takes the target's slot for 0.9 s whenever the screen appears
   or the bean changes (the hub's bag morph). Bottom slot: "Hold to start", the
   hub's hold pill (0.7 s, crema sweep, the drop draws its crema curve). The
   slot is shared with the one-line states: "Manual: stop with the paddle",
   "No scale: start with the paddle", "Out of reach: the hub still times
   shots", and the amber refusals for 4 s ("Move the paddle back first", "The
   ShotStopper is busy, try again", "No answer from the ShotStopper").
   Top corners: Clean (group head icon) and Info.
2. **Bean picker** (tap the bean). Sheet "Next bean": new bags first, then
   pulled, most recent first. Row: bag thumbnail, name, roaster, "17 days off
   roast · 5 shots left", target. A tap puts a muted check on the row; it
   turns green when the server has stored the pick, then the sheet closes and
   the ready screen plays the bag morph.
3. **Target** (tap the big number). − / + stepper and the "Manual next shot"
   switch (FF16, one shot only, like tapping the target on the hub). Done
   saves the target to the bean on the server (see question 1).
4. **Running shot.** Takes over from any tab or sheet (like the reed switch on
   the hub). Small caps source on top only when it was not the paddle ("From
   this phone", "From the hub"). Clock counting from FF12 status 1, bean under
   it. Paddle shot with the app open at the start: the hub's warm shot, the
   big paddle over a small clock, "Keep the paddle left"; on status 2 the
   lever swings back and the line turns green "Move the paddle back" (haptic:
   success); 1.6 s later the paddle lifts away, the clock grows to full size
   and the line becomes drop + "Stopping at 36 g". App opened during a paddle
   shot: the hub's cold shot instead (full clock, mini paddle in the line).
   Remote shot: the "Stopping at 36 g" hold pill that turns into "Hold to
   stop". No live weight yet (see "Later": FF1A).
5. **Done.** Time from FF13 (replaces the live clock), lifts; "36.2 g ·
   bean" (yield arrives with status 4); saved line. Whoever started the shot
   saves it (see "Saving" below): a phone start shows muted "Saving", then
   green "Saved"; a hub or paddle start shows muted "The hub saves it", then
   green "Saved" once the hub's record is on the server; offline: "Saved on
   this phone" / "Saved on the hub" + "Syncs when …". Then the one thing only the
   phone does well right after a shot: rate it with five whole drops (tapping
   the current value clears it). "Grind, dose, note" opens the edit sheet. The countdown drop returns
   to ready; any rating restarts it. A rating on a shot the hub saves waits
   on the phone ("Waits for the hub") until the hub's record arrives.
6. **Flush.** A paddle run under 8 s that never latched: "FLUSH, Not logged",
   1.6 s.
7. **Shots** (tab). Large title, grouped by day; row: time, bean, "36.2 g ·
   07:42 · grind 2.5", rating drops if rated (nothing if not).
8. **Shot detail.** Date, time as the big number, "36.1 g out of 36 g", then
   the weight curve (below), bean card (opens the bean's trends), Dose,
   Grind, Ratio, Started from (Paddle, The hub, This phone), Ended
   (ShotStopper, By hand), Rating, Note. "Edit" opens:
9. **Edit shot** sheet: bean (correction, PATCH), grind, dose, rating drops,
   note, filled "Save" pill (the one main action, as on the setup page). A
   green check + "Saved" appears in the nav bar.
10. **Clean** sheet: Flush, Backflush, Backflush with detergent, with the hub's
    descriptions and the crema "Due · last one 9 days ago" line. A row opens
    its prep (blind basket drawing with detergent specks, one sentence, dim
    duration, Back + "Hold to start"). Running: title, one drop per cycle,
    seconds left as the big number, "Water on"/"Pause", "Hold to stop".
    Done: green check, what to do next, countdown drop; after detergent,
    "Hold to backflush with water". Works without the scale.
11. **Live Activity** (lock screen) and **Dynamic Island.** Started when a run
    begins while the app is open. Card: breathing crema drop, bean, "Stopping
    at 36 g" (green "Move the paddle back" at the latch), seconds on the right.
    Done: green check, "36.2 g · bean", "Saved", time. Backflush: "2 of 5 ·
    water on" and the seconds left. Compact island: drop left, seconds right;
    tap expands. The island keeps dark-palette colours in light mode (it is
    always black).
12. **Info** sheet (the hub's Info page): Server, ShotStopper (with its FF19
    update: "build 12", "build 13 at power-on", "downloading 40%", amber dot
    for "Wi-Fi failed"), Scale, Hub (last seen on the server), queued on this
    phone, appearance.
13. **Problems.** Amber marks in the status row, in the hub's order: Stopper
    ("ShotStopper not in reach", or "Bluetooth is off"), scale ("Scale not
    found"; not shown while the Stopper is out of reach, since then it is
    unknown), server ("Server offline"). Effects: no Stopper → target muted, no
    hold pill, Clean greyed out, beans and shots still work. No scale → target
    muted, no hold-to-start, Clean works. Server offline → lists from the cache
    with a dim "last synced 07:41", picks and edits wait; a green "3 shots
    synced" toast when queued shots go up.

Haptics (shown under the controls in the mockup): a tick when a hold starts,
medium impact when it fills, success at the latch and at done, warning on a
refusal, selection on the bean list, the rating and the stepper. Nothing on
screen changes without a haptic reason, and no sound.

## Weight curves (decided 27 Nov 2026)

Every shot has a curve, manual ones too: `GET /api/v1/shots/{id}/curve`
gives `samples [[t_ds, w_dg], …]` (every scale reading, about 10 Hz),
`samples_total` and derived values. The owning device records it from the
ShotStopper (FF1A) and uploads it with the shot. Trends matter more than absolute
values, so the views are, in build order:

1. **Shot detail, "This shot".** Weight (`Text`, 2) over time, flow in g/s
   (`Muted`, 1.5) on its own scale on the right. Flow is a least-squares
   slope over ±1 s of the raw samples, computed on the phone for display
   only (raw stays stored). Dashed `Hairline` markers: "Latch" (paddle
   shots that latched; remote shots are latched from 0) and "Stop" (or
   "Paddle" when stopped by hand). After the stop the weight line turns
   `Dim`: the drip until the final yield (FF14, +3 s). Under it: "First
   drops 6.7 s · flow 2.0 g/s" and, discreet in `Dim`, "277/280 samples" as
   the transmission check (gaps are only counted, not drawn). Dragging
   across the chart (long press on iOS) shows a line and "13.5 s · 10.9 g ·
   2.0 g/s" in place of the legend, with a selection haptic on touch-down.
2. **Shot detail, "Same bean".** A segmented control switches to this shot
   (`Text`) over up to four earlier shots of the same bean (`Dim`), weight
   only (overlaid flow lines are noise). Under it, one row per shot: when,
   time, grind, since grind is what changes between them.
3. **Bean trends** (sheet from the bean card). Shot time, ratio and mean
   flow against days off roast, one point per shot; dashed lines with
   "grind 2.5" where the grind changed; hand-stopped shots are rings and
   stay out of the line (their time says nothing about the coffee); the
   shot you came from is the large dot. No crema anywhere: nothing here is
   running.

Pull curve on the done screen (changed 30 Nov 2026, the user wants it on
iOS too): the hub's strip, 272×70 pt on the iPhone and the iPad's Pull
pane, 166×36 on the watch; weight crema, flow muted, no axes, drawn in
from 0.7 to 5.1 s. Values and the "left out when samples are missing"
rule are in `design/` (the guide thread). The iPhone mockup does not have
it yet.

## Later

- **Live curve while a shot runs** (lower priority). The phone subscribes
  to the ShotStopper's FF1A directly (the user uses the hub or the phone,
  rarely both). Notify, 6 bytes LE per sample: `seq` u16 (sample index;
  gaps are lost samples), `t` u16 (0.1 s), `w` i16 (0.1 g, signed), from
  the shot start until the final yield (+3 s). Drop the samples before the
  weight first sits near 0 (tare). On the running screen: a growing crema
  line under the clock (crema = a running shot), no live grams number
  competing with the clock. Not in the Live Activity.
  Mocked up (27 Nov 2026): weight only, crema 2 px with a dot at the
  head, in a 104 px band between the bean name and the stop pill. The
  x axis is fixed at 0–35 s and only stretches for a longer shot, so the
  line grows instead of the axis rescaling. Thin hairlines mark zero and
  the target; no numbers, labels or flow line. Hidden during the warm
  paddle's first seconds (it fades in when the clock returns) and when
  there is no scale.
- **Pre-brew on shots** (decided with the user via the hub thread,
  28 Nov 2026). A shot can carry the Micra's pre-brewing setting,
  `pre_brew: {"in": 1.5, "out": 3.0}` (seconds: pump on, then a pause;
  absent when off). The shot time still runs from the paddle.
  - Charts (shot detail and the live curve): shade the phases behind the
    curve, a faint band 0..in ("water on") and a slightly different faint
    band in..in+out ("pause"); the curve itself is unchanged. The live
    strip uses the setting the hub had when the shot started, so the flat
    start doesn't read as a choking puck.
  - First drops are counted after the pause (pull-web works it out); add
    a small "x g during pre-brew" note when 1 g or more came through
    before it.
  - Show the setting on the shot ("Pre-brew 1.5 + 3 s"). Compare first
    drops only between shots with the same setting (same-bean overlay,
    trends).
  - Exact field names come from the pull-web thread once its API is built.
- **Machine controls: Bluetooth only** (decided 30 Nov 2026, iPhone, watch
  and iPad alike). The app reads the Micra's current values and writes
  changes only over Bluetooth, the way the hub does (`pull-hub/docs/micra.md`,
  "Sharing the one connection"): nobody holds the connection; a device
  connects for 1–2 s with the BLE token from pull-web
  (`GET /machines/{id}/ble-token`), reads or writes, and lets go. The hub
  does this about every 10 s while awake (never during a shot, never
  asleep); a collision retries a second later. The app does it only while
  its Machine screen is open, never during a shot.
  - Out of reach: the hub's link line ("Looking for the Micra"), the last
    values at 0.6 opacity, controls off, "Last read 7:31", and a small
    "Away from the machine? Use PULL on the web" link. No cloud fallback:
    away from the machine you can't pull anyway, and the hub may be off.
  - No last-known cloud values either. They would be a second source that
    can disagree with the machine, and the one time they matter (away from
    home) the web page shows them.
  - Remote control (switching on to preheat, the auto on/off schedule)
    stays on pull-web's web machine page, through La Marzocco's cloud
    (the La Marzocco app can do it too). pull-web's machine API
    (`/api/v1/machines/{id}/…`) remains for the web and scripts.
  - **Exception (decided 30 Nov 2026):** pre-brewing / pre-infusion is
    not on the Micra's Bluetooth (`docs/micra.md`), so the app keeps that
    one row through pull-web (read and `PUT /api/v1/machines/{id}/pre-extraction`),
    with a dim note "Through pull-web: not on the Micra's Bluetooth", on
    iPhone, watch and iPad. This Micra on its tank offers Off and
    pre-brewing only (pre-infusion needs line pressure).
  - The machine is the source of truth: show what was read, with its age,
    and write only on a deliberate change, 1 s after the last change (hub
    `SEND_MS`).
  - Layout follows the hub's Machine page: status line, Power and Steam
    tiles side by side, coffee −/+, steam level 1|2|3, pre-infusion
    Off | Pre-brew | Pre-infuse, standby −/+, Cleaning. Mocked up on the
    watch (a page from the toolbar) and the iPad (a panel); the iPhone
    gets the same as a sheet.

## Saving (decided 26 Nov 2026)

- **Whoever started the shot saves it.** A start from the phone: the phone
  uploads it. A start from the hub or with the paddle: the hub uploads it (it
  wakes on the reed switch, so it always sees paddle shots, and nobody has to
  keep the phone awake). The other device only shows the run. Exactly one
  writer per shot, so no shared shot id, no run counter in the ShotStopper
  and no duplicate handling on the server.
- Each device tells its own runs by its own FF17 write and the FF18 counter
  change that answers it; a run it didn't command is someone else's.
- **Ratings from the phone on a hub-saved shot:** the phone finds the hub's
  record on the server by the same FF13 duration (both get identical tenths)
  and a start time within a few seconds, and holds the rating until then.
  Edits later from the Shots list work on any shot.
- **The record keeps `source` (paddle, hub, phone: who started it, which is
  also who saved it) and `ended` (`auto` or `manual`), not who pressed
  stop.** `stopped_by` goes. `ended` comes from the hub's existing logic
  (`core/src/hub.rs`, the `stopped_by` match): every shot ends with status 3
  then 4, and the ShotStopper doesn't say why a run ended (weight, lost
  scale and 50 s look the same), so `auto` means "the ShotStopper ended
  it", not "reached the target". The yield shows whether it got there.
- **The bean pick syncs** (decided 26 Nov): one pick per hub, last change
  wins. A pick on the phone goes to the hub as today; a swipe on the hub is
  posted back (new hub API, firmware change with the `source`/`ended`
  release). Separate picks would break the target weight: only the hub
  writes FF11.
- Left open: a paddle shot while the hub is unplugged is lost (see
  question 10). Fixing that needs the ShotStopper to report how many BLE
  clients are connected.
- Most shots will start from the hub or the phone rather than the paddle.

## Bluetooth on the watch and the iPad (researched 30 Nov 2026)

- **ShotStopper: two clients, checked in the fork.** `MAX_BLE_CLIENTS 2`
  (`AcaiaArduinoBLE/examples/shotStopper/shotStopper.ino`), and it
  advertises again after the first client so a second can connect (bench:
  "Second client (companion app) PASS"). The scale link is separate. The
  user's rule fits: the hub plus one Apple device (iPhone, watch or iPad),
  never two Apple devices at once.
- **Core Bluetooth on watchOS** (central role, watchOS 4+): the watch can
  connect to the ShotStopper itself, but only while the app is in front or
  in a background session. After the wrist drops, the app stays
  "frontmost" for 2 minutes by default (it comes back on raise), but code
  stops running soon unless a session keeps it.
  - `WKExtendedRuntimeSession` is only for self care, mindfulness, physical
    therapy and smart alarms; Apple's staff warn other uses risk App Review
    rejection, and sessions are reported to end on wrist-down. An
    `HKWorkoutSession` keeps a connection, but a coffee isn't a workout.
    Neither fits.
  - watchOS 9 background Bluetooth (Series 6 and later) keeps a connection
    and wakes the app on a characteristic change, with a budget (counted
    over a rolling 24 hours, reset when the app is used). Fine for "the
    shot ended", not for 10 Hz weight.
  - Always On without a session: the screen updates about once a minute,
    so the wrist-down screen uses a system timer text (whole seconds).
  - For watch-owned shots, continuous recording through final yield is
    required. See "Recording a watch-started shot".
- **Live Activities on the watch:** since watchOS 11 the iPhone's Live
  Activities show in the watch's Smart Stack without a watch app; with
  `supplementalActivityFamilies([.small])` we get our own small layout.
  It only exists when the iPhone follows the shot (it holds the slot).
  For a shot the watch itself runs, the watch app is in front anyway.
- **iPad:** Core Bluetooth is the same as on the iPhone, with the same
  `bluetooth-central` background mode; nothing in the design changes.
  Stage Manager windows that are visible count as foreground. Live
  Activities: Apple said at WWDC23 that iPad supports them, but I found no
  clear minimum iPadOS version; check on the device before relying on it.
  No haptics (no Taptic Engine).
- **Micra:** all three platforms use the brief-visit Bluetooth route only
  (see "Machine controls: Bluetooth only"). The watch does it while its
  Machine page is open, which is foreground, so no background rules apply.

Sources: Apple, "Taking advantage of frontmost app state" and "Using
extended runtime sessions" (WatchKit docs); WWDC22 10135 "Get timely
alerts from Bluetooth devices on watchOS"; WWDC21 10002 (Always On);
WWDC24 10068 (Live Activities in the Smart Stack); developer forum
threads 721077 and 844843.

## ShotStopper slot: handover (30 Nov 2026, to decide)

The hub plus one Apple device. Two ways to share the one Apple slot:

**A. The app in front holds the slot (recommended).**
- An app connects to the ShotStopper when it comes to the front and lets
  go when it goes to the background, except while a shot it is following
  runs. An owner keeps the connection through final yield. See
  "Recording a watch-started shot" for the watch.
- When a newcomer finds the slot taken (the ShotStopper stops advertising
  at two clients), it asks the holder to let go:
  - watch ↔ iPhone over WatchConnectivity (no server, instant). The watch
    shows "Asking your iPhone…"; the iPhone lets go and shows "On your
    watch". If the iPhone doesn't answer: "Close PULL on your iPhone
    first", with the `.failure` haptic.
  - iPad ↔ iPhone/watch has no direct channel. In practice the other
    device is already in the background and has let go. As a backup,
    pull-web could carry a "release" event (listed below).
- Costs: the iPhone's Live Activity for hub and paddle shots only works
  while the iPhone holds the slot, so it goes away when the watch or iPad
  took it last. Accepted: whoever is in front shows the shot.
- Works offline (no server needed for start, stop or following), keeps
  today's firmware, and keeps the phone's "start without the server"
  path.

**B. The hub is the only client; Apple devices go through the server.**
- The watch or iPad asks pull-web, pull-web asks the hub, the hub writes
  FF17. Live state comes back the same way (and Live Activities by push).
- No handover at all, and every shot is saved by the hub with its curve.
- But: the hub must keep Wi-Fi and a server connection open to take
  commands, and it sleeps (and powers off after 60 min by default), so a
  watch start would first need the hub awake. It also adds a server round
  trip to start and stop, and nothing works without the server. It needs
  a hub firmware change and a live channel in pull-web.

**Recommendation: A.** Saving stays as decided on 26 Nov: whoever starts
the shot owns it and saves it with its curve.

## Recording a watch-started shot

The watch keeps its app executing and holds its ShotStopper connection
from before start through the final yield. Wrist down changes the display
only. Subscribe to FF1A before sending the start command, collect samples
through FF12 status 4, and read FF13 and FF14 for duration and yield.
Persist and upload the record and curve together through the shot API.
The ShotStopper handles automatic stopping independently.

Each device captures and uploads the curve for the shots it owns. The hub
owns paddle and hub starts. An Apple device owns its own starts. If capture
is interrupted, save the shot with the samples the owner actually captured
when the final result is available. The done strip follows the shared
sample requirements.

Verify continuous capture on a physical watch with the wrist down through
the final yield before enabling watch starts.

## watchOS (mocked up 30 Nov 2026: `pull-watch-prototype.html`)

Closer to the hub than the iPhone. Sizes and type are in `design/` (the
guide thread): 45 mm base 198×242 pt, SF Compact, big number 48, dark
only.

- **Ready:** a status row with problem icons (the word unfolds, as on the
  hub), the tag, the bean name, the target in grams (big), "18 g in ·
  grind 2.5", and "Hold to start" breathing at the bottom. The **Digital
  Crown** steps one bean per detent (the hub carousel's slide, 180/340 ms,
  bean dots at the trailing edge). The pick is sent 0.8 s after the Crown
  rests; it syncs like the phone's (one pick per hub, last change wins).
  The toolbar's top-leading button opens Machine (Clean inside it).
- **Hold anywhere** to start: the hub's `fill.rs`. Nothing for 150 ms,
  then a crema disc (30 %) grows from the finger and covers the screen in
  750 ms. Let go early and it shrinks in 250 ms; when full it flashes +0.08
  and fires. A pill is too small a target on a watch. The iPhone keeps its
  pill.
- **Running:** the tag ("From this watch" / "From the hub"), the clock,
  the bean name, and "36 g or hold to stop" (hold anywhere, the red fill)
  for remote runs. Paddle runs get the cold paddle label ("Keep the paddle
  left" → green "Move the paddle back" → "Stopping at 36 g"); there is no
  big warm paddle and no live curve on the watch.
- **Done:** the time lifts, then "36.2 g, Kiamba Ridge", the saved line
  ("Saving" → green "Saved" for the watch's own shots; "The hub saves it"
  for hub and paddle shots), the pull curve strip when enough samples were captured, five rating drops the Crown fills (or tap), and
  the countdown drop. A rating restarts the countdown. On its own shot it
  is part of the watch's record; on a hub shot it is matched to the hub's
  record like the phone's.
- **Machine:** see "Machine controls: Bluetooth only". It's a list with
  the status line ("Heating 47 → 93 °C" crema, "Ready" green, "In
  standby", "Looking for the Micra") and a dim read age.
- **Clean:** a list (Flush, Backflush, Backflush with detergent) → prep
  (one sentence, hold to start) → running (cycle drops, seconds, Water on
  / Pause, hold red to stop) → done with the next step. It uses FF17 like
  a shot, so the same slot rule applies.
- **Wrist down (Always On):** text goes muted, colours stay, no tenths
  (the system timer text), no curve, fill or breathing. The toolbar's two
  buttons go grey alike (gear and mode glyph Muted, no accent wash).
- **Haptics:** as in `design/haptics.md` (watchOS): `.click` for the hold
  start and Crown detents, `.start` for full, `.success` for latch and
  done, `.failure` for a refusal.
- **Glances:**
  - a circular complication (the drop and the target);
  - a rectangular one (the bean, "36 g · grind 2.5", or "28.6 s · Saved"
    for an hour after a shot);
  - inline and corner (text only);
  - the Smart Stack Live Activity (`.small`, from the iPhone).

  Complications can't follow a running shot because their updates are
  budgeted. The meaning lives in shapes so it survives tinted faces.

## iPadOS (mocked up 30 Nov 2026: `pull-ipad-prototype.html`)

The iPhone's features, laid out wider. Same tokens and type scale.

- **Wide** (≥ ~1100 pt, 11-inch or 13-inch in landscape): three columns:
  Pull (375, the iPhone's ready screen) | Shots list (320) | shot detail.
- **Portrait / medium:** two columns, Pull | Shots. A shot's detail is
  pushed into the Shots column, with "‹ Shots" to go back.
- **Compact width** (Slide Over, a half split at 597 pt on the 11-inch,
  narrow Stage Manager windows): exactly the iPhone app with tabs, and
  popovers become sheets again.
- **Running and done** take over the Pull pane only; Shots and the detail
  stay usable beside them. The done screen has the pull curve and the
  hub's Compare: after 4.7 s the time turns into the difference to this
  bag's previous shot ("−0.7 s").
- **Popovers:** the bean picker (from the bean name, 320 wide), Target
  (from the target), Info (from the button). Clean and Edit shot stay
  sheets. **Machine** is a 380 pt panel over the Shots side.
- **Detail:** the curve uses the column (min 480×260). "This shot" and
  "Same bean" sit side by side when the column is ≥ 700 pt, otherwise
  there is a segmented control. Trends open in the detail column, not a
  sheet.
- **Pointer:** hover highlights rows and buttons in the card colour, never
  crema; the curve readout follows the pointer. Click and hold works for
  the pill. Keyboard shortcuts are in the guide; no key starts or stops a
  run.
- **Bluetooth:** as on the iPhone. The iPad takes the Apple slot when it
  is in front.

## pull-web: what the watch and iPad would need (30 Nov 2026)

- **Owner uploads:** the watch and iPad upload FF1A samples with their own
  shot records through `POST /api/v1/shots`.
- **A device per watch and iPad:** each with its own token and a
  `devices` row, so `source` and the pick's "last change wins" know who
  changed what. This ties into open question 5 (phone auth).
- **The BLE token for the watch and iPad:** the existing
  `GET /machines/{id}/ble-token`, allowed for those devices.
- **A read for pre-extraction** (`GET /api/v1/machines/{id}/pre-extraction`):
  the app keeps that row (decided). The PUT exists.
- **Optional:** a "release the ShotStopper" event for the iPad handover,
  only if the background release turns out not to be enough.
- **Not needed with A:** a watch start through the server, live shot state
  from the server, a cloud machine API for the app.

## Brew mode (built 15 Dec 2026)

Filter coffee next to espresso: README.md "Modes" for the design. How it
is built:

- **The scale.** The iPhone or watch connects to a Bookoo Themis (Mini,
  Ultra) itself: service 0x0FFE, 20-byte weight packets on FF11 at 10 Hz
  (timer ms in bytes 2–4, sign in 6, 0.01 g in 7–9, battery in 13),
  commands on FF12 (tare, start, stop, reset, tare and start; the packets
  from the ShotStopper fork's `AcaiaArduinoBLE.cpp`). `ScaleDriver` keeps
  room for other brands. The ShotStopper advertises the same service, so
  the two are told apart by name ("BOOKOO…" vs "shotStopper") and by the
  ShotStopper's own characteristics (FF13, FF14, FF17, FF18, FF1A): the
  ShotStopper scan skips Bookoo names, the scale client refuses a
  peripheral with those characteristics. The scale takes the single radio
  slot (`PullBluetoothVisit`), like the ShotStopper and the Micra. It
  remembers the last scale and otherwise takes the strongest one found in
  1.5 s.
- **The start.** Hold to brew resets the scale's timer (0:00), then tares
  and starts it 150 ms later. Armed ("Start on first pour"): reset, tare,
  skip readings until one is near zero,
  start when the net weight passes 2 g and still rises at about 0.8 g/s
  over the last quarter and half second, backdated to the last reading
  near zero. A jump over 100 g, or 30 g within a third of a second, is a
  vessel set down: tare again. Two minutes without a pour disarm. The
  scale's own timer button is followed too: a timer that just started
  starts the brew, one stopped on the scale stops it; our own commands are
  ignored for 1.5 s (the reset too). A brew the scale's button started
  takes its time from the scale's frozen timer; any other brew stopped on
  the scale is stopped at the first reading whose timer held still (the
  watch reports a stop only after 0.5 s of stillness). Brew times are
  truncated like the scale's display (29.7 s reads 0:29).
- **Scale lost mid-brew.** The clock keeps going and the scale reconnects
  by itself; the running screen (phone, iPad, watch) and the Live Activity
  say "Scale lost, reconnecting". The first reading after the reconnect
  decides: about 0 g (under 2 g) after at least 5 g means the scale was
  power-cycled and tared itself, so the last weight is carried over as an
  offset (the done screen says so); anything else is a dropout in reach,
  which keeps the tare.
- **The record.** A wall-clock start, readings as `[t_ds, w_dg]`, gaps over
  2.5 intervals counted as missing (`samples_total`), at most 6000 sent
  (every k-th, the last kept). With a scale, water is what it measured:
  the net weight at the stop, or the most it reached if the brewer came off
  first, never the target. If the net weight never passed 2 g, the done
  screen asks Discard or Save instead of saving (saved, it has no water).
  Without a scale, the water entered. The outbox is its own type
  and directory (`OwnedBrew`, Application Support/OwnedBrews) so queued
  shots keep decoding; a 409 (the id is a shot) drops the entry.
- **Recipes.** Free text; a line starting with m:ss is a cue, "to N g" its
  weight, scaled by the brew's water over the recipe's `water_dg`. Steps
  show and buzz as they come due. No step editor.
- **Carry-over (changed 16 Dec 2026).** `GET /brews/defaults?bean_id&brewer_id`
  on every bag change, brewer change and after each brew; the brewer picked
  on the chip is remembered and sent. Only its brewer, method, grinder,
  grind, prep and recipe are used: its dose, water and temperature are the
  last brew's and drifted with every hand pour. Coffee and water come from
  the recipe (`dose_dg`, `water_dg`) each time, else this brewer's own
  targets on this device (`brewDoseTarget.<brewer>`,
  `brewWaterTarget.<brewer>`, `brewTempTarget.<brewer>`, saved when a brew
  without a recipe starts), else 15 g and 250 g (`BrewTargets`, checked in
  `check-brew-core`). The measured-water fallback from 48f7223 is gone. No
  API change. The temperature changed on 26 Dec (next item).
- **The temperature follows the bag (26 Dec 2026, iPhone, iPad, watch).**
  The owner sets it per bag (92, 91, 93) and kept lowering the recipe's 93
  by hand. With a bag (`BrewBag`): 1. the newest brew of the bag with this
  recipe, any brewer: what was set for it; 2. the recipe's
  `water_temp_c`, so another recipe on the bag starts from its own (a pour
  over's 92 never reaches a 99 °C AeroPress recipe); 3. no recipe, or one
  without a temperature: the newest brew of the bag with this method;
  4. the brewer's own target. Without a bag, as before.
  - The brews: one `GET /brews?mode=brew&bean_id&limit=50` (every brewer)
    now serves this and the time comparison (the brewer is matched in the
    app), read again after a brew, another bag or a minute; plus this
    device's outbox and the brew just finished (not once uploaded and
    missing from the list, i.e. deleted; a discarded one never). Each
    bag's newest brew per recipe and per method is kept on the device
    (`brewBagTemperatures`, 16 bags), so the right number shows before the
    server answers, and offline. For a bag the device hasn't listed yet,
    the list is asked for with the carry-over and waited for up to 1.5 s,
    so the temperature doesn't show the recipe's first and then jump; a
    list that takes longer still counts when it comes (`value(of:within:)`
    stops waiting at the limit, the request goes on).
  - Set versus measured: a brew with the smart kettle records its reading
    (91.6 for 92). The set value is kept per brew id
    (`brewWaterSetByBrew`, the newest 100) and used while the record still
    says 91.6, so a correction on Pull Web wins; other devices' readings
    round to half a degree, and so do this device's brews from before
    (the old single pair, `brewWaterMeasured`/`brewWaterSet`, says nothing
    of which brew it was; it still serves WebBrewViews). Pull Web keeps
    the kettle's reading to 0.1 °C (the kettle reports 88.157149 C), so a
    whole 92.0 on a smart-kettle brew is most likely the set value (no
    reading in the last two minutes, or one outside 60–100).
  - A list that arrives later changes the targets only while nobody
    changed them by hand and nothing is armed or running. Heat from the
    screen holds the temperature against a late list or a refresh for the
    same setup (`BrewHeatHold`) until the kettle is switched off here,
    reads off after it was on, the heat didn't go (refused, or still off
    after 15 s), another kettle is picked, or the brew is done. Another
    bag or brewer while it heats works the temperature out again and sends
    it to the kettle as its target (only if it differs), as a recipe pick
    does. A kettle switched on elsewhere is never sent anything. Adding a
    brew by hand (WebBrewViews) is unchanged.
  - Heat from the Brew screen (the hold, the double tap, Heat to …) heats
    to the temperature on screen (`KettleText.heatTarget`): sent as the
    target first when the kettle has another (current or pending; Pull Web
    keeps it pending while the kettle is off and steps the half degree in
    once it heats), then on (`BrewKettle.heat`). A debounced target still
    waiting is dropped, one on its way is waited for. A refused target
    leaves the kettle off, as a refused heat does. A heat while another
    bag's or brewer's carry-over is still loading sends that one's
    temperature once it's on screen. "Heat to N°", its confirmation and
    VoiceOver name the screen's temperature; without one, or outside
    40–100, the kettle's own. The kettle page in Settings is unchanged.
- **The last comparable brew.** `/brews/defaults` has no time, so the
  ready screen reads `GET /brews?mode=brew&bean_id&brewer_id&limit=50`
  (`PullWebAPI.brewTimes`, on the watch too) whenever the bag, brewer or
  recipe changes and after each brew, adds this device's brews still in
  the outbox and the one just finished, and keeps the newest with the same
  bag, brewer and recipe (`BrewComparable.previous`). A brew takes it at
  its start; the done screen morphs into `brewTimeDifference` (whole
  seconds, both truncated). The iPhone's mirror on the watch has no done
  screen (it leaves at the stop), so it shows no difference.
- **The done screen** paces like a shot's: the curve replays (weight and
  flow), then the countdown dripper returns to ready at 7.1 s unless the
  screen was touched. No rating or note: they go on the brew's page. One
  done cue: `.success` on the watch, `success.wav` (ambient, follows the
  silent switch) plus a medium impact on the iPhone and iPad.
- **Steps on the phone:** a Core Haptics pattern (three strong taps and a
  buzz); "Sound for brew steps" in Settings (off by default) adds
  `resolved.wav`.
- **Steps on the watch without the app (26 Dec 2026).** Each step that
  buzzes on the phone also sends its Live Activity update with an alert
  (title the method, body the step), so the watch buzzes even when Pull
  isn't open there; not while the watch app is reachable (it buzzes
  itself), and with a silent sound file. A step's update now waits for the
  one in flight instead of being dropped. See `design/haptics.md`. Still to
  check on a wrist: the alert with the iPhone unlocked and Pull in front
  (Apple's documentation doesn't say), and that the silent file stays
  silent.
- **The watch mirrors a phone brew** (`BrewMirror` over WatchConnectivity:
  `sendMessage` once a second while reachable, the application context at
  start, each step, scale loss and the end). The watch shows "ON IPHONE",
  the time from the phone's start, the weight and the step, read only,
  until the phone ends it or goes quiet for five minutes.
- **The watch.** A self-care `WKExtendedRuntimeSession` while armed or
  running (`WKBackgroundModes`), the mode mirrored through the application
  context (the context is now merged on both sides). Tested on a wrist (16
  Dec 2026): a 4:45 brew kept every reading and the step buzzes with the
  wrist down. A tap on the grams opens Next brew (dose, water, brewer,
  recipe, Start on first pour).
- **Debug snapshots:** `-BrewSnapshot ready|armed|running|done`, with
  `-BrewSnapshotVariant unpoured|lost|mirror`, `bag`/`pull-bag` (the
  carousel held mid-swipe), `bag-settle`/`pull-bag-settle` (the bag, then
  the morph), done `longer|shorter|minute|same` (the difference at 4.7 s)
  and, on iOS,
  `-BrewSnapshotDark` and `-BrewSnapshotActivity` (starts a brew Live
  Activity 1:22 in; pull down Notification Center to see the card).
- **Tested by the owner (16 Dec 2026)** on an iPhone 15 Pro, iPad Pro M4
  and Apple Watch Ultra 2 with a Themis Ultra; the fixes above came from
  that test. Still to check by hand: the reset before tare on the real
  scale, the power-cycle offset, the Live Activity on the Lock Screen and
  in Always On, and the watch mirror.
- **Compare for filter brews (27 Dec 2026, iPhone and iPad; the watch has
  no Compare).** As Pull Web's, built at the same time: the Compare button
  on a brew's page and swipe right / long press on filter rows in Brews.
  A brew compares only with filter brews: the one before it of the same
  bean, else of any bean (`GET /brews?mode=brew&before=<when>:<id>`), else
  the picker (same bean first, the brewer and m:ss on each row; its search
  finds brewers too). Water poured and Pour rate from the start, no pour
  zones (two sets overlap), the Stop and the taps in straw. The pour rate
  leaves the lifts out as gaps (`BrewCompare.withoutLifts`: runs by
  direction, a run with a value above the brew's own peak pour rate or
  below −1 g/s dropped; the line breaks over 1 s; the readout shows no
  rate in a gap); the water poured keeps them. The numbers (`BrewCompare
  .rows`, `scripts/check-brew-compare.swift`) are rounded as shown before
  the difference (times to whole seconds, so a list row's 3:15 for 195.5 s
  is 3:16 here). A brew without a curve (404) still shows its numbers.
  Shots: the table is shared (`CompareTable`), otherwise unchanged.

## Settings and controls (16 Dec 2026)

- **Next brew sheet.** The Water temperature row wrapped to three lines
  ("tempera-ture") because the decimal-pad field had a fixed 90 pt width
  and a fixed-size field is as wide as its placeholder (the row's title),
  so the label got what was left beside the unit and the stepper. The
  field has no placeholder now and sizes to its number; the three number
  rows measure what one line needs and all stack (label above value and
  stepper) when any of them doesn't fit. Grind got its label back (it
  showed only the value once typed).
- **Backgrounds.** Every Form and List on iPhone and iPad is on
  `Background` with `Card` rows (`PullForm`, `pullForm()`/`pullRows()`).
- **Switches.** Every on/off setting is a Toggle, every small choice a
  segmented Picker; see design/README.md, "Settings, forms and controls".
  Machine controls show what the machine confirmed: the switch waits
  (disabled, "Switching on…") for Pull Web's answer, and a refusal leaves
  it where it was. Start on first pour is a chip on the ready screen and a
  toggle in Next brew, one setting.
- **Machine page details (16 Dec 2026).** Each confirmation (Switch on,
  Plumb-in, cloud backflush, Remove schedule) hangs on its own control; it
  used to hang on the page, so the iPad popover pointed near the top. The
  Coffee boiler row is gone: it repeated the Machine line, which already
  reads the boiler's status (and keeps an unusual standby state, such as
  no water). Segmented choices sit trailing like switches
  (`PullSegmentedRow`) and stack only when they don't fit.
- **Machine numbers on the row (28 Dec 2026).** Coffee target, Standby
  after and the pre-extraction times are steppers on their rows, as on the
  kettle page (`PullStepperRow`, shared); no sheet, no Save. Each tap shows
  at once; one command goes out 0.8 s after the last tap, none if the row
  is back at the machine's value (`MachineEdits`, tested in
  scripts/check-machines.swift). Another row or a switch first sends the
  waiting number, then itself, one at a time; leaving the page or the app
  sends it at once. While it is on its way the row has a mini spinner; a
  refusal puts the row back at the confirmed value. Settings pages no
  longer say "Contacting Pull Web…": an empty page shows a plain spinner,
  a page with content shows progress in the row that waits (Read again,
  Save, the setting), and the last notice or error stays until the next
  result, so nothing moves. While a read or command runs, Connection and
  the status rows keep what they said.
- **Testing without the machine.** `scripts/stand-in-machine.py`, a stand-in for Pull Web's machine API
  (`-PullDebugOrigin http://127.0.0.1:8099` on the iPhone, iPad and watch;
  on the watch with `-BrewSnapshot machine`) answers machines, settings,
  pre-extraction and care, applies a PUT after a delay, or fails it with
  `{"error": "timeout"}`. Tested 16 Dec 2026 in the simulators: power with
  its confirmation, steam, steam level, smart standby, plumb-in's
  confirmation (cancelled), success and failure; no switch moved before
  the stand-in answered. Not tested against the real machine.
- **Brew tab.** Outline dripper when not selected, filled
  (`BrewTabMarkFill`) when selected, like the drop.

## DiFluid refractometers and the Omni (researched 21 Dec 2026)

No device bought yet. If one comes: the RS Extract first (newer, reads hot
samples), else the R2 Extract; the Omni only as a separate grind and roast
feature. Pull has no TDS anywhere today, so step zero is TDS on shots and
brews in pull-web with manual entry, EY derived (TDS × yield ÷ dose).

- **The radio.** Same pattern as the scale and the Micra: the refractometer
  takes the single slot (`PullBluetoothVisit`), connects after a shot or
  brew, reads, lets go. No pairing or bonding on any of the three.
- **R2 Extract (documented).** DiFluid's `protocolR2.md` (firmware ≥ V212):
  service `00FF`, characteristic `AA01`, write with response, frames
  `DF DF func cmd len data… sum` (sum = low byte of everything before it).
  `DF DF 03 00 00 C1` is a single test: status 11, about 3 s, status 0,
  package 1 (prism and sample temperature ×10), package 2 (TDS ×100
  signed, refractive index ×100000), big-endian. An average test takes a
  count 1–10. Auto Test (setting `01 01`) measures when a sample goes in and
  pushes the result to whoever is connected; the button does too, so a
  reading can arrive without touching the phone. No server step needed
  any more. Checked on a real V230 unit by difluid-korea's guide:
  - one notification can carry two frames (needs a splitter);
  - the R2 stops advertising while connected, so the DiFluid app and Pull
    can't both hold it;
  - results already sent are not re-sent after a reconnect.
  - **Do not subscribe to `FF01`** (the encrypted channel beside `AA01`):
    Decenza found that once its notifications are on, the R2 reports only
    there and nothing on `AA01`.
  Beanconqueror has had an R2 driver for a while (GPL-3.0,
  `src/classes/devices/difluidR2Refractometer.ts`).
- **RS Extract (reverse engineered, nothing official).** Decenza merged a
  working driver on 29 Nov 2026 (PR #2267, GPL-3.0); its design doc
  (`openspec/changes/archive/2026-11-29-add-difluid-rs-refractometer/design.md`)
  has the protocol, recovered from DiFluid's CoffeeOS Android app and
  checked against a capture:
  - service `00FA`, characteristic `FF01` (write with response + notify);
  - AES-128-CBC with one fixed key and IV from the app, the same for every
    RS; no key exchange, no account, no network;
  - plaintext `addr func reg(LE16) len(LE16) payload CRC16-MODBUS(LE)`,
    zero-padded to 16 bytes (always at least one byte); wire
    `DA DA esc(ciphertext ‖ level) sum 0A 0A`, `FA` before every
    `FA`/`DA`/`0A` inside, the checksum usually sent unescaped (app quirk);
  - commands: device info 5/2 (ready only once this reply decrypts and
    verifies), single measure 3/18 (30-byte LE result: `brix` f32 is the
    TDS the screen shows, plus temperature and error flags), battery 3/15,
    auto-off 3/24 (the RS has no power-off command; 1 = 3 min);
  - the device's button reading arrives the same way.
  Verified on one RS, firmware V003-018; TDS matched the screen only on
  water so far; the error-flag bits are a guess. Risk: a CoffeeOS
  firmware update could change the key (the device-info check then fails
  cleanly). Write our own Swift from the description, don't copy GPL
  code; AES-CBC is in CommonCrypto. Before relying on it, ask DiFluid for
  RS docs (SDK README: ethan.zhou@digitizefluid.com, their Discord).
- **Omni (documented, firmware ≥ V016).** `protocolOmni.md`: service
  `00E0`, characteristic `AA01`, the same `DF DF` frames. Results are packed
  C structs of floats: roast colour (bean or ground, Agtron average, 7-bin
  histogram, variance) and particle size (D50, 9-bin distribution with its
  10 edges, variance, particle count). Raw particle data is on DiFluid's
  "update plan". The SDK still lists the Omni as work in progress; no
  third-party implementation found.
- **Data model sketch (pull-web).** Shots and brews: `tds_cpct` (hundredths
  of a percent, integer like the other measured values, null = not
  measured), optional sample temperature, and a source (typed, R2, RS). EY
  is derived, never stored. Omni: a measurement table (grinder, grind
  text, bag, D50 µm, the distribution as JSON, particle count) and roast
  colour on the bag (whole and ground Agtron).

### What the data would unlock

Refractometer:
- **EY on every shot and brew**, exact because yield already comes from
  the scale. Shown on the done screen, shot page and compare page.
- **Brew control chart** per bag and method: TDS against EY, ratio lines,
  a target box, dots coloured by rating. The dial-in picture of a bag.
- **Your own sweet spot**: ratings against EY across all bags, by method
  and roast. "Your 4–5 drop shots sit at 19.5–21 %."
- **Resting with numbers**: EY by days off roast within a bag and across a
  roaster's bags; feeds the resting windows with measured extraction.
- **Repeatability**: the spread of EY across shots with the same settings.
  A new basket, WDT tool or prep change shows up as a tighter spread.
- **Curve against extraction**: shot time, flow and curve shape at a given
  EY; a low EY at a normal time hints at channeling.
- **Recipes**: one filter recipe across bags, water temperature against
  EY; strength targets for pour-over (about 1.30–1.45 % TDS).
- **Grinders and machines**: the same bag on two grinders at the same
  ratio; Micra boiler temperature against EY.
- **MCP**: TDS and EY in the shot data an assistant reads.

Omni:
- **µm per click or turn**: measure D50 at a few settings on each grinder
  and fit a curve, so every grind text gets a particle size. Settings
  compare across grinders ("14 on one ≈ 2.5 on the other"), and switching
  grinders can start from the same µm.
- **Drift and wear**: the same setting measured over months shows burr
  seasoning, wear and a zero that moved after cleaning.
- **Distribution shape**: fines and bimodality per grinder and burr set.
- **Roast colour on the bag**: Agtron of whole beans and grounds, against
  the roaster's stated roast; the gap between them hints at development.
  Roaster consistency across bags of the same coffee.

Both:
- **EY per click**: with µm per click and EY per shot, the extraction change
  one click makes on this bag. Dial-in in one step instead of three.
- **Starting point for a new bag**: roast colour, days off roast and the
  grinder's µm curve predict a first grind for a target EY or time.
- **Grinders at the same D50**: different EY at the same median size shows
  what the distribution does.
- **Roast colour against extraction** across every bag: darker roasts
  extract more easily; where your preferences sit by roast colour.

Sources: DiFluid `difluid-sdk-demo` (`docs/protocolR2.md`,
`docs/protocolOmni.md`, README); Kulitorum/Decenza PR #2267 and its design
doc; difluid-korea/difluid-ble-guide `r2/protocol.md`;
graphefruit/Beanconqueror; Daily Coffee News, 26 Oct 2026 (RS Extract,
$639); Sprudge on the Omni (about $899 at launch).

## Left out on purpose

- **Timing without the ShotStopper and scale.** The phone has no reed switch;
  without a scale the ShotStopper doesn't follow the paddle. The phone says so
  ("the hub still times shots") instead of guessing.
- **Bean management** (add bags, photos, roasters, archive). PocketBase admin
  for now; it is the biggest candidate for a later version.
- **Settings for the hub or the ShotStopper** (Wi-Fi, server, update host,
  Improv). They stay on the hub's setup page and the fork's Improv page.
- **Swiping beans on the ready screen.** The picker sheet replaces the
  carousel: on a phone a list with photos is quicker than paging.
- **Brew ratio, stats, charts, dial-in suggestions.** Ratio shows in the
  detail; nothing else until there's a reason.
- ~~Micra BLE~~ now in: brief Bluetooth visits like the hub's (see
  "Machine controls: Bluetooth only" under Later).
- **Widgets, notifications.** Only the Live Activity, because it is the
  one place a running shot needs to be seen with the app closed. The Watch
  is no longer left out: see "watchOS" (30 Nov 2026), with complications
  for the pick and the last shot.
- **Sound.** The hub decides on sound; the phone stays silent, except the
  hub's own save sound when a shot or brew finishes and the optional brew
  step sound.
- **Sleep, power-off and the wake bottom lines** ("Updated to x.y.z", low
  battery). They belong to the hub; iOS suspends the app without ceremony.

## Open questions

1. ~~Who owns the goal weight (FF11)?~~ The hub, from the shared pick's
   bean; the target is saved to the bean. Still open: right after a pick
   changes on the phone, the hub needs a moment (server event, state fetch,
   FF11 write) before a phone "Hold to start" uses the new target. How the
   phone knows the hub has applied it is in pull-web's docs. Fallback if
   that gets messy: the target in FF17 op 1's spare bytes (ShotStopper
   change, not planned).
2. **Phone vs. hub commands in FF18.** Settled enough by "Saving" above:
   each side knows its own command by the counter change. Two starts in the
   same moment could still be misread; a client byte in FF18 (fork change)
   would remove that if it ever happens.
3. ~~May the phone stop a run the hub started?~~ Yes, either side may stop
   any remote run, and nobody records who did (see "Saving").
4. ~~Upload without double storing.~~ Settled by "Saving": one writer per
   shot. Still open: `shots.hub` is required; the phone needs its own device
   record, or the field becomes the generic `source` device.
5. **Phone auth and API.** The hub has `/hub/*` with a hub token. The phone
   needs beans with full images, shots with edits, and writing the pick.
   PocketBase's own records API with a user account, or a `/phone/*` contract
   that can survive the move to Topcoat?
6. ~~Where does the pick go when the hub picks?~~ It syncs: the hub posts
   its swipe back (see "Saving").
7. **Live Activity reliability.** Starting one needs the app in the
   foreground; updating it from background BLE works only while iOS keeps the
   connection (bluetooth-central background mode). Is "starts when the app is
   open" good enough, or should the server push updates (APNs) from the hub's
   uploads? That needs an Apple developer account and a push key on the server.
8. **Access to remote starts.** The spec's open point gets sharper with a
   phone: any BLE app in range can start the pump. Bonding or a shared secret,
   before the app is built?
9. ~~Ratings: drops, half steps?~~ Whole drops only, 1–5; not rated is no
   value, not 0 (settled 26 Nov, same in pull-web).
10. **Is the phone ever the only screen?** If the hub is always next to the
    machine, the running-shot screen matters less than history and editing,
    and the app could be a history + bean app with a small live card. The
    mockup assumes both matter equally.
