# MyNotch: Product Requirements Document

> v0.1 · 2026-12-25 · Draft · A native macOS utility for personal use

## 1. Product Definition

MyNotch (working title) is a personal app that uses the area around the MacBook's physical notch to bring system controls, file handling, productivity, development, and research work into one always-available interface. Notchy (https://notchy.dev/) serves as the benchmark for features and interaction, but features are built according to how often they are actually used rather than by copying all of them.

### Goals
- Perform frequent tasks in 1-2 actions without switching apps.
- Stay local-first and offline-first, with zero recurring cost for paid APIs.
- Optimize for the owner's research and development environment, and support turning on and configuring each module.
- Stay collapsed by default so the notch does not get in the way of work.

### Non-Goals
- App Store release, commercial distribution, payments, accounts, multiple users, or cloud sync.
- LLM APIs, AI agent orchestration, paid backends, or a plugin marketplace.
- Support for every macOS version and all hardware. The owner's device comes first.
- Copying Notchy's source, brand, or design assets.

## 2. User and Scenarios

Single user: a MacBook user who does both research and software development.

| Situation | Expected Behavior |
|---|---|
| Writing a document | Control music, search the clipboard, check the timer |
| Downloading a PDF | Drop it on the notch to keep it, or merge and split it |
| Starting research | Choose the Research profile to open the assigned apps and folders |
| Starting development | Show Git status, local ports, and terminal shortcuts |
| Just before a meeting | Check the next event, open the meeting link, take notes |
| End of the day | Check focus time and completed work |

## 3. Product Principles and Scope

P0 = first MVP for real use, P1 = core extensions, P2 = personal specialization, P3 = experimental or on hold. The list below is a proposed scope, not the result of verifying everything Notchy currently does. The MVP includes only P0.

## 4. Functional Requirements

| ID | Priority | Feature | Requirements and Acceptance Criteria |
|---|---|---|---|
| CORE-01 | P0 | Notch position | Place the panel around the real notch based on the NSScreen safe area; verify menu bar overlap and screen changes |
| CORE-02 | P0 | State transitions | Idle/Compact/Expanded/Drop states; switch with hover/click/Esc; keep the current app when focus is not needed |
| CORE-03 | P0 | Module management | Turn modules on and off and reorder them; settings persist after a relaunch |
| CORE-04 | P0 | Settings and launch | Menu bar settings, quit, and launch at login option; choose whether to show in the Dock |
| CORE-05 | P0 | Event arbitration | Handle the priority of drops, user actions, and status notices; suppress automatic expansion and expire notices |
| CORE-06 | P1 | Screen support | Settings to hide on external monitors, in Spaces, in full screen, and during screen sharing; offer manual hiding where detection is not supported |
| CORE-07 | P1 | Appearance | Settings for size, color, animation speed, and hover delay |
| MED-01 | P0 | Music control | Title, artist, play/pause, and previous/next for the selected player; show a clear status when the integration fails |
| MED-02 | P1 | Album art | Show available local or player metadata |
| MED-03 | P1 | Audio control | Choose the output device and adjust the volume; control only supported devices |
| MED-04 | P3 | Lyrics, spectrum, per-app mixer | Evaluate based on local lyrics and permitted audio capture; paid lyrics APIs excluded |
| SYS-01 | P0 | Battery | Show the charge level and charging status; update when the power connection changes |
| SYS-02 | P1 | Resources | Show CPU, memory, and network speed; adjustable sampling interval |
| SYS-03 | P1 | Keep Awake | Prevent sleep for a user-defined time; release the assertion when it ends |
| SYS-04 | P1 | Volume/brightness HUD | Prioritize a HUD for the app's own controls; verify separately whether the system HUD can be replaced |
| SYS-05 | P2 | Displays and external devices | Connection status and safe ejection; brightness control depends on device support |
| SYS-06 | P3 | Sensors, fans, keyboard backlight | On hold because of public API limits; fan control is outside the default scope |
| FILE-01 | P0 | File Shelf | Drop files, list them, open them in Finder, drag them to other apps; never move or delete originals |
| FILE-02 | P1 | Smart Drop Zone | Show an action menu based on UTType; save conversion results as separate files |
| FILE-03 | P1 | PDF Tools | Merge, split, rotate, and extract pages; keep the original and open the result |
| FILE-04 | P1 | Image tools | PNG/JPEG conversion, resizing, and OCR; preview the result |
| FILE-05 | P2 | Media and compression | Video/audio conversion, GIF, ZIP compression/extraction; optional install of external binaries |
| FILE-06 | P2 | Downloads tidying | Rule-based sorting; dry-run and conflict handling, no automatic deletion |
| FILE-07 | P2 | Screenshots and sharing | Recent capture list, annotation, system share sheet; direct AirDrop automation excluded |
| CLIP-01 | P0 | Clipboard | Record, search, copy, and delete text; persists after a relaunch |
| CLIP-02 | P1 | Snippets and collections | Favorites, groups, and an option to record images |
| CLIP-03 | P0 | Privacy | Pause recording, list of excluded apps, retention period, and maximum count; sensitive data detection is only an aid |
| PROD-01 | P0 | Timer | Start/stop/resume Pomodoro and regular timers; recalculate elapsed time on wake from sleep |
| PROD-02 | P0 | Quick Notes | Create, edit, and search notes; local storage |
| PROD-03 | P1 | Calendar | Show the next event with EventKit read access; open meeting links |
| PROD-04 | P1 | Tasks | Local checklist and optional Reminders integration; local mode when permission is denied |
| PROD-05 | P1 | Deadlines | Days remaining by date and project, and marking as complete |
| PROD-06 | P2 | Time tracking | Total usage time from active apps and idle time; no collection of content or key input |
| PROD-07 | P2 | Reports | Daily/weekly totals of focus time, completed work, and app usage time |
| PROD-08 | P2 | AI usage | Daily/weekly Claude Code and Codex tokens by model, read from local session files after opt-in, and the limits left on the account, asked from the installed CLIs; no sign-in in MyNotch, model calls, or stored conversations |
| WORK-01 | P1 | Workspace | Save apps, folders, URLs, and optional window positions in a profile and launch it |
| WORK-02 | P1 | Context-aware | Map widgets to the active app's Bundle ID; can be pinned manually |
| WORK-03 | P1 | Launcher | Search and run apps, folders, URLs, and user-registered commands |
| WORK-04 | P2 | Window Manager | Save and restore window position/size with the Accessibility permission; show items that failed |
| WORK-05 | P2 | Shortcuts and bookmarks | Manage custom shortcuts and links per app |
| DEV-01 | P2 | Git | Branch, dirty state, and recent commits of chosen repositories; read-only |
| DEV-02 | P2 | Port Manager | Show local ports and processes; terminate only after explicit confirmation |
| DEV-03 | P2 | Terminal/SSH | Open a terminal at a chosen path, run registered SSH commands; never store passwords |
| DEV-04 | P2 | Docker | Read status from the local Docker CLI; disabled if not installed |
| DEV-05 | P3 | CLI Agent Monitor | Optional integration using only local events/logs of existing agents; no extra API calls |
| RES-01 | P2 | Research projects | Link folders, documents, deadlines, and idea notes for each study |
| RES-02 | P2 | Paper management | PDF Shelf and Zotero link/export integration; never modify the original DB directly |
| RES-03 | P2 | LaTeX | Show local build status and error logs; use only installed tools |
| LIFE-01 | P2 | Habits | Daily checks and weekly completion rate |
| LIFE-02 | P2 | Budget and subscriptions | Manually record expenses, a monthly budget, and recurring payment dates; no financial APIs |
| LIFE-03 | P2 | Workout timer | EMOM/AMRAP/interval presets; medical and wearable integration excluded |
| AUTO-01 | P2 | Rule engine | Time, app activation, file change, or device event → run a registered action |
| AUTO-02 | P2 | Scripts | Run only explicitly registered local scripts; timeout, result log, cancellation |
| AUTO-03 | P2 | Safeguards | Duplicate-run prevention, cooldown, dry-run, confirmation for risky actions, disable everything |

## 5. UX and Interaction

- Idle: a black panel connects to the area around the real notch; no unnecessary information is shown.
- Compact: shows one or two high-priority statuses such as music, timer, or battery.
- Expanded: shows module tabs or cards on click/hover; takes keyboard focus only when input is needed.
- Drop: offers actions based on the file type; returns to the previous state when the drop is canceled.
- Settings: a separate window for modules, permissions, shortcuts, appearance, and data retention.
- Event priority: direct action/drop > errors and timer completion > status updates. Automatic expansion is restricted by default.
- Offers an option to hide so that sensitive content is not exposed during screen sharing or in full screen. Automatic detection is not guaranteed until verified.

## 6. Non-Functional Requirements

| Item | Proposed Target and Verification |
|---|---|
| Cost | Zero spending on required paid services; P0 features work without a network |
| Responsiveness | Target p95 of 150ms or less from hover to the first UI response; measured on a real device |
| Resources | Initial targets of 1% average idle CPU or less and 150MB RSS or less; measured after 10 minutes of stabilization |
| Stability | No critical errors over 8 hours of continuous running, 5 sleep/wake cycles, and 3 relaunches |
| Data | Local storage, original files preserved, user deletion and export supported |
| Security | Least privilege, no plaintext storage of passwords or tokens, external transmission off by default |
| Accessibility | Keyboard navigation, VoiceOver labels, and respect for the Reduce Motion setting |

The numeric targets are initial proposals and will be adjusted after measurement. They are not verified performance figures.

## 7. Technical Design

- Swift + SwiftUI: views and settings screens for each module.
- AppKit / NSPanel / NSScreen: panel position, screen, and focus management.
- Swift Concurrency / AsyncStream: event delivery; UI changes on the MainActor.
- SwiftData (after confirming supported OS versions) or SQLite: notes, timers, profiles, rules, and clipboard metadata.
- UserDefaults: UI and module settings. Keychain: stores secrets only when needed.
- FileManager, UTType, PDFKit, Vision, Core Image, AVFoundation: file handling.
- EventKit, NSWorkspace, IOKit, CoreAudio, Process: calendar, app, power, audio, and CLI integration.
- Accessibility API: optional window control. Only that feature is disabled if permission is denied.
- Local data path: ~/Library/Application Support/MyNotch/; caches in ~/Library/Caches/MyNotch/.
- Distribution: local builds from Xcode, with a fixed Bundle ID and consistent local signing. No paid Apple Developer Program membership. App Sandbox may be disabled if necessary, but TCC and SIP stay on.

### Structure

```text
MyNotch/
  App/                 # App lifecycle, DI, settings window
  Core/                # NotchEngine, EventBus, ModuleRegistry, Context
  Modules/             # Media, System, Files, Clipboard, Productivity,
                       # Workspace, Developer, Research, Personal, Automation
  Services/            # Storage, Permissions, Process, System, File
  UI/                  # Components, Themes, Animations
  Models/
  Tests/               # Unit, Integration, UI
  Docs/                # PRD, DEVELOPMENT_PLAN, ADR
```

Module contract: id, title, availability, compactView, expandedView, start/stop, settings. Events are defined as typed enums, and a module never changes another module's internal state directly. File and CLI work runs in the background and is designed to be cancelable.

### Main Data Models

| Model | Key Fields |
|---|---|
| ModulePreference | moduleID, enabled, order, configurationVersion |
| ClipboardItem | id, type, contentRef, createdAt, pinned, sourceApp? |
| ShelfItem | id, fileURL/bookmark, addedAt, displayName |
| TimerSession | id, kind, startedAt, duration, pausedAt, status |
| Note / Task | id, title, body, timestamps, status |
| WorkspaceProfile | id, name, appIDs, URLs, paths, windowFrames, moduleIDs |
| AppUsageSession | bundleID, start, end, idleDuration |
| AutomationRule | id, trigger, conditions, action, enabled, cooldown |
| ExecutionLog | ruleID, start, end, status, redactedError |

## 8. Risks and Items to Verify

- Nothing can be rendered inside the physical notch. The app uses a panel around it.
- Universal Now Playing control and replacing the system HUD are hard to support fully with public APIs alone. The first MVP is limited to official/permitted integration with the selected player.
- Clipboard history can contain sensitive information. Policies for pausing, excluding, deleting, and retaining records are mandatory.
- Per-app audio mixing, fans, brightness, notification mirroring, and screen sharing detection are not confirmed until technically verified for each device/OS.
- Launch at login, TCC permission persistence, and EventKit permission are verified against the local signing and OS environment.
- By default, automation may not run arbitrary external commands, delete originals, or terminate processes without confirmation.

## 9. Success Criteria

Use the P0 features daily for 7 days and keep a personal record of whether unnecessary app switching in the existing workflow went down. The MVP is considered complete when the P0 acceptance criteria and non-functional tests pass, no data is lost, and required subscription costs are zero.

## 10. Open Questions

The actual macOS version/model, music player, external monitor use, default shortcuts, and whether to adopt a notch framework are confirmed when development starts. The product name and priorities are provisional proposals. Notchy's detailed features and license, and the availability of each API, are verified again before implementation.
