# Colour tokens

Source: `pull-hub/design/pull-design-spec.md` ("Colors", "Light palette") and
`pull-hub/ui/src/theme.rs`. The phone uses the hub's palette unchanged. Dark is
the design; light is the same design on warm paper, with every accent darkened
so it keeps its meaning.

## Asset catalog

Put each token in `Assets.xcassets/Colors/` as a colour set with an "Any"
(light) and a "Dark" appearance. Name them as below; SwiftUI then reads them
as `Color("Crema")`, or, with Xcode's generated symbols, as `Color.crema`.
The widget extension needs the same colour sets: put the catalog in a shared
target membership, or a small Swift package that both targets import.

| Asset name | Dark | Light | Role |
|---|---|---|---|
| `Background` | `#000000` | `#F4F1EA` | Screen background. Pure black in dark, so the OLED pixels are off. |
| `Text` | `#F2EEE7` | `#1C1A17` | Primary text, the big numbers, the drop outline on launch, filled rating drops, the filled "Save" pill. |
| `Muted` | `#8C877F` | `#6B665E` | Secondary text, units, hints, the countdown drop outline, a target that will not stop the shot, the stop pill's fill. |
| `Dim` | `#5F5C57` | `#8F897F` | Tertiary notes only: "Not logged", "Syncs when the server is back", "last synced 07:41", durations on the prep screen. |
| `Track` | `#1F1E1D` | `#E6E1D7` | The empty countdown drop under its outline. |
| `Hairline` | `#2E2D2B` | `#D9D3C8` | Pill borders, stepper borders, grab bars, empty rating drops, the paddle's cap and travel arc. |
| `Crema` | `#C9A97A` | `#9C7440` | A run in progress: the running-shot drop, the hold pill's fill and drop, finished cycle drops, the inner curve of the logo. Also "Due" on the Clean rows. |
| `Straw` | `#D6C08F` | `#8A6E2E` | Crema's counterpart in Brew mode: a filter brew in progress. The running dripper's drop, the hold fill (watch: Straw at 30 %), the live curve and the done strip, the Live Activity's dripper. |
| `Green` | `#A9C9A4` | `#4C7547` | Confirmed: saved on the server, the pick stored, latched ("Move the paddle back"), a cleaning run done, "3 shots synced". |
| `Amber` | `#E3A65B` | `#A85F16` | Problems only: status-row icons and words, refusal lines, amber dots in Info. |
| `Chamfer` | `#5A5752` | `#A39D93` | The chamfer line on the paddle drawing. |
| `DotInactive` | `#3A3936` | `#D2CCC1` | Empty cycle drops on the cleaning screen (firmware uses this, not `Hairline`: `clean.rs:81`). |
| `Card` | `#141413` | `#FFFDF8` | Sheet background, the bean card in shot detail, row press highlight, the rows of every Form and List (Settings, editors, sheets) on `Background`. Raised in both themes. |
| `CardBorder` | `#2A2927` | `#E3DDD2` | Card and field borders. |
| `SheetEdge` | `#211F1D` | `#E3DDD2` | The 1 pt top edge of a sheet (the mockup draws it darker than `CardBorder` in dark). |
| `Divider` | `#1A1918` | `#ECE7DE` | List separators, the tab bar's top line, the close button's circle. |
| `ToastBorder` | `#2E3A2C` | `#C9D8C5` | Border of the green "3 shots synced" pill. |

Contrast of the light accents on `#F4F1EA` (from the spec): text 15.4:1,
muted 5.0:1, dim 3.1:1 (notes only, as in dark), crema 3.7:1, green 4.7:1,
amber 4.3:1. Crema and dim are below 4.5:1, so neither may carry text a person
has to read to act. Crema text is allowed only for "Due · last one 9 days ago",
which repeats what the crema dot already says.

```swift
// One place that names them, so a typo is a build error.
extension Color {
    static let pullBackground = Color("Background")
    static let pullText = Color("Text")
    static let pullMuted = Color("Muted")
    static let pullCrema = Color("Crema")
    static let pullGreen = Color("Green")
    static let pullAmber = Color("Amber")
    // ...
}
```

Don't use `Color.primary`, `.secondary` or the system grouped backgrounds
anywhere. They are blue-grey and would break the warm palette. A grouped
Form or List hides its scroll background and puts `Background` behind it
and `Card` under its rows: `PullForm { … }`, or `.pullForm()` plus
`.pullRows()` (`PullStyle.swift`). `listRowBackground` set on the Form
itself reaches no row; it has to sit on the content. Set
`.tint(.pullText)` on the root view, so system controls (toggles, text
cursors, swipe actions) pick up the text colour instead of system blue.

## What each colour means, and where it may not appear

The rule from the spec holds on the phone: a colour is a statement. If the
statement is false, the colour is wrong.

**Crema means "running".** A shot or a cleaning run is happening, or the hold
you are doing will start one. It is never decoration: no crema headings, no
crema selection states, no crema links. Exceptions, each with a reason: the
inner curve of the drop logo (the brand mark), the detergent specks in the
blind basket drawing (they are detergent, drawn in the run colour so the prep
screen reads as part of the run), and "Due" on a Clean row (quiet, not a
problem, so it can't be amber).

**Straw means "brewing".** The same statement as crema, in Brew mode: a
filter brew runs, or the hold you are doing will start one. Wherever Pull
draws crema for "running", Brew draws straw (the views read the
`pullAccent` environment value, set once by each mode's screen). Like
crema, never decoration, never text a person has to read to act (it is
3.8:1 on paper in light). Green and amber are the same in both modes.

**Green means "confirmed by the other side".** The server stored it, the
ShotStopper latched, the program finished. A shot saved only on the hub or on
this phone gets a muted check, never green. A local action the user just took
(a toggle, a stepper tap) is not green: nobody has confirmed anything yet.
Green never marks a "connected" state either; Info shows green dots next to
working links, and that is the one place.

**Amber means "something needs attention".** Only problems that affect the
next shot (ShotStopper, scale, server) and refusals of a command. Never for a
warning about the user's own data ("No note"), never for a due cleaning (that
is crema), never as an accent. When everything works, no amber pixel is on the
screen. An empty status row is the "all is well" state; there is no green
"connected" badge.

**Text vs. muted on the target.** The big target number is `Text` when the
next shot will stop at it, `Muted` when it won't (manual next shot, no scale,
no ShotStopper). The number stays visible either way; only the colour says
whether it is enforced (`ready.rs:286-287`).

**Dim** is for notes you can skip. Never for anything you can tap.

**Hairline** is structure: borders and empty states. A hairline element never
carries meaning on its own.

## Dynamic Island and Live Activity

The Dynamic Island is black hardware. Its content uses the dark values in
both appearances: crema `#C9A97A` (straw `#D6C08F` for a brew), green `#A9C9A4`, text `#F2EEE7`, muted
`#8C877F`. Resolve the asset colours in dark by forcing the colour scheme on
the island views instead of keeping a second set of hex values:

```swift
DynamicIslandExpandedRegion(.leading) {
    RunSummary(state: context.state)
        .environment(\.colorScheme, .dark)   // the island is always black
}
```

The lock-screen card is drawn dark in the mockup in both appearances (`Card`
dark at 92 % with a `CardBorder` dark edge). The notes only fix the island, so
this guide keeps the card dark too: it sits on a wallpaper, not on the app's
paper, and the crema drop and green check need the dark values to read. Set it
with `.activityBackgroundTint(Color(red: 0.078, green: 0.078, blue: 0.075).opacity(0.92))`
and the dark colour scheme as above. Revisit this if the light card looks
wrong on light wallpapers on a device.

## Dark and light on the phone

The app follows the iPhone's appearance. There is no switch in the app (Info
shows "Appearance: follows the iPhone"). The hub's Auto mode by sunrise
doesn't apply. Fades that go to black in dark go to paper in light, as on the
hub: the sheet's dimmed background, cross-fades between screens.

Images keep their colours in both themes: the bag cutouts are the same image
in light and dark (spec, "The bag while choosing").

## Watch and iPad

The iPad uses these tokens unchanged, in both appearances. The watch is
dark only and uses the dark values, with its own Always-On rules; see
[watchos.md](watchos.md#tokens).
