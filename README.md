<p align="center">
  <img src="site/icon.png" width="72" height="72" alt="MyNotch app icon">
</p>

# MyNotch

A personal macOS app built with SwiftUI and AppKit. It expands the MacBook notch into 17 modules for music, files, a camera mirror, clipboard history, timers, notes, calendar, tasks, system stats, workspaces, developer and research tools, usage logs, habits, and automation.

Repository: `notchy` · App name: `MyNotch` (working title) · Showcase: https://sungmyeonggi.github.io/notchy/

## What's Included

The tab bar on the left side of the notch shows up to 10 modules and puts the rest in the `…` menu. You can reorder or disable modules in Settings. Both English and Korean UI languages are supported (`Settings > General > Language`: Match System, English, Korean).

The notch has a character: a pair of eyes that replaces the icon in alerts, the timer, file drops, and empty screens. It follows the file you drag, squints while you focus, and dozes during breaks. Turn it off under `Settings > Appearance`; it holds still when animations are off or Reduce Motion is on.

| Module | Features |
|---|---|
| Home | Summary cards for Media, Timer, Calendar, Tasks, System, Usage, and Life. Click a card title to open its tab. |
| Media | Spotify and Apple Music controls with artwork, synced lyrics, shuffle, repeat, and the player's own volume, which also follows scrolling over its bar. The closed notch shows the cover and the lyric line being sung, or the title and a small equalizer when there are no synced lyrics. |
| Files | Drag-and-drop shelf with drag-out and sharing, recent screenshots, folder tidying with preview and undo, PDF merge/split/extract/rotate, image conversion and resizing, Vision OCR, ZIP, and video/audio/GIF conversion. |
| Clipboard | Searchable clipboard history, pinning, snippets, retention rules, app exclusions, color swatches with HEX/RGB/HSL/SwiftUI copy, QR codes for links, and formatting removal. |
| Timer | Countdown timer set by dragging the ring or typing the minutes, Pomodoro mode, finish alerts, focus sounds (noise, rain, or your own file), and focus-time logging to Usage. |
| Notes | Auto-saving notes with search, pinning, and export. |
| Calendar | A timeline of today with a line for the current time, upcoming events, in-progress highlight, meeting links, and system notifications. |
| Mirror | Camera preview that runs only while the tab is visible, and microphone mute that follows device changes. |
| Tasks | Checklist, D-day countdowns, optional Apple Reminders sync, and completion logging to Usage. |
| System | Battery, CPU, memory, and network throughput with a short history while the panel is open, Keep Awake, Bluetooth devices with battery levels, connected displays, and external volumes with safe eject. |
| Sound | Volume by dragging, scrolling, or arrow keys, mute, output device picker, and global volume shortcuts with a level display in the closed notch. |
| Workspace | App/folder/file/URL profiles, quick launcher (substring and Hangul `chosung` search) that also answers math, units, time zones, and currency, shortcut and bookmark sheets per app, and optional window layout restore. |
| Developer | Read-only Git status, local port viewer with kill confirmation, terminal/SSH shortcuts, local Docker status, and alerts when long-running work ends. |
| Research | Projects with time-zone and AoE deadlines, PDF bookmarks, arXiv lookup, BibTeX/Zotero CSL JSON import, local LaTeX builds, and log parsing. |
| Usage | Active app time, idle detection, focus and completed-task totals, daily/weekly reports with per-day values on hover, and CSV export. The AI view shows Claude Code and Codex tokens by day and model, plus what is left of your account limits (5-hour and weekly) and when they reset. |
| Life | Habit check-ins and weekly completion rates, spending log, monthly budget, subscription reminders, and EMOM/AMRAP/interval timer. |
| Automation | Schedule, app-switch, folder-change, and device-event rules with a kill switch, cooldowns, dry-run, confirmation gate, auto-pause, and redacted logs. |

## Getting Started

Build and run the Debug app:

```bash
xcodebuild -scheme MyNotch -destination 'platform=macOS' -derivedDataPath build/xcode.noindex build
open build/xcode.noindex/Build/Products/Debug/MyNotch.app
```

Requirements: macOS 27 or later and Xcode 27. A MacBook with a notch is recommended; other displays show a pill instead.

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
| Global shortcuts | Opens the notch or launcher, changes volume, mutes sound or the microphone, and strips clipboard formatting. Assign keys under Settings > Shortcuts |
| Drag the timer ring | Sets the minutes, or changes the time left while the timer runs |
| Scroll over a volume bar | Changes the volume in Sound and Media; up or right is louder |
| Esc or click outside | Closes a pinned panel |
| Menu bar icon | Opens or hides the notch, pauses per-app switching, toggles Launch at Login, opens Settings, or quits. ⌘Q does not quit MyNotch, so pressing it for another app is safe |

### Displays

Choose where MyNotch appears under Settings > General > Show on: the notched screen (default), the main screen, or the screen with the pointer. On a screen without a notch, MyNotch becomes a pill below the menu bar. It does not track the pointer; it picks the screen again when you switch apps or Spaces, change displays, or open it with a shortcut.

### App Tabs, Shortcuts, and Backup

- **App Tabs:** Map a frontmost app's Bundle ID to a default tab or lock one tab under Settings > App Tabs. MyNotch checks the active app when you open the notch and does not poll in the background.
- **Shortcuts:** `HotKeys` uses the Carbon global hotkey API. macOS sends only the combinations you register, so MyNotch reads no other keys and needs no Accessibility permission.
- **Backup & Restore:** Export data and preferences to a `0700` folder under Settings > Data. Restores run on the next launch before modules start and keep existing data in a sibling folder labeled `"복원 전"`.

### Files

- **Tidy:** Sorts Downloads or any folder into category subfolders with a preview first and one-click undo. Files are never deleted or overwritten, and items changed in the last 5 minutes or still downloading stay put.
- **ZIP:** Always unzips into a new folder after checking for unsafe paths, links, damaged data, and oversized archives (limits: 20 GB, 200,000 items).
- **Media:** Converts video to H.264 MP4 (1080p or 720p), saves audio as M4A, and makes GIFs up to 15 seconds long without `ffmpeg`.

### Launcher Answers

Type a question in the launcher and press Return to copy the answer.

| Type | Example |
|---|---|
| Math | `150*1.1`, `200+10%`, `sqrt(2)` |
| Units | `10 km to mi` |
| Time zones | `2pm PST in KST` |
| Currency | `32000 KRW to USD` (off by default; turn it on under Settings > Workspace) |

### Job Alerts

The notch tells you when long-running work ends. Watch one of your running processes from Developer > Jobs, or use the bundled script:

```bash
/Applications/MyNotch.app/Contents/Resources/mynotch-notify run make test
```

Messages are shown as text and never executed. Exit codes are reported only for commands started through `mynotch-notify run`.

### Permissions

MyNotch asks for a permission when you first use a feature that needs it. Denying one leaves the other modules working, and Home asks for none.

| Permission | Module | When Requested |
|---|---|---|
| Automation (Spotify, Apple Music) | Media | Opening Media or pressing a playback control while that player runs |
| Camera | Mirror | Turning on the mirror |
| Bluetooth | System (optional) | Allowing connect, disconnect, and connection alerts; battery levels need no permission |
| Desktop and Downloads folders | Files, Automation | Opening recent screenshots or tidying those folders |
| Calendar | Calendar | Opening Calendar for the first time |
| Reminders | Tasks | Enabling Reminders integration |
| Notifications | Timer, Calendar, Developer (optional) | Starting a timer, opening Calendar after granting Calendar access, or turning on job notifications |
| Paste from Other Apps | Clipboard | Clicking Start Recording |
| Accessibility | Workspace (optional) | Turning on window layout restore for a profile |

### Data & Privacy

Data stays in `~/Library/Application Support/MyNotch`.

- Folders use `0700` permissions and files use `0600` permissions. Files are not encrypted at rest.
- `JSONStore` stops writing if an existing file cannot be read, and moves corrupt files to `.corrupt-<timestamp>.json`.
- Clipboard skips excluded apps and items marked concealed by password managers.
- Files shelf entries, research PDFs, and `.tex` files save bookmarks only. Originals stay untouched.
- Usage stores each app's Bundle ID, daily totals, and idle time. It reads no window titles, screen pixels, or keystrokes.
- The AI view in Usage is off until you turn it on. While it is open, it reads the session files in `~/.claude/projects`, `~/.codex/sessions`, and `~/.codex/archived_sessions`, and takes only dates, model names, and token counts. It stores and sends nothing, and never opens sign-in files.
- Account limits are a separate switch. While today's AI view is open, MyNotch briefly runs the installed `claude` (`/usage`) and `codex` (`app-server`) every 5 minutes. Those programs sign in and connect by themselves, the request uses no tokens, and the answer covers all your devices.
- Mirror never records or sends video, and the camera stops when you leave the tab. Microphone mute needs no permission and is undone when you quit.
- MyNotch has no account, analytics, or telemetry. It connects to the internet only for the features below.

| Feature | Server | Default | What Is Sent |
|---|---|---|---|
| Spotify album artwork | Spotify image servers | On | The image address |
| Synced lyrics | lrclib.net | On | Track title, artist, album, and length |
| Add from arXiv | export.arxiv.org | Only when you press Add | The paper ID |
| AI account limits | Anthropic and OpenAI, through their own CLIs | Off | What `claude` and `codex` normally send, plus a usage request; MyNotch sends nothing itself |
| Currency answers | api.frankfurter.dev | Off | Nothing you type; the full rate table is downloaded at most once a day |

### Scripts and Automation Safeguards

- `ProcessRunner` runs external programs from an absolute-path allowlist without a shell, using a scrubbed environment, timeouts, and process-group teardown on cancel.
- `ScriptLibrary` accepts executable files owned by you or the system with group/other write bits cleared (`chmod u+x`, `chmod go-w`).
- Automation provides a global kill switch, duplicate-run prevention, monotonic cooldowns, dry-run mode, confirmation prompts, auto-pause after 3 failures in a row, and `Redactor` logs (up to 100 entries).
- Read [ADR-006](Docs/ADR/ADR-006-automation-safety.md) (Korean) for the full policy.

### Music Setup

Launch Spotify or Apple Music, open the Media tab, and approve the macOS Automation prompt. Automatic mode follows whichever app is playing, and you can pick one player in Settings.

- If you denied the prompt, enable MyNotch under System Settings > Privacy & Security > Automation.
- Start the player yourself; MyNotch does not launch it.
- No login or API key is required.

### Launch at Login

Install MyNotch in `/Applications`, then turn on **Launch at Login** from the menu bar icon (off by default).

- Do not enable it from a `build` folder copy; moving or deleting that bundle breaks registration.
- You can also toggle it under System Settings > General > Login Items.
- If macOS asks for approval, the menu shows a status item pointing to System Settings.

## Known Limitations

- With "Screen with the pointer", clicking another window of the same app on a different display does not move the pill.
- Music control supports the Spotify and Apple Music apps. Browser players are not supported.
- Animated GIF conversion writes the first frame only.
- The volume display appears for MyNotch shortcuts only. macOS keeps its own overlay for the keyboard keys, and brightness has no public API.
- Password-protected ZIPs, copy-protected media, and formats macOS cannot open are not supported.
- Ejecting a volume also ejects every other volume on the same disk. MyNotch never force-ejects.
- A microphone without a mute control is set to input volume 0, which may not be fully silent.
- macOS does not go to sleep on its own while a focus sound plays, and custom sound files may have an audible loop point.
- Screen-sharing exclusion is a system hint; some capture apps still record the notch.
- `Esc` does not close a hover-only panel ([ADR-001](Docs/ADR/ADR-001-notch-panel.md), Korean).
- `.bib`/`.json` imports cap at 50 MB and LaTeX log parsing reads the latest 20 MB. Builds need `latexmk` or `tectonic` on this Mac (log viewing works without them).
- Docker reads local `unix://` contexts only and ignores remote hosts.
- Automation skips missed schedule triggers from while the app was closed, and folder watching monitors direct children only.
- `Redactor` uses regular expressions and can miss unusual secret formats.

## Testing & Performance

Run the test suite in a logged-in desktop session on a Mac with a notch:

```bash
Scripts/test.sh
Scripts/test.sh AudioTests TimerTests   # only these suites
```

Panel tests need a physical notch session and take keyboard focus for a moment while running.

Export module UI snapshots to PNGs:

```bash
TEST_RUNNER_MYNOTCH_GALLERY=/tmp/mynotch-gallery xcodebuild -scheme MyNotch -destination 'platform=macOS' -derivedDataPath build/xcode.noindex test
```

Run the soak monitor against the installed app (defaults to 10 minutes; pass `480 60` for 8 hours). Only time awake counts, so a run that sleeps takes longer:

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
- [v1.1 Plan](Docs/V1_1_PLAN.md) (Korean): v1.1 issues and the seven added features
- [ADR-001](Docs/ADR/ADR-001-notch-panel.md) (Korean): Custom notch panel design and constraints
- [ADR-002](Docs/ADR/ADR-002-spotify.md) (Korean): Spotify and Apple Music integration approach and constraints
- [ADR-003](Docs/ADR/ADR-003-signing-login.md) (Korean): Local code signing and Launch at Login
- [ADR-004](Docs/ADR/ADR-004-modules-storage.md) (Korean): Module architecture, local storage, and clipboard privacy
- [ADR-005](Docs/ADR/ADR-005-design.md) (Korean): Expanded notch layout and visual references
- [ADR-006](Docs/ADR/ADR-006-automation-safety.md) (Korean): Automation safeguards and external script execution policy
- [ADR-007](Docs/ADR/ADR-007-storage-scale.md) (Korean): Storage performance and when to move to SQLite
