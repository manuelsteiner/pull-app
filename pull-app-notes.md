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
`samples_total` and derived values. The hub records it from the ShotStopper
(FF1A) and uploads it with the shot. Trends matter more than absolute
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

No curve on the done screen: it stays the calm summary, the curve is one
tap away in Shots. Live weight is under "Later".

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
- **Machine settings via pull-web** (from the hub thread, 28 Nov 2026).
  pull-web owns the La Marzocco cloud connection (the LM Home login is
  stored there, write-only); the app never signs in to La Marzocco. The
  phone API mirrors pull-web's machine page under `/api/v1/machines/{id}/…`:
  power, coffee temperature, steam on/level, pre-brewing / pre-infusion
  (mode Disabled | PreBrewing | PreInfusion; pre-brewing water-on and
  pause 1–9 s, pre-infusion one time 1–25 s, step 0.1 s), smart standby,
  the auto on/off schedule, flush options, backflush start (with a
  confirm), and read-only status and counters (boiler temperatures, no
  water, firmware, coffees/flushes). Each read carries an `at` age and an
  error reason (signin | policy | unreachable | offline …).
  - Already there: `PUT /api/v1/machines/{id}/pre-extraction` (same body
    as the hub's `PUT /hub/machine/pre-extraction`). The BLE token comes
    from `GET /machines/{id}/ble-token`.
  - The machine is the source of truth (the hub also changes power,
    temperature, steam and standby over Bluetooth): show what was read,
    with its age, and write only on a deliberate change.
  - Hub reference: the Machine page is a scrolling list of tiles (Power
    and Steam side by side, coffee −/+, steam level 1|2|3, pre-infusion
    Off | Pre-brew | Pre-infuse with time steppers, standby −/+,
    Cleaning), Back as a floating pill that hides while scrolling down.
  - Not designed yet. Ask the pull-web thread for the exact API once it
    is built.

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
- **Micra BLE** (temperature, standby): that idea belongs to the hub, and the
  Micra takes one BLE client.
- **Widgets, Watch, notifications.** Only the Live Activity, because it is the
  one place a running shot needs to be seen with the app closed.
- **Sound.** The hub decides on sound; the phone stays silent.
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
