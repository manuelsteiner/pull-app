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

## Later: watchOS and iPad

On the watch, map the same events to `WKInterfaceDevice.current().play(_:)`:
`.click` for the hold start and selection, `.start` for the fill, `.success`
for latch and done, `.failure` for a refusal. The watch makes sound for some
of these unless the watch is silenced, so check each one on the device
against the no-sound rule. iPads have no Taptic Engine for these
generators; the calls do nothing there, and the screen alone has to carry
the meaning, which it already does.
