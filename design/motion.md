# Motion

The firmware screens in `pull-hub/ui/src/screens/` are the source of truth for
timings and easings. Where the hub prototype or this app's mockup disagree,
this file follows the firmware and says so. Only distances are scaled to the
phone; durations, delays and curves stay the same.

## Rules

1. **Every animation means something.** Something started, something was
   confirmed, something will close by itself, something is wrong. If you can't
   say what an animation means in a few words, it doesn't ship. No
   decorative motion, no parallax, no bouncing icons, no loading shimmer.
2. **Nothing loops except three things:** the breathing ready hint, the
   breathing drop of a run in progress (shot, flush, current cleaning cycle),
   and the countdown drop while it drains. Everything else plays once and
   stops.
3. **An empty status row means everything is fine.** A problem announces
   itself once with its word and then sits still as an amber mark. Nothing
   ever announces "connected".
4. **Calm rule:** an element moves only when its meaning changes. A
   reconnect that changes nothing on screen animates nothing.
5. **Reduce Motion:** when `accessibilityReduceMotion` is on, rises, lifts,
   the paddle swing and the slot morph become plain opacity fades of the same
   duration, and breathing elements hold at full opacity. Keep the hold
   pill's fill and the countdown drop: those are feedback and a timer, not
   decoration.

## Distances on the phone

The phone's big number is 96 pt where the hub prototype's is 56 px, a factor
of about 1.7. Scale every translation by the same factor and round:

| Distance | Hub (proto px) | Phone (pt) |
|---|---|---|
| Rise (fade in from below) | 6 | 10 |
| Done time lift | 30 | 51 |
| Toast drop-in | 6 | 10 |
| Slot text rise | 6 | 10 |

The mockup already lifts the done time by 51 px but keeps the rises at 6 px.
At 6 pt a rise is barely visible on a 393 pt wide screen; 10 pt keeps the
hub's proportion. This is the one place this guide changes the mockup.

## Curves

| Name | cubic-bezier | SwiftUI | Used for |
|---|---|---|---|
| Standard (spec "ease-out") | `(.2, .8, .2, 1)` | `.timingCurve(0.2, 0.8, 0.2, 1, duration:)` | Lifts, word unfold and fold, sheets, toast move, clean done check |
| Overshoot | `(.3, 1.4, .5, 1)` | `.timingCurve(0.3, 1.4, 0.5, 1, duration:)` | Paddle swing |
| CSS `ease` | `(.25, .1, .25, 1)` | `.timingCurve(0.25, 0.1, 0.25, 1, duration:)` | Rises, fades, colour changes, bag morph, check draw on the done screen |
| Ease-in | `(.42, 0, 1, 1)` | `.easeIn(duration:)` (same curve) | Countdown crema drain |
| Ease-in-out | `(.42, 0, .58, 1)` | `.easeInOut(duration:)` (same curve) | Breathing, status-icon blink |
| Cubic out, `1 − (1 − t)³` | about `(.33, 1, .68, 1)` | a function of progress (below) | Hold pill fill |
| Linear | | `.linear(duration:)` | Countdown outline unwind |

Don't use SwiftUI's `.easeOut` or `.default` as stand-ins: `.easeOut` is
`(0, 0, .58, 1)`, a different curve from the standard one, and `.default` is
a spring. CSS `ease` is not `.easeInOut` either.

```swift
extension Animation {
    static func pullStandard(_ d: Double) -> Animation { .timingCurve(0.2, 0.8, 0.2, 1, duration: d) }
    static func pullOvershoot(_ d: Double) -> Animation { .timingCurve(0.3, 1.4, 0.5, 1, duration: d) }
    static func pullEase(_ d: Double) -> Animation { .timingCurve(0.25, 0.1, 0.25, 1, duration: d) }
}

extension UnitCurve {
    // For progress-driven drawing (countdown, hold pill): curve.value(at: p)
    static let pullStandard = UnitCurve.bezier(startControlPoint: .init(x: 0.2, y: 0.8),
                                               endControlPoint: .init(x: 0.2, y: 1))
    static let pullEase = UnitCurve.bezier(startControlPoint: .init(x: 0.25, y: 0.1),
                                           endControlPoint: .init(x: 0.25, y: 1))
}
```

Check the overshoot curve on a device: SwiftUI accepts control points above
1, but the swing must peak once (about 8 % past −35°) and settle, as on the
hub.

### How to drive the sequences

The firmware computes every value from "time since this screen started"
(`motion.rs`, `Tween::at`). Do the same for the timed screens (launch, done,
cleaning done, the hold pill) with a `TimelineView(.animation)` and a start
`Date`, instead of chaining `withAnimation` calls with delays. A restart (a
rating) then only resets the start date, a pause (holding the water pill)
only stops adding time, and the values match the hub frame for frame.

```swift
struct Tween {
    var start: Double, duration: Double, from: Double, to: Double, curve: UnitCurve
    func at(_ t: Double) -> Double {
        guard duration > 0 else { return t >= start ? to : from }
        let p = min(max((t - start) / duration, 0), 1)
        return from + (to - from) * curve.value(at: p)
    }
}
```

Simple state changes (a colour, a slot morph, a chip appearing) use ordinary
SwiftUI transitions with the curves above.

## Every animation

Times in milliseconds. "Delay" counts from the moment the screen or state
starts. Firmware references are `pull-hub/ui/src/screens/<file>:<line>`.
Line numbers for `done.rs` and `fill.rs` are at pull-hub `74ef7e5`
(2026-11-30); all others are at `a3bf247` (2026-11-26), when this guide was
first written. `ready.rs`, `shot.rs`, `clean.rs`, `status.rs` and `wake.rs`
have changed since, so search for the named constant if a line has moved.

### Hold pill

The pill is driven by a progress value `p` from 0 to 1, not by a timed
animation: holding adds time, letting go takes it away.

| Motion | Duration | Delay | Easing | Means | Firmware |
|---|---|---|---|---|---|
| Fill while held: `p` grows by `dt / 700` | 700 to full | from touch down | progress linear in time, drawn with cubic out | "Keep holding: this will start it" | `hold.rs:14, 240` |
| Run back when let go early: `p` shrinks by `dt / 220` | `p × 220` (220 from full) | from touch up | same | "Nothing was sent" | `hold.rs:16, 240` |
| Fill tint: `Crema` at 22 % opacity, clipped left of `width × e` (`e` = cubic out of `p`) | with `p` | | cubic out | | `hold.rs:25, 27-29, 282-287` |
| Border warms: `Hairline` mixed toward `Crema` by `e` | with `p` | | cubic out | | `hold.rs:273` |
| Label `Muted` → `Text` while held and when full | instant | | | "You have it" | `hold.rs:274` |
| Drop outline draws in `Crema` (1.1 × stroke) over the first 75 % of `p` | with `p` | | cubic out of `p / 0.75` | the logo's motif: a run is coming | `hold.rs:293-297` |
| Drop crema curve draws over the last 30 % of `p` | with `p` | from `p = 0.7` | cubic out of `(p − 0.7) / 0.3` | | `hold.rs:298-301` |
| Full: fires once, stays full | 400, then empties at once | | none | "Sent" | `hold.rs:18, 245-259` |
| Stop variant ("Hold to stop"): no drop, `Muted` fill and border; the label reads "Hold to stop" while held | as above | | | "Holding stops the run" | `hold.rs:5-6, 272, 275-279` |
| Shot screen after a start: appears when the ShotStopper answers (about 150 after full), then the 500 cross-fade | 500 | ~150 | CSS ease | the run really started | spec "Start shots…"; `lib.rs:55` |

The mockup animates the label colour over 200 ms; the firmware switches it
instantly. Follow the firmware.

### Hold fill (the hub now, and the watch)

The hub replaced its hold pill with a hold-anywhere fill
(`pull-hub/ui/src/screens/fill.rs`, used by `ready.rs`, `shot.rs` and
`clean.rs`). The watch uses it as is ([watchos.md](watchos.md#hold-to-start-and-stop)).
The iPhone and the iPad keep the pill for now; see the README.

Like the pill, it is driven by a progress value `p` (0 to 1), not a timed
animation.

| Motion | Duration | Delay | Easing | Means | Firmware |
|---|---|---|---|---|---|
| Nothing shows (a tap or the start of a swipe) | | 150 from touch down | | | `fill.rs:10-11, 106` |
| A disc grows from the finger until it covers the screen: radius from 22 px (finger size) to the farthest corner | 750 | 150 | CSS ease on the radius | "Keep holding: this will start it" | `fill.rs:12-13, 108, 136-137` |
| Its colour fades in over the first tenth of `p`, then deepens from 35 % to full as it spreads | with `p` | | CSS ease | | `fill.rs:20-21, 139` |
| Colour: start = `Crema` mixed 30 % into `Background` ("moka"); stop = `#D9574A` at 30 % | | | | start vs. stop | `fill.rs:29-33` |
| Let go or move away early: shrinks back | `p × 250` | | linear in time | "Nothing was sent" | `fill.rs:14-15, 111` |
| A release under `p = 0.2` still counts as a tap (on the target, a bean) | | | | | `fill.rs:26-27, 75-76` |
| Full: brightens 8 % further toward the accent and settles, then fires | 90 up, 360 back | | linear up, CSS ease | "Sent" | `fill.rs:22-25, 140-150` |
| Full and nothing came of it (no shot screen, no refusal): drains | 250 | 3000 | | | `fill.rs:16-17, 118-124` |
| A refusal drains it at once and shows the amber line | 250 | | | | `fill.rs:89-94` |

The disc lies under all content; text stays readable on it because the mix
stops at 30 % (38 % at the flash). The spec's text still says 42 % and two
soft rings ahead of the edge; the firmware dropped both (README,
inconsistencies).

### Done screen

| Motion | Duration | Delay | Easing | Means | Firmware |
|---|---|---|---|---|---|
| Final time replaces the live clock in place, then lifts 51 pt (95 pt with the pull curve) | 800 | 150 | Standard | "This is the result" | `done.rs:409-411` |
| Details rise ("36.2 g, Kiamba Ridge"), 44 pt higher with the curve | 600 | 500 | CSS ease | | `done.rs:375-382, 420` |
| Saved row rises | 600 | 750 | CSS ease | | `done.rs:448` |
| Dim sub line rises ("Syncs when the server is back") | 600 | 900 | CSS ease | | `done.rs:449` |
| Check draws in (dash 18 → 0) | 500 | 950 | CSS ease | "Saved" | `done.rs:450` |
| Pull curve draws in: a clip widens from the left, linear, so the curve plays at the shot's own pace | 4400 | 700 | Linear | "This is how it pulled" | `done.rs:73-76, 412-413` |
| Pull curve head: crema dot at the weight line's end while it draws; gone at full width | with the reveal | 700 | | | `done.rs:141-150` |
| Phone: check and "Saved" turn `Muted` → `Green` when the server confirms | 400 | when it happens | CSS ease | "The server has it" | mockup `saved()` |
| Phone: rating drops rise | 600 | 1100 | CSS ease | | mockup |
| Phone: "Grind, dose, note" rises | 600 | 1200 | CSS ease | | mockup |
| Countdown drop rises | 600 | 1100 | CSS ease | | `done.rs:455` |
| Countdown, crema curve drains (dash offset 0 → 14) | 1200 | 1200 | Ease-in | "This closes by itself" | `done.rs:214-215, 452` |
| Countdown, outline unwinds (dash offset 0 → 150) | 4600 | 2400 | Linear | | `done.rs:216-217, 453` |
| Empty at 7100: cross-fade to Pull (ready), which plays its bag morph | 500 | 7100 | CSS ease | | `done.rs:219, 457`; `lib.rs:55` |
| Countdown restarts (only the countdown; the rest stays) | | | | "You're still here, take your time" | `done.rs:346` |

The pull curve is a reveal, not a stroke animation: draw both lines whole
once, then widen a mask over them (a `Rectangle` of width `p × stripWidth`
as `.mask`), which is also how the hub does it for speed. Don't use `.trim`:
trim follows path length, and a steep rise would draw faster than a flat
pre-infusion, which is exactly what the curve must not distort. The reveal
ends at 5.1 s, before the countdown's outline is half gone, and the curve
then stays whole until the screen leaves. It is not restarted with the
countdown. With Reduce Motion it appears whole with the details (600 ms
fade at 500 ms), with no head dot.

The hub also turns the time into the difference to the bag's previous shot
4.7 s into the countdown (Settings → Compare pull times; `done.rs:205-211`).
The phone and the watch don't do this yet; the difference is in shot detail
("Same bean").

The yield arrives with FF12 status 4, about 3 s after the end
(`done.rs:331-336`): "36.2 g, " is inserted in front of the bean without an
animation; the line re-centres.

On the hub a bean swipe restarts the countdown. On the phone, any rating tap
restarts it, and a save in the Edit sheet restarts it. Opening the Edit sheet
stops it (the user is busy, the screen must not close under the sheet).

After the detergent backflush the cleaning done screen uses the same
countdown 6 times slower (42.6 s, time to rinse the basket), and it pauses
while "Hold to backflush with water" is held (`clean.rs:298-304`).

### Pull (ready)

| Motion | Duration | Delay | Easing | Means | Firmware |
|---|---|---|---|---|---|
| Bag holds in the target's slot | 800 | from the screen appearing or the bean changing | | "This is the bean" | `ready.rs:21, 206-210` |
| Bag morph: bag shrinks 1 → 0.86 and fades; target fades in and grows 0.9 → 1 | 400 | 800 | CSS ease | "…and this is what to aim for" | `ready.rs:22-25, 212-218, 435-456` |
| Phone: the dial-in line ("18 g in · grind 2.5") fades in with the target | 400 | 800 | CSS ease | | mockup `toGrams()` |
| Tap on the slot while the bag shows: skip to the grams (doesn't open Target) | 400 | 0 | CSS ease | | `ready.rs:220-228` |
| Slot morph, pill → text: pill fades and shrinks 1 → 0.94 | 300 | 0 | CSS ease | "The next shot works differently" | `ready.rs:26-29, 299-308` |
| Slot morph, text rises in (10 pt) | 300 | 120 | CSS ease | | `ready.rs:300-314` |
| Slot morph, text → pill: the same in reverse (text out at 0, pill in at 120) | 300 | 0 / 120 | CSS ease | | `ready.rs:301-304` |
| Hint breathes: opacity 1 → 0.35 → 1, starting at full | 2600 period | after the morph | Ease-in-out | "Waiting for you" | `ready.rs:309-311`; `common.rs:38-45` |
| Refusal notice: `Amber` text in the slot, holds still | 4000 | | | "That didn't happen, here's why" | `ready.rs:30-31, 268-277, 293-297` |
| Target `Text` ↔ `Muted` (auto-stop on or off) | instant | | | | `ready.rs:286-287` |
| Status row announce (see below) on every appearance of Pull after launch | | | | | `status.rs:198-203` |

The pill itself never breathes: a breathing button reads as disabled (spec).

### Clean

| Motion | Duration | Delay | Easing | Means | Firmware |
|---|---|---|---|---|---|
| Cycle drop, empty: `DotInactive` outline | | | | | `clean.rs:67-82` |
| Cycle drop, current: `Text` outline, breathes 0.35 ↔ 1 | 1600 period | from the run start | Ease-in-out | "This cycle is running" | `clean.rs:80, 186-193` |
| Cycle drop, done: filled `Crema`, from the moment its "on" phase ends (the pause belongs to the cycle) | instant | | | | `clean.rs:76-79, 189` |
| Phase line "Water on" (`Text`) ↔ "Pause" (`Muted`) colour change | 300 | | CSS ease | | `clean.rs:162-166` |
| Seconds left: whole seconds rounded up for backflushes, tenths for a flush | ticks | | | | `clean.rs:177-182` |
| Flush: breathing drop + "Flushing", no stop pill | 1600 period | | Ease-in-out | | `clean.rs:150-157, 194` |
| Done: check draws in (dash 40 → 0, 2.4 stroke in a 56 box) | 600 | 200 | Standard | "Finished" | `clean.rs:288-292` |
| Done: title rises ("Backflush done") | 500 | 250 | CSS ease | | `clean.rs:293` |
| Done: what to do next rises | 500 | 400 | CSS ease | | `clean.rs:294-295` |
| Done: "Hold to backflush with water" rises (detergent only) | 500 | 550 | CSS ease | | `clean.rs:296` |
| Done: countdown drop rises | 600 | 700 | CSS ease | | `clean.rs:309` |
| Done: countdown as on the shot done screen; 6× after the detergent backflush; paused while that pill is held | 7100 (42 600) | | | | `clean.rs:220-225, 298-308` |

A 2 s flush has no done screen; it returns to the Clean sheet.

### Launch (cold start only)

| Motion | Duration | Delay | Easing | Means | Firmware |
|---|---|---|---|---|---|
| Drop outline draws in (dash 150 → 0) | 1400 | 0 | CSS ease | "PULL is waking up" | `wake.rs:114` |
| Crema curve draws (dash 14 → 0) | 1000 | 800 | CSS ease | | `wake.rs:115` |
| "PULL" rises | 800 | 1000 | CSS ease | | `wake.rs:117` |
| Cross-fade to Pull; the bag morph and the problem announcements play there | 500 | 2800 | CSS ease | | `wake.rs:121`; `lib.rs:55`; `status.rs:198-203` |

BLE and the server connect while it plays. A tap skips straight to Pull.
Launching during a shot goes straight to the clock without it, like the hub
waking on the reed switch. Coming back from the background never plays it.
The hub's bottom line (rises 600 from 1500) and the sleep animation are not
used on the phone. The iOS launch screen is plain `Background`, so the outline
draws in from nothing with no flash of anything else.

### Running shot

The phone uses the hub's two paddle paths, chosen the way the hub chooses
them:

- **Warm** (`shot.rs:329-365`): the app was open in the foreground when the
  paddle shot started. The big paddle drawing over a small clock, as on a
  hub that was awake.
- **Cold** (`shot.rs:306-327`): the app was opened, or came back from the
  lock screen or another app, while a paddle shot was already running. Full
  clock, mini paddle in the label, as on a hub woken by the reed switch. A
  warm shot also switches to the cold label at once if the app is left and
  reopened mid-shot.

Without the scale, with manual armed, and for remote shots there is no latch
and no paddle at all.

| Motion | Duration | Delay | Easing | Means | Firmware |
|---|---|---|---|---|---|
| Screen cross-fades in from wherever the user was | 500 | | CSS ease | "A shot is running" | `lib.rs:55` |
| Clock counts in tenths | ticks | | | | `shot.rs:188-190` |

Warm paddle shot:

| Motion | Duration | Delay | Easing | Means | Firmware |
|---|---|---|---|---|---|
| Before the latch: big paddle (180 × 160 pt) above centre, lever at 35°; clock at scale 0.45, moved down 108 pt; the bean line moved down 92 pt with it; label "Keep the paddle left" | | | | "Hold the paddle there" | `shot.rs:333-338` |
| Latch: lever swings 35° → −35° | 700 | | Overshoot | the paddle's own movement: "let go now" | `shot.rs:114, 341-342` |
| Latch: label changes in place to "Move the paddle back", colour `Muted` → `Green` | 400 | | CSS ease | "Safe to let go" | `shot.rs:354-358` |
| 1600 after the latch: paddle fades out | 600 | 1600 | CSS ease | "The ShotStopper has it" | `shot.rs:115, 344` |
| …and lifts 20 pt while shrinking to 0.85 | 800 | 1600 | Standard | | `shot.rs:345-346` |
| …while the clock grows to full size and moves to the centre, the bean line back with it | 900 | 1600 | Standard | "Now it's about the time" | `shot.rs:352-353` |
| …and the label changes in place to the drop + "Stopping at 36 g", colour `Green` → `Muted` | 400 | 1600 | CSS ease | | `shot.rs:359-362` |

Cold paddle shot:

| Motion | Duration | Delay | Easing | Means | Firmware |
|---|---|---|---|---|---|
| Clock full size; mini paddle at 35° + "Keep the paddle left" | | | | | `shot.rs:226, 324` |
| Latch: label changes in place (no fade) to "Move the paddle back" | instant | | | "Safe to let go" | `shot.rs:311-318` |
| Latch: label colour `Muted` → `Green` | 400 | | CSS ease | | `shot.rs:200-205, 317` |
| Latch: mini paddle swings 35° → −35° and turns `Green` | 700 | | Overshoot | the paddle's own movement | `shot.rs:114, 295-301` |
| 1500 after the latch: label fades out, changes, fades in; colour back to `Muted` | 300 + 300 | 1500 | CSS ease | | `shot.rs:116-119, 241-257, 321` |
| A cold shot opened more than about 3 s after the latch: straight to "Stopping at 36 g" | 300 + 300 | | CSS ease | | `shot.rs:319-322` |

Both paths and the rest:

| Motion | Duration | Delay | Easing | Means | Firmware |
|---|---|---|---|---|---|
| "Stopping at 36 g" with the breathing drop | 1600 period | | Ease-in-out | "Running, and it will stop at 36 g" | `shot.rs:224, 290-293` |
| Remote shot (from this phone or the hub): full clock, no paddle; "Stopping at 36 g" is a stop pill, it rises | 400 | 150 | CSS ease | | `shot.rs:263-271` |
| Without the scale or with manual armed: full clock, drop + "Timing" / "Manual: stop with the paddle", no latch | | | | | `shot.rs:225, 281` |

The warm pose's distances come from the mockup (`warmPose()`), which draws
the paddle at twice its hub prototype size and doubles the hub's offsets
with it (54 → 108, 10 → 20), instead of the 1.7 used for text elsewhere.
Keep them as drawn: they belong to the paddle drawing, not to the type
scale.

### Flush

| Motion | Duration | Delay | Easing | Means | Firmware |
|---|---|---|---|---|---|
| "Flush" (small caps) rises | 400 | 0 | CSS ease | "That was a flush" | `flush.rs:38` |
| "Not logged" (dim) rises | 400 | 100 | CSS ease | | `flush.rs:39` |
| Back to the previous tab | 500 | 1600 | CSS ease | | spec "Flush" |

### Status row and toast

| Motion | Duration | Delay | Easing | Means | Firmware |
|---|---|---|---|---|---|
| A new problem: chip fades in | 500 | | CSS ease | "Something is wrong" | `status.rs:70-80` |
| Its word unfolds (width 0 → full) | 500 | | Standard | | `status.rs:63-66` |
| Its word fades in | 300 | | CSS ease | | `status.rs:67` |
| Icon blinks twice (1 → 0.35 → 1) | 2 × 1500 | | Ease-in-out per half | "Look here" | `status.rs:17-18, 127-136` |
| Word folds away (width → 0) | 500 | 3000 | Standard | "Noted; it stays as a mark" | `status.rs:14-15, 105-112` |
| Word fades out | 300 | 3000 | CSS ease | | `status.rs:96-103` |
| Problem cleared: chip fades out; the others re-centre | 500 | | CSS ease | | `status.rs:75` |
| Too many words for the row: icons alone plus one shared "Connection issues" word with the same unfold, blink and fold | | | | | `status.rs:19-20, 217-234` |
| Each appearance of Pull after launch: the existing problems announce once more | | | | | `status.rs:198-203` |
| Toast: the row fades out | 400 | | CSS ease | | `status.rs:251-264` |
| Toast: "3 shots synced" fades in and drops 10 pt into place | 400 / 500 | | CSS ease / Standard | "Your queued shots are on the server" | `status.rs:255-257` |
| Toast leaves the same way; the row comes back | 400 / 500 | 2600 | CSS ease / Standard | | `status.rs:153, 256-260` |

The firmware decides "crowded" by measuring every present word fully open
against the screen width minus 20 px a side (`status.rs:217-223`). On the
phone the row spans the screen under the Clean and Info buttons, so measure
against the width minus 16 pt a side.

A link that has not reported yet after launch is unknown, not missing. It
shows only once it reports a failure or after 15 s without an answer
(spec, "Problems"). Otherwise every launch would flash "Server offline".

### Sheets and navigation

| Motion | Duration | Delay | Easing | Means | Source |
|---|---|---|---|---|---|
| Sheet slides up / down | 450 | | Standard | | mockup `.sheet` |
| Screen behind scales to 0.94, moves down 8 pt, dims to 42 % opacity, corners round to 38 pt | 450 | | Standard | "This is on top of Pull; it's still there" | mockup `#app.back` |
| Full-screen state changes (Pull ↔ shot ↔ done ↔ flush ↔ cleaning) cross-fade | 500 | | CSS ease | | `lib.rs:55` |
| Tab bar hides for full-screen states: fades and moves down 20 pt | 400 | | Standard | | mockup `#tabs.hide` |
| Tab switch | system | | | | |
| Bean picked: muted check, then green check drawn in when the server stored it | 500 | ~450 (server) | CSS ease | "The hub will get it" | mockup `choose()` |
| …then the sheet closes and Pull plays the bag morph | | ~600 after green | | | mockup `choose()` |
| Edit saved: green check + "Saved" fades in in the nav bar, out after 2.2 s | 400 / 400 | 0 / 2200 | CSS ease | | mockup `saveEdit()` |

The hub firmware doesn't scale the screen behind the system center
(`BEHIND_SHRINK = 0` in `ui/src/lib.rs:609`: too slow on LVGL); it only dims
it by 80 % (`lib.rs:461`). The scale is the hub prototype's and iOS's
behaviour, and the phone keeps it. See [components.md](components.md#sheets)
for how this maps onto native sheets.

### Live Activity and Dynamic Island

WidgetKit doesn't run app animations in a Live Activity. The views are
re-rendered when the app pushes a new state, with the system's content
transitions; there is no repeating animation. So:

- The crema drop is drawn static in the Live Activity and the island. The
  breathing in the mockup can't be built. If it should still signal
  "running", keep the drop crema and the seconds moving, and let them say it.
- The running seconds use the system timer text (`Text(timerInterval:)` or
  the iOS 18 stopwatch format style), which counts on its own without app
  updates. Whether that can show tenths like the in-app clock needs a test
  on a device; if not, show whole seconds while running and the exact "28.6 s"
  once done.
- Latch, stop, yield and saved are state pushes. Use
  `.contentTransition(.numericText())` on the numbers and the default
  opacity transition on the label.

The island's expand and collapse is the system's animation; don't imitate
it.
