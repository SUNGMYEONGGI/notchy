# MyNotch

A personal native macOS utility that expands the MacBook notch into a unified hub for music, files, clipboard history, timers, notes, calendar events, tasks, system stats, workspaces, developer and research tools, usage tracking, daily habits, and safe automation.

Repository: `notchy` · App name: `MyNotch` (working title)

Showcase page: https://sungmyeonggi.github.io/notchy/

## What's Included

Switch between 16 modules from the tab bar on the left side of the notch (the first 10 appear directly in the bar and the rest in the `…` menu). Each module can be toggled off or reordered in Settings.

| Module | Features |
|---|---|
| Home | Unified summary of music, timer, calendar, tasks, system stats, usage, and life metrics; click any header to jump to its tab |
| Media | Spotify track metadata and progress bar, previous/play/pause/next controls, optional album artwork |
| Files | Drag-and-drop file shelf with drag-out support, PDF merge/split/extract/rotate, image conversion, resizing, and OCR |
| Clipboard | Searchable clipboard history with pinning, snippets, retention period, and excluded apps |
| Timer | Countdown timer, Pomodoro mode, completion notifications, and automatic focus-time logging to Usage |
| Notes | Auto-saving notes with search, pinning, and export |
| Calendar | Today's events, in-progress event highlight, meeting link launcher, and system notifications |
| Tasks | Checklist, D-day countdowns, optional Apple Reminders view, and completion logging to Usage |
| System | Battery, CPU, memory, network throughput, and Keep Awake toggle |
| Sound | Volume, mute, and audio output device picker |
| Workspace | Launch app/folder/file/URL profiles, searchable launcher (supports Hangul initial-consonant `chosung` and substring matching), optional window layout save/restore |
| Developer | Read-only Git status, local port list with termination confirmation, terminal/SSH shortcuts, and local Docker status |
| Research | Research projects (time-zone and AoE deadlines, links, notes), papers (PDF bookmarks, BibTeX/Zotero CSL JSON import), local LaTeX builds and log parsing |
| Usage | Active app usage time with idle detection, focus time and completed task rollups, daily/weekly reports, CSV export |
| Life | Habit check-ins and weekly completion rate, manual spending/monthly budget/subscription due reminders, EMOM/AMRAP/interval workout timer |
| Automation | Rule engine for schedule, app-switch, folder-change, and device events; registered scripts, kill switch, cooldown, dry-run, confirmation gate, auto-pause, and redacted run logs |

## Getting Started

Build and launch the Debug app with:

```bash
xcodebuild -scheme MyNotch -destination 'platform=macOS' -derivedDataPath build build
open build/Build/Products/Debug/MyNotch.app
```

Requirements: macOS 27 or later, Xcode 27, MacBook with a notch.

### Install

For daily use, install a Release build into `/Applications` using the install script:

```bash
Scripts/install.sh
open /Applications/MyNotch.app
```

- When updating, quit the app from the menu bar before running the script again.
- Overwriting an existing app bundle in place can leave stale files and break code signing, so the script replaces the bundle cleanly and verifies its signature.

## Usage

Hover over the notch to expand it, or click an empty area to pin it open.

| Action | Behavior |
|---|---|
| Hover over the notch | Expands the panel; closes when the pointer leaves |
| Click empty space or pin button | Pins the panel open and accepts keyboard focus |
| Drag files onto the notch | Adds references to the Files shelf while leaving originals untouched |
| ⌘1–⌘9, ⌘0 | Switch among the first 10 tabs while pinned |
| Right-click a tab | Pin or unpin that tab as the default opening tab |
| Global hotkeys | Register expand/collapse and launcher shortcuts under Settings > Shortcuts |
| Esc or click outside | Closes a pinned panel |
| Menu bar icon | Expand/hide notch, pause per-app tab switching, Launch at Login, Settings, Quit |

### Per-App Tabs, Hotkeys, and Backup

- **Per-App Tabs**: Under Settings > App Tabs, map the frontmost app's Bundle ID to a default tab or lock a single tab. The frontmost app is checked only when expanding the notch rather than continuously monitored.
- **Hotkeys**: Uses the `Carbon` global hotkey API so only the specific key combinations you register are delivered—no keystroke monitoring and no Accessibility permission required.
- **Backup & Restore**: Under Settings > Data, export the data folder and app preferences to a single `0700` folder and restore from it. Restores run before modules initialize on the next launch and keep existing data in a sibling pre-restore folder (`"복원 전"`).

### Permissions

Permissions are requested only the first time you use a feature that needs them. Denying a permission disables only that feature; the Home tab asks for no permissions.

| Permission | Used By | When Requested |
|---|---|---|
| Automation (Spotify) | Media | Opening the Media tab while Spotify is running |
| Calendar | Calendar | Opening the Calendar tab for the first time |
| Reminders | Tasks | Turning on Reminders integration |
| Notifications | Timer, Calendar | Starting a timer for the first time, or opening Calendar after granting Calendar access |
| Paste from Other Apps | Clipboard | Clicking Start Recording |
| Accessibility | Workspace window layouts (optional) | Enabling window layouts on a profile and requesting access |

### Data & Privacy

All data is stored locally under `~/Library/Application Support/MyNotch`.

- Files are stored with owner-only permissions (`0700` directories, `0600` files), without encryption at rest.
- If a file cannot be opened, `JSONStore` refuses to overwrite it until it can be read again; corrupted files are preserved as `.corrupt-<timestamp>.json`.
- Clipboard excludes apps you blocklist and content marked concealed by password managers.
- Files shelf entries, research PDFs, and `.tex` files are stored as security bookmarks—originals are never copied, moved, or deleted.
- Usage records only the frontmost app's Bundle ID, daily totals, and idle time; window titles, screen contents, and keystrokes are never read.
- Network access is used only when optional album artwork fetching is enabled (off by default).

### Scripts and Automation Safeguards

- All external executables run through `ProcessRunner` (absolute-path allowlist, no shell, sanitized environment, timeouts, and process-group termination on cancel).
- Registered scripts must be executable files owned by the current user or system and not writable by group or others (`chmod u+x`, `chmod go-w`).
- Automation includes a global kill switch, duplicate-run prevention, monotonic-clock cooldowns, side-effect-free dry-run testing, confirmation gates, auto-pause after 3 consecutive failures, and secret-redacted logs via `Redactor` (up to 100 entries).
- See [ADR-006](Docs/ADR/ADR-006-automation-safety.md) (Korean) for full policy details.

### Spotify Setup

Open the Media tab while Spotify is running and approve the macOS Automation prompt to connect.

- If you denied access earlier, re-enable MyNotch under System Settings > Privacy & Security > Automation > Spotify.
- Spotify must be launched manually; MyNotch will not launch it for you.
- No API key or Spotify login is required.

### Launch at Login

Install the app into `/Applications`, then toggle **Launch at Login** from the menu bar icon (off by default).

- Do not enable it from a `build` folder copy, because moving or deleting the app afterward breaks registration.
- You can also manage it under System Settings > General > Login Items.
- If macOS requires background approval, the menu displays a status hint.

## Known Limitations

- Only Spotify is supported as a music player.
- Screens without a physical notch are not supported yet.
- Animated GIF conversion processes only the first frame.
- Uncompressed TIFF and BMP files cannot be reliably checked for trailing truncation.
- System volume and brightness HUD overlays are not replaced.
- Screen-sharing exclusion is a system hint, so some recording tools may still capture the notch.
- Pressing `Esc` does not dismiss a panel opened purely via hover ([ADR-001](Docs/ADR/ADR-001-notch-panel.md), Korean).
- Research `.bib`/`.json` imports are capped at 50 MB and LaTeX log parsing reads the latest 20 MB; building requires a local `latexmk` or `tectonic` install (existing `.log` files can still be inspected without them).
- Docker integration reads only local `unix://` socket contexts and never connects to remote hosts.
- Automation does not retroactively fire missed schedule triggers while the app was closed, and folder watching tracks only direct children.
- `Redactor` relies on regex patterns and cannot guarantee redaction of every secret format.

## Testing & Performance

Run the test suite from a logged-in desktop session on a Mac with a notch:

```bash
xcodebuild -scheme MyNotch -destination 'platform=macOS' -derivedDataPath build test
```

- Panel tests require a physical notch session and will not pass in other environments.
- Tests briefly acquire keyboard focus while running.

To render module UI snapshots to PNGs for visual inspection:

```bash
TEST_RUNNER_MYNOTCH_GALLERY=/tmp/mynotch-gallery xcodebuild -scheme MyNotch -destination 'platform=macOS' -derivedDataPath build test
```

To measure CPU, memory, wake counts, and unexpected exits on the installed app (defaults to 10 minutes; pass `480 60` for an 8-hour soak):

```bash
Scripts/soak.sh 10 30
```

## Code Signing

Builds default to ad-hoc signing and compile out of the box with no extra setup.

Because ad-hoc signing changes the code hash on every rebuild, macOS may re-prompt for Spotify and other permissions. To sign consistently with your local Apple Development certificate, create `Config/Local.xcconfig`:

```text
CODE_SIGN_IDENTITY = Apple Development
DEVELOPMENT_TEAM = <TEAM_ID>
```

This file is ignored by Git.

- Requires no paid Apple Developer Program membership.
- Signing with the same certificate keeps the app's designated requirement stable across rebuilds (persistence of every prompt still requires manual confirmation on OS relogin).
- If the certificate expires and is reissued, macOS may prompt again (unverified).

## Branch Strategy

Changes flow into `develop` via pull request, and only versions verified in daily use are merged into `main`.

| Branch | Purpose |
|---|---|
| `main` | Releases verified in real usage; updated only via PR from `develop` |
| `develop` | Integration branch for the next release; must always build and pass tests; no direct commits |
| `feature/<module>-<task>` | One checklist item or small cohesive task, e.g., `feature/core-notch-spike` |
| `fix/<module>-<task>` | Bug fixes |

1. Branch from `develop`.
2. Verify build and tests, open a PR into `develop`, merge, and delete the branch.
3. Check off items in the development plan only after verifying them in real use.
4. Once a milestone is verified, open a PR from `develop` into `main`, merge, and tag (e.g., `v0.1.0`, `v0.3.0-mvp`, `v1.0.0`).

Commit message format: `feat(core): ...`, `fix(clip): ...`, `docs: ...`

## Documentation

Internal project documents and ADRs are currently written in Korean:

- [PRD](Docs/PRD.md) (Korean): Product requirements
- [Development Plan](Docs/DEVELOPMENT_PLAN.md) (Korean): Milestones and task checklist
- [7-Day Usage Log](Docs/USAGE_LOG.md) (Korean): S3-06 daily use and long-run soak log template
- [ADR-001](Docs/ADR/ADR-001-notch-panel.md) (Korean): Custom notch panel design and constraints
- [ADR-002](Docs/ADR/ADR-002-spotify.md) (Korean): Spotify integration approach and constraints
- [ADR-003](Docs/ADR/ADR-003-signing-login.md) (Korean): Local code signing and Launch at Login
- [ADR-004](Docs/ADR/ADR-004-modules-storage.md) (Korean): Module architecture, local storage, and clipboard privacy
- [ADR-005](Docs/ADR/ADR-005-design.md) (Korean): Expanded notch layout and visual references
- [ADR-006](Docs/ADR/ADR-006-automation-safety.md) (Korean): Automation safeguards and external script execution policy
