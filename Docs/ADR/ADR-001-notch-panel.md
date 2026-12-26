# ADR-001: Build the Notch Panel Directly with NSPanel

- Status: Accepted
- Date: 2026-12-25
- Related items: S0-01, S0-02, S0-03, CORE-01, CORE-02

## Measurement Environment

| Item | Value |
|---|---|
| Device | MacBook Pro (Mac17,2, Apple M5) |
| macOS / Xcode | 27.3 / 27.3 |
| Screen | 1512×982pt, scale 2 |
| Notch | x 663.5 to 848.5, width 185pt, height 32pt |

## Decision

Implement `NSPanel` directly instead of using DynamicNotchKit.

| Criterion | DynamicNotchKit 1.1.0 | Direct Implementation |
|---|---|---|
| License / supported OS | MIT / macOS 13 or later | Not applicable / macOS 27 or later |
| Keyboard focus | The panel's `canBecomeKey` is always `true` | `true` only while pinned |
| Window level | `.screenSaver` | `.statusBar` |
| Dependencies | The package and swift-docc-plugin | None |

The license and supported OS are not obstacles. PRD CORE-02 requires keeping the current app when focus is not needed, and a Drop state has to be added later. Controlling these two directly was judged simpler than fitting them to the library.

## What Was Confirmed

- `NSWindow` rounds coordinates down to integers. A window starting at 663.5 moved to 663, leaving 0.5pt empty on the right side of the notch. The idle area is widened outward to integers: x 663, width 186pt.
- `.nonactivatingPanel` does not change the frontmost app or the app that owns the menu bar, even when it takes keyboard focus. `NSApp.isActive` becomes `true` in this case, so it cannot be used to tell whether the app is active.
- Taking the panel off screen with `orderOut` and bringing it back releases keyboard focus.
- The idle panel is almost the same size as the notch, so it does not cover menu bar items. The expanded panel (480×160pt) covers about 147pt of the menu bar on each side of the notch.
- In a 20-second measurement of the Release build, CPU time grew by 0.01 seconds and RSS was about 79MB. This does not replace the 10-minute measurement in the PRD.

## Limitations

- A panel expanded by hover has no keyboard focus, so it cannot receive Esc. Watching keys globally needs an extra permission, so the hover state closes when the pointer leaves, and Esc is supported only while pinned.
- The panel is not shown on screens without a notch. External monitor support is handled in CORE-06.
- There is no expansion animation. It is handled in CORE-07 together with the Reduce Motion setting.

## Checked with Real Input

Automated tests verified the panel by sending it events directly. The user checked real pointer input on 2026-12-25. Whether the menu bar coverage is a problem will be judged through use.

- [x] The panel expands and closes as the pointer enters and leaves the notch
- [x] Hover holds at the very top edge of the screen
- [x] After closing with Esc over the notch, the panel does not expand again
- [x] After closing, you can type in the original app right away
- [ ] The menu bar items covered by the expanded panel are not an inconvenience
