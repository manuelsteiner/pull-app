# iPadOS

The iPad has the iPhone app's features, nothing more, laid out so the
counter-side screen and the history are visible at once. The type scale,
tokens and motion are the iPhone's; only the arrangement changes.

Agreed with the mockup thread (`pull-ipad-prototype.html`, drawn at the
11-inch iPad, 1194 × 834 landscape and 834 × 1194 portrait, 30 Nov 2026).

## Size classes and columns

Decide by the horizontal size class first, then by the window's width.

| Window | Size class | Layout |
|---|---|---|
| Full screen landscape, or a wide Stage Manager window (from about 1100 pt) | regular | three columns: **Pull** 375 · **Shots** list 320 · shot detail (the rest) |
| Portrait, half split, medium Stage Manager windows | regular | two columns: **Pull** 375 · **Shots**; the detail pushes in over the list in the Shots column |
| Slide Over, a third of a split, narrow Stage Manager windows | compact | the iPhone app exactly, with its tab bar and sheets |

```swift
NavigationSplitView(columnVisibility: $columns) {
    PullScreen()            // 375 pt, the iPhone's Pull screen unchanged
        .navigationSplitViewColumnWidth(375)
} content: {
    ShotsList()
        .navigationSplitViewColumnWidth(320)
} detail: {
    ShotDetail()
}
```

There is no sidebar of section names: with two sections, the sections are
the columns. The Pull column is never hidden in regular width; it is the
reason the app is open on a counter.

The Pull column is the iPhone's Pull screen unchanged: status row, tag,
bean, target, dial-in line, the bottom slot with the hold pill. Clean and
Info stay as its top corner buttons.

## Running shot and done

They take over the Pull column only, at the iPhone's sizes. The Shots
columns stay usable next to them (scroll, open a shot, edit last night's
note). The phone's rule "the run takes over from anywhere" becomes "the run
takes over the Pull column, and closes whatever covers it": an open popover
or sheet closes when a run starts, as on the phone.

The done screen's pull curve uses the iPhone values (272 × 70 pt). When the
done screen ends, the new shot appears at the top of the Shots list (the
list's insert animation, no extra highlight).

In compact width they take over the whole window, as on the iPhone.

## Popovers and sheets

Regular width uses popovers where the content is a short choice anchored to
something on screen, and sheets where it is a task with steps or text entry.

| Content | Regular width | Compact |
|---|---|---|
| Next bean (bean picker) | popover from the bean name, 320 wide, up to 560 tall, scrolls | sheet |
| Target | popover from the target number, 320 wide | sheet |
| Info | popover from the Info button, 360 wide | sheet |
| Clean (list → prep → hold → run) | sheet (form sheet) | sheet |
| Edit shot | sheet (form sheet) | sheet |
| Bean trends | pushed in the detail column | sheet |
| Machine (when the iPhone app gets it; notes) | a panel 380 wide sliding over the Shots columns from the right | sheet |

Use `.popover` with `.presentationCompactAdaptation(.sheet)` so one
definition does both. Popovers use the `Card` background
(`.presentationBackground(Color.pullCard)`), no header row and no close
button: a tap outside closes them. A pick in the bean popover closes it
when the server stored the pick (the check turns green first), as the sheet
does.

Behind a popover nothing scales or dims. Behind a form sheet iOS dims; it
doesn't scale. The iPhone's 0.94 scale doesn't apply on the iPad.

The Machine panel follows the watch's rule: Bluetooth only, a brief
connection with the token from pull-web while the panel is open and never
during a shot; out of reach "Looking for the Micra", the last values at 0.6
opacity, the controls disabled ([watchos.md](watchos.md#machine)). Under the
status line in that state, a small `Muted` link: "Away from the machine? Use
PULL on the web". Remote control (preheating on the way home, the on/off
schedule) stays on pull-web's machine page; the app has no cloud route (the
user, 30 Nov 2026; the same rule on the iPhone).

## Shot detail with room

The detail column is the iPhone's shot detail, using the width:

- The weight curve takes the column's width (at least 480 pt) and 260 pt of
  height. Axis labels 12 pt `Dim`.
- From a 700 pt detail column, "This shot" and "Same bean" sit side by side
  (two charts, each at least 340 pt wide) instead of the segmented control.
- Under the charts, the label/value rows go into two columns (Dose, Grind,
  Ratio | Started from, Ended, Rating) when the column is 700 pt or wider.
- Bean trends open in the detail column (Back returns to the shot), with
  the three charts side by side from 900 pt.

## Pointer

- Rows, buttons, segments, rating drops: `.hoverEffect(.highlight)`, which
  lifts a `Card`-coloured shape under the pointer. Never crema on hover:
  crema means a run.
- The hold pill: click and hold fills it like a finger; hover only shows the
  highlight. No hover state changes the pill's border.
- Charts: the readout ("13.5 s · 10.9 g · 2.0 g/s") follows the pointer
  while it hovers over the chart, without a press and without a haptic;
  leaving the chart restores the legend. Touch keeps the long press.
- Links that open something (the bean card, "Grind, dose, note") get the
  highlight too.

## Keyboard

With a hardware keyboard, shortcuts appear in the ⌘ overlay:

| Keys | Does |
|---|---|
| ⌘1 | focus Pull |
| ⌘2 | focus Shots |
| ↑ ↓, Return | move in the Shots list, open the shot |
| ⌘E | Edit the shown shot |
| ⌘B | Next bean (bean picker) |
| 1–5 | rate, on the done screen and in shot detail (the current value again clears it) |
| Esc | close the popover, sheet or panel |

No key starts or stops a shot or a cleaning run, on purpose: a run is a
held gesture so it can't happen by accident, and a key press is exactly
that accident. The same goes for the machine's Power.

## Haptics, Live Activity, Bluetooth

- iPads have no Taptic Engine for these feedback generators; the calls do
  nothing, and the screen carries every meaning already.
- The iPad has no Dynamic Island, and whether a Live Activity shows on its
  lock screen needs checking on a device. The iPad design doesn't rely on
  either: it is open on the counter when it's used.
- Core Bluetooth works as on the iPhone; the background rules and the
  ShotStopper handover are in `pull-app-notes.md` (iPadOS section).
