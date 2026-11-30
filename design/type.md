# Type

Spec rule: one sans-serif family, two weights (regular and medium, 500),
tabular numbers for every changing number, units on the number's baseline.

## Family: SF Pro

The phone uses the system font, SF Pro, in `.regular` and `.medium`.

The spec doesn't name a family. The hub's firmware bundles Inter
(`ui/src/fonts.rs`) because a microcontroller has no system font, and the
hub prototype and this app's mockup both render in `-apple-system`, which is
SF Pro on an iPhone. So the phone is already designed in SF Pro, and Inter
on the hub is the stand-in, not the other way round.

Reasons to stay with SF Pro rather than bundle Inter:

- The Live Activity and the Dynamic Island sit next to the system clock and
  other apps' activities. SF Pro there looks native; Inter would look like a
  web view.
- SF Pro switches between its Text and Display optical sizes at 20 pt by
  itself. The 96 pt clock gets the tight Display spacing, the 13 pt status
  words get the open Text spacing. Inter has one cut.
- Dynamic Type, `.monospacedDigit()`, and the bold-text accessibility setting
  work without extra code.
- Nothing to license, bundle or keep in sync between three targets (app,
  widget extension, later watchOS).

The cost: the digits are not identical to the hub's. Inter's 1 and 7 are a
little narrower and its 4 is open. Side by side on the counter nobody will
compare them, and the layout rules (sizes, weights, baselines, tracking)
carry the family resemblance.

Use `.medium`, never `.semibold` or `.bold`. If the user turns on Bold Text,
iOS steps both weights up by itself; don't fight it.

## Type scale on the phone

Sizes in points, from `pull-app-prototype.html`. The hub column gives the
spec's prototype px (multiply by 1.53 for the hub's display px), so the role
is clear. Colours are token names from [tokens.md](tokens.md).

| Role | Hub (proto px) | Phone (pt) | Weight | Colour | Used in |
|---|---|---|---|---|---|
| Big number | 56 | 96, tracking −2 % | regular | Text or Muted | Ready target, running clock, done time, seconds left while cleaning |
| Big number, secondary | | 80, tracking −2 % | regular | Text | Target sheet, shot detail |
| Unit next to a big number | 18 | 30 (26 at 80) | regular | Muted | "g", "s" |
| Large title | | 34, tracking −1 % | medium | Text | Shots tab |
| Bean name | 20 | 30 | medium | Text | Ready |
| Done title (cleaning) | 17 | 22 | medium | Text | "Backflush done" |
| Sheet title | | 20 | medium | Text | "Next bean", "Target", "Clean", "Info", "Edit shot" |
| Row title | | 17 | medium | Text | Bean picker rows, Clean rows |
| Pill label | 12 | 17 | regular | Muted, Text while held | Hold pills, "Save", "Done" (those two medium) |
| Done details | 13 | 17 | regular | Muted | "36.2 g, Kiamba Ridge" |
| Body | 12 | 16 | regular | Text or Muted | Origin, "18 g in · grind 2.5", detail rows, shot row bean |
| Hint, bottom line | 12 | 15 | regular | Muted (Amber for refusals) | "Manual: stop with the paddle", running-shot label, "Saved" |
| Secondary row text | | 14 | regular | Muted | Roaster, "36.2 g · 07:42 · grind 2.5", Clean descriptions |
| Status word, toast | 11 | 13 | regular | Amber, Green | "Server offline", "3 shots synced" |
| Small caps tag | 11, +0.08 em | 12, +0.08 em | regular | Muted | "Picked on this phone", "From the hub", section headers |
| Dim note | 11 | 13 | regular | Dim | "Syncs when the server is back" |
| Logo word | 14, +0.35 em | 17, +0.35 em | regular | Text | "PULL" on launch |
| Tab label | | 11 | regular | Muted, Text when current | "Pull", "Shots" |

Live Activity sizes are in [components.md](components.md#live-activity-and-dynamic-island).

A shared definition keeps this in one place:

```swift
enum PullFont {
    static let big = Font.system(size: 96, weight: .regular).monospacedDigit()
    static let bigUnit = Font.system(size: 30, weight: .regular)
    static let beanName = Font.system(size: 30, weight: .medium)
    static let hint = Font.system(size: 15, weight: .regular)
    static let tag = Font.system(size: 12, weight: .regular)
    // ...
}
```

### Dynamic Type

The hub has one fixed layout; the phone has to respect the text size setting
where it can.

- Lists and sheets (Shots, shot detail, bean picker, Clean, Info, Edit shot)
  scale. Define their sizes with `@ScaledMetric(relativeTo: .body)` (or pick
  the nearest text style and accept a point of difference) and let rows grow.
- The full-screen states (Pull, running shot, done, cleaning run) are
  composed around one big number. Scale the text around it, but cap those
  screens with `.dynamicTypeSize(...DynamicTypeSize.xxxLarge)`, and don't
  scale the 96 pt number at all: it is already the largest thing on screen.
- Never use `.minimumScaleFactor` on a changing number: the clock would
  change size between 9.9 and 10.0.

## Tabular numbers

Every number that changes while you look at it is tabular, so the digits
don't shift sideways: the clock, seconds left, the target and the stepper,
yields, the list times, the Live Activity seconds, "downloading 40%".

```swift
Text(clock, format: .number.precision(.fractionLength(1)))
    .font(PullFont.big)          // already .monospacedDigit()
```

`.monospacedDigit()` only fixes the digits. With one decimal and no sign
that is enough; keep the decimal separator fixed by formatting with the
user's locale once, not by mixing "." and ",".

## Units on the baseline

Units ("g", "s") are smaller, muted, and sit on the number's baseline,
never centred on it (spec, "Typography"). The firmware places both texts on
one baseline with a 4 px gap at hub scale (`common.rs:68-79`). On the phone
use a baseline-aligned stack:

```swift
HStack(alignment: .firstTextBaseline, spacing: 4) {
    Text(target, format: .number).font(PullFont.big)
        .foregroundStyle(enforced ? Color.pullText : Color.pullMuted)
    Text("g").font(PullFont.bigUnit).foregroundStyle(Color.pullMuted)
}
.accessibilityElement(children: .combine)   // VoiceOver: "36 g"
```

Centre the whole stack on the screen, number and unit together, the way the
firmware centres `NumberUnit` (`common.rs:71-79`). The number alone is not
centred.

The same applies to small pairs ("36.2 g" in lists, "17 days off roast"):
when the number and unit share one size, a plain space inside one `Text` is
enough. The stack is only for two sizes.

## Small caps tags

The hub's "small caps" are capital letters at the small size with 0.08 em of
tracking, not true small capitals. Keep the strings in sentence case in code
and in localisation, and uppercase them in the view:

```swift
Text("Picked on this phone")
    .font(PullFont.tag)                 // 12 pt regular
    .tracking(12 * 0.08)                // 0.96 pt
    .textCase(.uppercase)
    .foregroundStyle(Color.pullMuted)
```

VoiceOver reads the sentence-case string, not letter by letter. Don't use
`Font.smallCaps()`: it gives SF's real small capitals, which look heavier
next to the hub's tags.

Tags: "Picked on this phone", "New bag", "Pulled today", "Pulled yesterday",
"Pulled 4 days ago", "From this phone", "From the hub", section headers in
lists ("New bags", "Pulled", "Today"), the cleaning titles ("Backflush"),
"Flush" on the flush screen (15 pt there, as the hub's 13 px title).

## Watch and iPad

The iPad uses the iPhone's scale unchanged (chart axis labels in shot
detail 12 pt). The watch uses SF Compact with its own scale for 41, 45 and
49 mm; see [watchos.md](watchos.md#type).
