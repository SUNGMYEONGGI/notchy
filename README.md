<p align="center">
  <img src="site/icon.png" width="72" height="72" alt="MyNotch app icon">
</p>

# MyNotch

A personal macOS app built with SwiftUI and AppKit. It expands the MacBook notch into 16 local modules for music, files, clipboard history, timers, notes, calendar, tasks, system stats, workspaces, developer and research tools, usage logs, habits, and automation.

Repository: `notchy` · App name: `MyNotch` (working title) · Showcase: https://sungmyeonggi.github.io/notchy/

## What's Included

The tab bar on the left side of the notch shows up to 10 modules and puts the rest in the `…` menu. You can reorder or disable modules in Settings. Both English and Korean UI languages are supported (`Settings > General > Language`: Match System, English, Korean).

| Module | Features |
|---|---|
| Home | Summary cards for Media, Timer, Calendar, Tasks, System, Usage, and Life. Click a card title to open its tab. |
| Media | Spotify track metadata, progress bar, playback controls, and optional album artwork. |
| Files | Drag-and-drop shelf with drag-out support, PDF merge/split/extract/rotate, image conversion, resizing, and Vision OCR. |
| Clipboard | Searchable clipboard history, pinning, snippets, retention rules, and app exclusions. |
| Timer | Countdown timer, Pomodoro mode, finish alerts, and focus-time logging to Usage. |
| Notes | Auto-saving notes with search, pinning, and export. |
| Calendar | Today's events, in-progress highlight, meeting links, and system notifications. |
| Tasks | Checklist, D-day countdowns, optional Apple Reminders sync, and completion logging to Usage. |
| System | Battery, CPU, memory, network throughput, and Keep Awake. |
| Sound | Volume, mute, and output device picker. |
| Workspace | App/folder/file/URL profiles, quick launcher (substring and Hangul `chosung` search), and optional window layout restore. |
| Developer | Read-only Git status, local port viewer with kill confirmation, terminal/SSH shortcuts, and local Docker status. |
| Research | Projects with time-zone and AoE deadlines, PDF bookmarks, BibTeX/Zotero CSL JSON import, local LaTeX builds, and log parsing. |
| Usage | Active app time, idle detection, focus and completed-task totals, daily/weekly reports, and CSV export. |
| Life | Habit check-ins and weekly completion rates, spending log, monthly budget, subscription reminders, and EMOM/AMRAP/interval timer. |
| Automation | Schedule, app-switch, folder-change, and device-event rules with a kill switch, cooldowns, dry-run, confirmation gate, auto-pause, and redacted logs. |

## Getting Started

Build and run the Debug app:

```bash
xcodebuild -scheme MyNotch -destination 'platform=macOS' -derivedDataPath build build
open build/Build/Products/Debug/MyNotch.app
```

Requirements: macOS 27 or later, Xcode 27, and a MacBook with a notch.

### Install

Install the Release build into `/Applications`:

```bash
Scripts/install.sh
open /Applications/MyNotch.app
```

Quit the running app from the menu bar before updating. `Scripts/install.sh` removes the old bundle, copies the new build, and checks the signature with `codesign --verify --strict`.

## Usage

Hover over the notch to open the panel, or click an empty area to pin it.

| Action | Behavior |
|---|---|
| Hover over the notch | Opens the panel and closes it when the pointer leaves |
| Click empty space or pin button | Pins the panel open and takes keyboard focus |
| Drag files onto the notch | Adds file bookmarks to Files; originals stay in place |
| ⌘1 to ⌘9, ⌘0 | Switches among the first 10 tabs while pinned |
| Right-click a tab | Pins or unpins that tab as the default opening tab |
| Global shortcuts | Registers expand/collapse and launcher hotkeys under Settings > Shortcuts |
| Esc or click outside | Closes a pinned panel |
| Menu bar icon | Opens or hides the notch, pauses per-app switching, toggles Launch at Login, opens Settings, or quits |

### App Tabs, Shortcuts, and Backup

- **App Tabs:** Map a frontmost app's Bundle ID to a default tab or lock one tab under Settings > App Tabs. MyNotch checks the active app when you open the notch and does not poll in the background.
- **Shortcuts:** `HotKeys` uses the Carbon global hotkey API. macOS sends only the combinations you register, so MyNotch reads no other keys and needs no Accessibility permission.
- **Backup & Restore:** Export data and preferences to a `0700` folder under Settings > Data. Restores run on the next launch before modules start and keep existing data in a sibling folder labeled `"복원 전"`.

### Permissions

MyNotch asks for a permission when you first use a feature that needs it. Denying one leaves the other modules working, and Home asks for none.

| Permission | Module | When Requested |
|---|---|---|
| Automation (Spotify) | Media | Opening Media while Spotify runs |
| Calendar | Calendar | Opening Calendar for the first time |
| Reminders | Tasks | Enabling Reminders integration |
| Notifications | Timer, Calendar | Starting a timer, or opening Calendar after granting Calendar access |
| Paste from Other Apps | Clipboard | Clicking Start Recording |
| Accessibility | Workspace (optional) | Turning on window layout restore for a profile |

### Data & Privacy

Data stays in `~/Library/Application Support/MyNotch`.

- Folders use `0700` permissions and files use `0600` permissions. Files are not encrypted at rest.
- `JSONStore` stops writing if an existing file cannot be read, and moves corrupt files to `.corrupt-<timestamp>.json`.
- Clipboard skips excluded apps and items marked concealed by password managers.
- Files shelf entries, research PDFs, and `.tex` files save bookmarks only. Originals stay untouched.
- Usage stores each app's Bundle ID, daily totals, and idle time. It reads no window titles, screen pixels, or keystrokes.
- Network traffic happens only when you turn on Spotify album artwork (off by default).

### Scripts and Automation Safeguards

- `ProcessRunner` runs external programs from an absolute-path allowlist without a shell, using a scrubbed environment, timeouts, and process-group teardown on cancel.
- `ScriptLibrary` accepts executable files owned by you or the system with group/other write bits cleared (`chmod u+x`, `chmod go-w`).
- Automation provides a global kill switch, duplicate-run prevention, monotonic cooldowns, dry-run mode, confirmation prompts, auto-pause after 3 failures in a row, and `Redactor` logs (up to 100 entries).
- Read [ADR-006](Docs/ADR/ADR-006-automation-safety.md) (Korean) for the full policy.

### Spotify Setup

Launch Spotify, open the Media tab, and approve the macOS Automation prompt.

- If you denied the prompt, enable MyNotch under System Settings > Privacy & Security > Automation > Spotify.
- Start Spotify yourself; MyNotch does not launch it.
- No Spotify login or API key is required.

### Launch at Login

Install MyNotch in `/Applications`, then turn on **Launch at Login** from the menu bar icon (off by default).

- Do not enable it from a `build` folder copy; moving or deleting that bundle breaks registration.
- You can also toggle it under System Settings > General > Login Items.
- If macOS asks for approval, the menu shows a status item pointing to System Settings.

## Known Limitations

- Music control supports Spotify only.
- Displays without a physical notch are not supported yet.
- Animated GIF conversion writes the first frame only.
- Uncompressed TIFF and BMP readers do not detect truncated trailing bytes.
- System volume and brightness HUD overlays remain unchanged.
- Screen-sharing exclusion is a system hint; some capture apps still record the notch.
- `Esc` does not close a hover-only panel ([ADR-001](Docs/ADR/ADR-001-notch-panel.md), Korean).
- `.bib`/`.json` imports cap at 50 MB and LaTeX log parsing reads the latest 20 MB. Builds need `latexmk` or `tectonic` on this Mac (log viewing works without them).
- Docker reads local `unix://` contexts only and ignores remote hosts.
- Automation skips missed schedule triggers from while the app was closed, and folder watching monitors direct children only.
- `Redactor` uses regular expressions and can miss unusual secret formats.

## Testing & Performance

Run the test suite in a logged-in desktop session on a Mac with a notch:

```bash
xcodebuild -scheme MyNotch -destination 'platform=macOS' -derivedDataPath build test
```

Panel tests need a physical notch session and take keyboard focus for a moment while running.

Export module UI snapshots to PNGs:

```bash
TEST_RUNNER_MYNOTCH_GALLERY=/tmp/mynotch-gallery xcodebuild -scheme MyNotch -destination 'platform=macOS' -derivedDataPath build test
```

Run the soak monitor against the installed app (defaults to 10 minutes; pass `480 60` for 8 hours):

```bash
Scripts/soak.sh 10 30
```

## Code Signing

Builds default to ad-hoc signing and compile without extra configuration.

Ad-hoc rebuilds change the code hash, so macOS can re-prompt for permissions. To sign with your local Apple Development certificate, add `Config/Local.xcconfig` (ignored by Git):

```text
CODE_SIGN_IDENTITY = Apple Development
DEVELOPMENT_TEAM = <TEAM_ID>
```

No paid Apple Developer Program membership is required. Signing with one certificate keeps the designated requirement stable across rebuilds. Reissuing an expired certificate can trigger new permission prompts (unverified).

## Branch Strategy

Work merges into `develop` via pull request. Versions verified in daily use merge into `main`.

| Branch | Purpose |
|---|---|
| `main` | Verified releases; merged from `develop` via PR only |
| `develop` | Integration branch for the next release; builds and passes tests |
| `feature/<module>-<task>` | Single checklist item or small task (e.g., `feature/core-notch-spike`) |
| `fix/<module>-<task>` | Bug fix |

1. Branch from `develop`.
2. Build, run tests, open a PR into `develop`, merge, and delete the branch.
3. Check off plan items after testing them in real use.
4. Merge `develop` into `main` via PR and tag the release (e.g., `v1.0.0`).

Commit prefixes: `feat(core): ...`, `fix(clip): ...`, `docs: ...`

## Documentation

Internal specs and ADRs are in Korean:

- [PRD](Docs/PRD.md) (Korean): Product requirements
- [Development Plan](Docs/DEVELOPMENT_PLAN.md) (Korean): Milestones and task checklist
- [7-Day Usage Log](Docs/USAGE_LOG.md) (Korean): S3-06 soak and daily use log template
- [ADR-001](Docs/ADR/ADR-001-notch-panel.md) (Korean): Custom notch panel design and constraints
- [ADR-002](Docs/ADR/ADR-002-spotify.md) (Korean): Spotify integration approach and constraints
- [ADR-003](Docs/ADR/ADR-003-signing-login.md) (Korean): Local code signing and Launch at Login
- [ADR-004](Docs/ADR/ADR-004-modules-storage.md) (Korean): Module architecture, local storage, and clipboard privacy
- [ADR-005](Docs/ADR/ADR-005-design.md) (Korean): Expanded notch layout and visual references
- [ADR-006](Docs/ADR/ADR-006-automation-safety.md) (Korean): Automation safeguards and external script execution policy
