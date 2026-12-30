# MyNotch: Development Plan

> v0.1 · Follows PRD.md · Personal macOS app · Solo development

## 1. Development Strategy

Finish P0 first to get an app that can be used every day, then extend it module by module. The estimated durations are planning figures that assume 8-12 hours per week, and they change with the actual difficulty of the work. AI APIs, a backend, and commercial distribution are excluded.

## 2. Milestones

| Period | Version | Work | Done When |
|---|---|---|---|
| Week 1 | Spike | Check device and OS, notch panel, music integration, permission experiments | Feasibility of the core technology and alternatives documented |
| Weeks 2-3 | v0.1 | Core, module contract, settings, event arbitration | Panel works reliably and modules can be toggled |
| Weeks 4-5 | v0.2 | File Shelf, Clipboard, Battery | Files and text in daily use, with data kept |
| Weeks 6-7 | v0.3 MVP | Music, timer, Quick Notes, QA | P0 complete, 7 days of real use started |
| Weeks 8-10 | v0.4 | Calendar, tasks, PDF, images, system controls | Main P1 tools integrated |
| Weeks 11-13 | v0.5 | Workspace, Context-aware, Launcher | Profiles launch and the UI switches per app |
| Weeks 14-16 | v0.6 | Developer and research modules | Git/port/SSH/paper/LaTeX integration |
| Weeks 17-19 | v0.7 | Usage time, habits, budget, reports | Local totals and export |
| Weeks 20-22 | v1.0 | Automation, stabilization, documentation | Rules run safely and regression tests pass |
| Later | vNext | Experimental features | Planned separately as real needs arise |

The plan is about 7 weeks (56-84 hours) for the MVP and about 22 weeks (176-264 hours) for all core extensions. The schedule does not guarantee feature parity.

## 3. Sprint Backlog

### Sprint 0: Technical Validation (Week 1)
- [x] S0-01: Check sw_vers, the Xcode version, the screen safe area, and the notch coordinates.
- [x] S0-02: Create a minimal SwiftUI + NSPanel app; verify hover/click/Esc and focus.
- [x] S0-03: Compare using DynamicNotchKit with a direct implementation; write an ADR after checking the license and supported OS versions.
- [x] S0-04: Verify that metadata and playback control work with the real music player; if not, lower the priority of the feature.
- [ ] S0-05: Check local signing, launch at login, and the TCC permission flow. _(Confirmed: matching Debug and Release designated requirements with the local certificate, 3 TCC usage strings and `LSUIElement` in `Info.plist`, `codesign --verify --strict`, and `LoginItemTests`. Manual OS checks of automatic launch after login, the System Settings toggle, and permissions after a reinstall continue in [ADR-003](ADR/ADR-003-signing-login.md) and [USAGE_LOG.md](USAGE_LOG.md))_
- [x] S0-06: Create the repository and add a test target, README, PRD, and plan.

### Sprint 1: Core (Weeks 2-3)
- [ ] S1-01 CORE-01: ScreenGeometryService and NSPanel placement. _(Implemented with automated tests; not yet confirmed in real use)_
- [ ] S1-02 CORE-02: NotchStateMachine, hover debounce, Escape, focus policy. _(Implemented with automated tests; not yet confirmed in real use)_
- [ ] S1-03 CORE-03: ModuleRegistry, saved module activation and order. _(Implemented with automated tests; not yet confirmed in real use)_
- [ ] S1-04 CORE-05: EventBus and priority/expiry policy. _(Implemented with automated tests; not yet confirmed in real use)_
- [ ] S1-05 CORE-04: Settings window, menu bar, quit, and login option. _(Implemented with automated tests; not yet confirmed in real use)_
- [ ] S1-06: Smoke test for screen changes, full screen, and waking from sleep. _(Automated smoke tests pass: screen changes, full screen, hiding, and `didWake` in `NotchTests`; sleep and clock recovery in `TimerTests`, `UsageTests`, `LifeTests`, and `AutomationTests`. Real multiple monitors, Spaces, and closing the lid not yet checked by hand)_

### Sprint 2: Daily Utilities (Weeks 4-5)
- [ ] S2-01 FILE-01: File drop, saved Shelf, open in Finder, drag out. _(Implemented with automated tests; not yet confirmed in real use)_
- [ ] S2-02 CLIP-01: Recording based on NSPasteboard changeCount, search, and copy. _(Implemented with automated tests; not yet confirmed in real use)_
- [ ] S2-03 CLIP-03: Retention period, maximum count, excluded apps, pausing, and deletion. _(Implemented with automated tests; not yet confirmed in real use)_
- [ ] S2-04 SYS-01: Power state events and battery widget. _(Implemented with automated tests; not yet confirmed in real use)_
- [ ] S2-05: Tests for lost files, duplicates, permission errors, and large inputs. _(Implemented with automated tests; not yet confirmed in real use)_

### Sprint 3: MVP (Weeks 6-7)
- [ ] S3-01 MED-01: Adapter and playback control for the verified player. _(Implemented with automated tests; not yet confirmed in real use)_
- [ ] S3-02 PROD-01: Timer state model, notices, and correction on wake. _(Implemented with automated tests; not yet confirmed in real use)_
- [ ] S3-03 PROD-02: Quick Notes CRUD and search. _(Implemented with automated tests; not yet confirmed in real use)_
- [ ] S3-04: Priority conflict tests between P0 modules. _(Implemented with automated tests; not yet confirmed in real use)_
- [x] S3-05: Measure idle CPU/RSS, run an 8-hour soak test, and verify relaunches and data. _(10-minute idle measurement of the 16-module Release build done: average CPU `0.06%`, memory `63MB` at the end/`78MB` at most, `0` crashes, log at `~/Library/Logs/MyNotch/soak-20261225-171148.csv`. 3 relaunches and backup/restore pass in `StabilityTests`. Long run of the v1.1.0 Release build on 2026-12-29: `446` of the planned `480` minutes awake, because the app was quit early. Average CPU `0.14%`, memory `30MB` at the end/`90MB` at most, `0` crashes. Accepted for v1.1.0; the full 8 hours are measured on v1.2.0)_
- [ ] S3-06: Install a local Release build and log 7 days of real use. _(Release build installed at `/Applications/MyNotch.app` and signature verified. The 7-day log is planned in [USAGE_LOG.md](USAGE_LOG.md))_

### Sprint 4: Utility Expansion (Weeks 8-10)
- [ ] EventKit calendar and optional Reminders; fallback when permission is denied. _(Implemented with automated tests; not yet confirmed in real use)_
- [ ] PDFKit merge/split/rotate/extract; image conversion and Vision OCR. _(Implemented with automated tests; not yet confirmed in real use)_
- [ ] UTType-based Smart Drop Zone; output file conflicts and cancellation. _(Implemented with automated tests; not yet confirmed in real use)_
- [ ] CoreAudio device selection, system resources, Keep Awake. _(Implemented with automated tests; not yet confirmed in real use)_
- [ ] Deadlines, snippets, themes; verify the policy for hiding in full screen and during screen sharing. _(Implemented with automated tests; not yet confirmed in real use)_

### Additional Requests (2026-12-25)
- [ ] Notch redesign ([ADR-005](ADR/ADR-005-design.md)). _(Implemented and checked with gallery PNGs; not yet confirmed in real use)_
- [ ] Home tab: summary cards for music, timer, calendar, tasks, system, usage, and life. _(Implemented and checked with gallery PNGs; not yet confirmed in real use)_

### Sprint 5: Workspace (Weeks 11-13)
- [ ] WorkspaceProfile CRUD and launching apps, URLs, and folders. _(Implemented with automated tests and gallery checks; merged in PR #10; not yet confirmed in real use)_
- [ ] NSWorkspace active app events → widget mapping by Bundle ID. _(Implemented with automated tests; merged in PR #10. Checks when the notch expands instead of polling while idle)_
- [ ] Manual pinning and pausing automatic switching. _(Implemented with automated tests; merged in PR #10; not yet confirmed in real use)_
- [ ] Search-based Launcher and shortcut registration. _(Implemented with automated tests and gallery checks; merged in PR #10; not yet confirmed in real use)_
- [ ] Accessibility window layout experiment; only launch apps if it fails. _(Implemented with automated tests; merged in PR #10; real apps and multiple monitors not yet checked by hand)_

### Sprint 6: Developer / Research (Weeks 14-16)
- [ ] ProcessService: executable allowlist, arguments, timeout, cancellation, redacted logs. _(Implemented with automated tests; merged in PR #10 and #11; not yet confirmed in real use)_
- [ ] Read-only Git status, port lookup, terminal and SSH shortcuts. _(Implemented with automated tests and gallery checks; merged in PR #11; not yet confirmed in real use)_
- [ ] Whether Docker is installed, and its status. _(Implemented with automated tests and gallery checks; merged in PR #11; not yet confirmed in real use)_
- [ ] Research projects, paper PDFs and Zotero links, conference deadlines. _(Implemented with automated tests and gallery checks; merged in PR #11; not yet confirmed in real use)_
- [ ] Local LaTeX build logs and error status. _(Implemented with automated tests and gallery checks; merged in PR #11; real TeX tools not yet checked by hand)_

### Sprint 7: Personal Analytics (Weeks 17-19)
- [ ] Active app sessions and idle detection; list of apps excluded from tracking. _(Implemented with automated tests and gallery checks; merged in PR #12; not yet confirmed in real use)_
- [ ] Daily/weekly reports and CSV export. _(Implemented with automated tests and gallery checks; merged in PR #12; not yet confirmed in real use)_
- [ ] Habit checks, manual budget and subscription management, workout timer. _(Implemented with automated tests and gallery checks; merged in PR #12; not yet confirmed in real use)_
- [ ] Verify the data retention and deletion policy. _(Implemented with automated tests; merged in PR #12; not yet confirmed in real use)_

### Sprint 8: Automation / Stabilization (Weeks 20-22)
- [ ] Typed trigger/action model connected to time, app, file, and device events. _(Implemented with automated tests and gallery checks; not yet confirmed in real use)_
- [ ] Rule editing UI, dry-run, cooldown, duplicate-run prevention. _(Implemented with automated tests and gallery checks; not yet confirmed in real use)_
- [ ] User-registered scripts, timeout, cancellation, confirmation for risky actions. _(Implemented with automated tests and gallery checks; not yet confirmed in real use)_
- [ ] Stop all automation, error recovery, run history. _(Implemented with automated tests and gallery checks; not yet confirmed in real use)_
- [ ] Full regression tests, data backup/restore, user documentation, and the v1.0 tag. _(Full regression tests, backup/restore, the 3-relaunch test, ADR-006, README, and USAGE_LOG done. `v1.0.0` was tagged on 2026-12-25)_

### v1.1 (2026-12-26)
[V1_1_PLAN.md](V1_1_PLAN.md) has the detailed scope and completion criteria. None of this is confirmed in real use yet; items to check by hand are collected in issue #17.

- [ ] CORE-06 Pill panel on screens without a notch. _(Implemented with automated tests, PR #52)_
- [ ] SYS-04 Volume HUD and shortcuts. _(Implemented with automated tests, PR #51. Brightness excluded because there is no public API)_
- [ ] SYS-05 External volume ejection, display information, Bluetooth battery and connections. _(Implemented with automated tests, PR #47)_
- [ ] FILE-05 ZIP, video, audio, and GIF conversion. _(Implemented with automated tests, PR #49)_
- [ ] FILE-06, FILE-07 Folder tidy, recent screenshots, sharing. _(Implemented with automated tests, PR #46. Screenshot annotation was not built because macOS Markup covers it)_
- [ ] MED-01 Apple Music, cover in the collapsed notch, shuffle, repeat, app volume. _(Implemented with automated tests, PR #48)_
- [ ] WORK-05 Per-app shortcuts and bookmarks, launcher calculations and conversions. _(Implemented with automated tests, PR #48)_
- [ ] Clipboard colors, QR, and removing formatting. Adding from arXiv and job completion notices. Focus sounds. _(Implemented with automated tests, PR #48)_
- [ ] Camera mirror and microphone mute. _(Implemented with automated tests, PR #50)_

## 4. Dependencies and Implementation Order

```text
Screen geometry → Panel → State machine → Module registry → UI modules
Storage + Privacy → Clipboard / Shelf / Notes / Timer
Permissions → Calendar / Window management
File services → Smart Drop Zone / Research PDF
Context events → Workspace / App usage → Reports
Process service + Event bus → Developer tools → Automation
```

Large feature extensions do not start until Core and Storage are stable. P3 features (lyrics, full system HUD replacement, universal agent integration, and so on) are adopted only after a separate spike.

## 5. Test Plan

| Test | What It Verifies |
|---|---|
| Unit | State transitions, event priority, timer elapsed time, file name conflicts, rule cooldown |
| Integration | Local DB after a relaunch, file drop, clipboard, player adapter, denied permissions |
| UI | hover/click/Esc, keyboard navigation, module toggles, settings changes |
| Manual | Menu bar overlap, Spaces, full screen, external monitors, sleep/wake, launch at login |
| Performance | 10-minute idle CPU/RSS measurement, hover latency, 8-hour run |
| Safety | Originals preserved, sensitive data excluded, automation dry-run, timeout, duplicate runs |
| Offline | P0 features work with the network blocked |

### Definition of Done

- Meets the matching ID and acceptance criteria in the PRD.
- Handles success, failure, denied permission, and cancellation.
- Related tests pass with no regressions in existing P0 features.
- No local data loss and no unnecessary external transmission.
- Usage and known limitations are recorded in the README or a feature document.

## 6. Repository and Development Workflow

- main: versions confirmed through real use. Merged only from develop.
- develop: the branch that collects the next version. Work happens in feature/<module>-<task> branches and is merged by PR.
- Commit example: feat(core): implement notch state machine.
- Tags: v0.1.0, v0.2.0, v0.3.0-mvp, v1.0.0, v1.1.0.
- DerivedData, build output, user DBs, clipboard history, tokens, and personal path settings are excluded from Git.
- ADRs: record the notch library, storage, permissions, music integration, and automation safety policy.
- Local build check example (confirm the names after creating the project/scheme):

```bash
xcodebuild -list
xcodebuild -scheme MyNotch -configuration Debug -destination 'platform=macOS' build
xcodebuild -scheme MyNotch -destination 'platform=macOS' test
```

The actual project has not been created yet, so the commands above are planned examples and have not been run.

## 7. Instructions for Coding Agents

Read PRD.md and DEVELOPMENT_PLAN.md first, then implement only one checkbox or a small set of related tasks from the current Sprint. Before implementing, present the files to change, API availability, and the test plan. Prefer public macOS APIs; if a private API or paid service is needed, do not adopt it automatically, but record alternatives and constraints. Do not expand the scope to the next Sprint without the user's approval. When finished, record the build/test results, changed files, and remaining issues, and check off only verified items.

## 8. First Tasks

1. Check the Xcode and macOS versions on the actual Mac.
2. Create a SwiftUI macOS App project (working title MyNotch) and set a fixed Bundle ID.
3. Implement a minimal NSPanel-based notch UI in Core/NotchEngine.
4. Verify the Idle ↔ Expanded transition and whether it conflicts with the menu bar.
5. Record the results in ADR-001 and start Sprint 1.

## 9. Criteria for Adjusting the Plan

If the MVP takes longer than planned, the complex parts of the music integration, appearance customization, and external screen support move to a lower priority. File preservation, clipboard privacy, timer accuracy, and stability are never cut back. Modules that go unused get no further development. AI features stay excluded until they are explicitly reconsidered.
