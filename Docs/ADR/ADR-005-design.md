# ADR-005: Layout of the Expanded Notch

- Status: Accepted, revised 2026-12-26 after user feedback
- Date: 2026-12-25
- Related items: CORE-01, CORE-07, redesign request

## Decision

Place the tabs and the pin button on either side of the notch, and use the whole area below the notch for the module.

- The background starts as black continuous with the notch and gets lighter toward the bottom. Cards are separated only by a thin border and a faint fill.
- Each screen has exactly one largest element, such as the remaining time, the album art, or today's date.
- Each module has one color, used only for progress, rings, and primary buttons. Settings can switch everything to a single color.
- Colors, type, and button styles are defined only in `UI/Theme.swift`.
- A module's area is at least 608x212 and grows with the panel size setting.

## What Was Used as Reference

At the user's request, the demo on the public page [notchy.dev](https://notchy.dev/) was captured with REA, and only its layout, proportions, and information hierarchy were analyzed. In line with the PRD's non-goals, no source, images, icons, text, or branding were taken, and the screens were built from scratch with SwiftUI and SF Symbols.

| Observation | How It Was Applied |
|---|---|
| Tabs and buttons sit on either side of the notch | Same placement. With 10 modules, names appear on tabs only when there is room |
| Content fills the panel as cards | Each module uses 1 to 3 cards |
| Gray is the base, and color appears only on status | Module colors are used only for status and primary buttons |
| The first screen is a home that gathers several features | The user decided to add this on 2026-12-25. The Home tab shows up to 5 module summary cards |

## Home Tab

Each module draws its own card with `homeCard`, and Home only lays them out in the order of the enabled modules. The rule that modules do not reference each other still holds. Turning a module off removes its card.

When Home opens, it only refreshes the content with `willShowHomeCard()`. To avoid several permission prompts at once, it does not ask for permissions here; they are requested when the matching tab opens.

## Album Cover

The default is artwork drawn by the app, because the PRD requires external transmission to be off by default. When turned on in Settings, only covers are downloaded from Spotify's image servers.

## Controls and Charts

Added on 2026-12-26 after the user found the volume bar needlessly thick.

- A control is as heavy as its job. The volume track is 5 pt with a round thumb and grows to 8 pt under the pointer; the number above it is the largest element, not the bar.
- Do not enlarge a control to fill empty space.
- Put a control inside the thing it changes. Sound lists the output devices in one column, and only the device in use is open, with its volume inside. Choosing another device moves the sound and the open row together.
- A value that changes over time gets a line of its recent history (`Sparkline`). MyNotch measures only while the panel is open, so the line starts again each time.
- A chart shows its exact values under the pointer, not only in a tooltip.

Added on 2026-12-28 for v1.2.0.

- The timer ring is a dial: one turn is 60 minutes, or the whole length when the timer is longer. The arc therefore shows time rather than a percentage, and it stays in place when the timer starts. The Home card keeps showing the share that is left.
- A volume bar reacts only to a scroll that starts over it. When a list scrolls and a bar passes under the pointer, the volume must not jump. Momentum after the fingers lift is ignored.
- The Calendar timeline covers 08:00 to 20:00 and widens only to fit an event or the current time. The list below it stays the main content.
- A vertical list fades the edge where rows are cut off (`fadesCutEdges()`), so it is clear that it scrolls. The fade goes away at the end of the list.
- When one module compares two sources, the first keeps the module color and the second is gray (`AITool.codexColor`). Red is only for a limit with 20% or less left, together with a warning symbol. Limits always show what is left, never what is used.
- ⌘Q does nothing in MyNotch. The panel can hold the keyboard while another app looks active, so quitting is possible only from a menu.

## How to Check

`Tests/Gallery*.swift` draws the actual notch screens offscreen and saves them as PNGs. Some controls drawn by AppKit, such as sliders, may look different from the real thing, so check them again in the running app.
