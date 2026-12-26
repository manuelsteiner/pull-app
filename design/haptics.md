# Haptics and sound

The motion rule applies to touch too: a haptic means something happened that
you would want to feel without looking. Most of the time your eyes are on
the cup, not the phone. A haptic never decorates a tap that already shows
its result under your finger, and the phone never makes a sound.

## Events

Use SwiftUI's `.sensoryFeedback(_:trigger:)` where a view owns the event;
use `UIImpactFeedbackGenerator` / `UINotificationFeedbackGenerator` where
timing matters (the hold pill), so the generator can be prepared at touch
down.

| Event | Haptic | SwiftUI | UIKit | Why |
|---|---|---|---|---|
| A hold starts (touch down on any hold pill) | Light tick | `.impact(weight: .light)` | `UIImpactFeedbackGenerator(style: .light)` | "The pill has you; keep holding" |
| The hold pill fills | Medium impact | `.impact(weight: .medium)` | `UIImpactFeedbackGenerator(style: .medium)` | "Sent." The one strong tap |
| Latch: "Move the paddle back" turns green | Success | `.success` | `UINotificationFeedbackGenerator`, `.success` | Safe to let go, felt with the hand on the paddle |
| A shot ends (done screen appears) | Success | `.success` | `.success` | The shot stopped at the weight |
| A cleaning program ends | Success | `.success` | `.success` | |
| The server stored a bean pick (check turns green) | Success | `.success` | `.success` | Confirmed by the other side |
| An edit is saved on the server ("Saved" in the nav bar) | Success | `.success` | `.success` | Same. "Saved on this phone" or "Waits for the hub": none |
| A refusal shows in amber ("Move the paddle back first", …) | Warning | `.warning` | `.warning` | The command did not run |
| A refusal on the Clean prep screen | Warning | `.warning` | `.warning` | |
| Picking a row in the bean list, a Clean row | Selection | `.selection` | `UISelectionFeedbackGenerator` | |
| A rating drop | Selection | `.selection` | same | |
| The target stepper, each step | Selection | `.selection` | same | |
| Switching tabs | Selection | `.selection` | same | |
| "Manual next shot" on or off | Light impact | `.impact(weight: .light)` | `.light` | A toggle with a consequence for the next shot |

```swift
// The hold pill: prepare at touch down so the fill tap lands on time.
let fillTap = UIImpactFeedbackGenerator(style: .medium)

func pressBegan() {
    UIImpactFeedbackGenerator(style: .light).impactOccurred()
    fillTap.prepare()
}
func pillFilled() { fillTap.impactOccurred() }
```

### Brew

| Event | iPhone | Watch | Why |
|---|---|---|---|
| A brew starts (hold filled, the first pour of an armed brew, the scale's own button) | Medium impact | `.start` | The clock runs. An armed start comes while you pour, eyes on the kettle |
| A brew stops (the hold, or the scale's own button) | Medium impact and the hub's `success.wav` | `.success` only (the hold plays no `.stop` of its own) | One cue for the end: the melodic chime the watch plays for a finished shot |
| A recipe step comes due (not the one at 0:00) | Core Haptics: three strong taps and a short buzz; optional `resolved.wav` ("Sound for brew steps" in Settings, off by default) | `.notification` | "Pour to 150 g now": the phone lies on the counter, so one impact was too faint |
| A mark (bloom, first drip, press, drawdown) | Selection | `.click` | |
| The server stored the brew (check turns green) | Success | none (the stop already chimed) | As for shots |
| An armed brew gave up (no pour in two minutes, the scale went away) | Warning | `.failure` | Nothing was recorded |
| The smart kettle stops heating and is ready (ready screen showing, wrist up) | The hub's `success.wav` (`PullCue.success`) | `.success` | The hold is back: as Pull's cue when the Micra is ready |

**A step on the watch while a brew runs on the iPhone.** The watch app in
front buzzes `.notification` itself through the mirror (BrewMirrorScreen).
Otherwise the step's Live Activity update carries an alert
(`Activity.update(_:alertConfiguration:)`, title the brew's method, "Pour
over", body the step line, "Pour to 150 g"; Apple uses both on the watch
only), so the watch buzzes with the Smart Stack card even when Pull isn't
open there. Only for a step that buzzes on the phone (not 0:00), never for
weight updates, the scale lost or back, the end, or shots. One alert per
step: a step's update waits for the one in flight instead of being dropped
(BrewActivityQueue, `check-brew-step-alerts`). When `WCSession.isReachable`
says the watch app is running, the step goes without the alert so it buzzes
once. The alert's sound is a 0.2 s silent file (`BrewStepSilence.caf`), so
the iPhone's step sound stays with "Sound for brew steps"; the phone's
haptic is unchanged. iPad: no Live Activity, no watch, nothing changes.

The brew and shot done sounds on the iPhone and iPad are the hub's
`success.wav`, played ambient so they follow the silent switch. This is
the one exception to "no sound" for Brew, as it already was for shots
this phone records (OwnedPullControls `playCue`).

## No haptic

On purpose, so the ones above keep their meaning:

- The shot screen appearing after a phone start: the fill already confirmed
  the hold.
- A shot starting from the paddle or the hub. The person who started it
  knows.
- A flush (paddle run under 8 s): nothing happened worth noting.
- Cleaning phase changes ("Water on" ↔ "Pause") and cycle steps.
- Problems appearing in the status row. They inform and never block, and
  the phone may be in a pocket. A problem that blocks a command shows up as a
  refusal, and that gets the warning.
- "3 shots synced", sheets opening or closing, navigation, opening a shot,
  expanding the Dynamic Island, the bag morph, the countdown running out.
- The hold pill running back when let go early.

## No sound

The phone stays silent: no `AudioServicesPlaySystemSound`, no `AVAudioPlayer`,
no Core Haptics patterns with audio events. The hub decides about sound (see
"Idea for later: sound" in the spec); two devices chiming for one shot would
be one too many. `UIFeedbackGenerator` and `.sensoryFeedback` make no sound
and respect the system's haptics setting, so nothing else is needed.

## watchOS

The watch is where haptics matter most: the wrist feels them while the eyes
are on the cup, and the watch can tell you the shot latched or finished
without you looking at all. Use `WKInterfaceDevice.current().play(_:)`, or
`.sensoryFeedback` (which maps to the same Taptic patterns on the watch).

| Event | `WKHapticType` | `.sensoryFeedback` | Why |
|---|---|---|---|
| The hold fill appears (150 ms after touch down, not at touch down) | `.click` | `.impact(weight: .light)` | "The screen has you; keep holding". At touch down a tap would click too |
| The fill covers the screen (start or stop sent) | `.start` (start), `.stop` (stop) | `.start` / `.stop` | "Sent", and which way |
| Latch: "Move the paddle back" turns green | `.success` | `.success` | Safe to let go, felt with the hand on the paddle |
| A shot ends (done screen) | `.success` | `.success` | The shot stopped |
| A cleaning program ends | `.success` | `.success` | |
| The pick or a machine change is confirmed | none | | the screen shows it; the Crown already clicked |
| A refusal in amber | `.failure` | `.error` | The command did not run |
| Crown detents (beans, target, rating, coffee temperature) | the system's own | | `isHapticFeedbackEnabled: true`; the app adds nothing |
| Taps on rows and toggles | `.click` | `.selection` | |
| "Asking your iPhone…" resolves | none | | |
| Problems appearing, cleaning phase changes, the countdown ending | none | | as on the phone |

**Wrist down.** The latch and done haptics matter most when the screen is
off. They play only if the app still runs when the event arrives (notes,
watchOS section). If the watch follows the shot through a notification or
the Smart Stack instead, the haptic is the system's notification haptic,
not these.

**Sound.** The watch's Taptic patterns can come with a short system sound
when the watch isn't in Silent Mode, and the app can't play the haptic
without it. So on the watch the no-sound rule becomes: the app plays no
sound of its own, and its haptics follow the watch's Silent Mode like every
other app's. That is the one place PULL can make a sound, and the user
controls it from the watch.

## iPad

iPads have no Taptic Engine for these generators; the calls do nothing,
and the screen alone carries the meaning, which it already does. A
trackpad's click is the system's.
