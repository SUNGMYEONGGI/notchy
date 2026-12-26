# MyNotch v1.1 Development Plan

> Written 2026-12-26. Based on the [PRD](PRD.md), the [development plan](DEVELOPMENT_PLAN.md), and GitHub issues #14-#25.

The v1.1 issues are finished first, then the 7 recommended features are merged in order starting from number 1. Work is split into the packages in the tables below, and each package goes to `develop` in one PR.

## 1. What Was Left from the Original Plan

No P0 or P1 item is left without code. Three kinds of work remain.

| Kind | Items | Handling |
|---|---|---|
| To check by hand | S0-05 launch at login and permission persistence, S1-06 multiple monitors and sleep, S3-05 8-hour run, S3-06 7 days of real use | Continues in issue #17 |
| P1 and P2 items not implemented | CORE-06 screens without a notch, SYS-04 HUD, SYS-05 external devices, FILE-05 to 07, WORK-05 | Stage 1 of this plan |
| P3 on hold | MED-04 spectrum and per-app mixer, SYS-06 sensors and fans | Not doing. Lyrics from MED-04 are implemented |

## 2. Common Rules

- macOS 27 or later, Swift 6, default isolation is `MainActor`. No new packages.
- Use only public APIs. Parts that need a private API are not built and are recorded as limitations.
- New features that use the network are off by default or send a request only when the user presses a button.
- Ask for a permission only at the moment the user opens or presses the feature.
- Write new text as `L10n.tr("<Korean text>", en: "<English text>")`, so that several packages do not edit `Localizable.strings` at the same time.
- Stop measuring, the camera, and lookups while the screen is not visible.
- Never modify or delete original files. Features that move files have a preview and undo.
- Run tests with `Scripts/test.sh`. Passing suite names runs only those suites.

## 3. Shared Contracts

Merged first from the base branch `feature/core-v11-contracts`.

| Name | Description |
|---|---|
| `NotchModule.handle(_ action: HotKeys.Action)` | Passes global shortcuts other than the notch and launcher to every enabled module. A module ignores actions that are not its own |
| `HotKeys.Action` | Adds `volumeUp`, `volumeDown`, `mute`, `microphone`, and `plainText`. No default key combinations |
| `CompactContent.level`, `Notice.level` | An amount between 0 and 1. Drawn as a short bar in the collapsed notch |

## 4. Stage 1: v1.1 Issues

| Package | Issues | What to Build |
|---|---|---|
| core | #14, #18, #20 SYS-04 | Fix the `didOpen()` order, pill panel on screens without a notch, volume HUD |
| files-tools | #16, #21 FILE-05 | Clean up leftover temporary files, detect truncated TIFF and BMP, ZIP, video and GIF conversion |
| files-tidy | #21 FILE-06, FILE-07 | Downloads tidying, recent screenshots, share sheet |
| media | #19 | Apple Music integration and player selection |
| workspace | #22 | Per-app shortcut lists and bookmarks, telling apart apps with the same Bundle ID |
| devices | #20 SYS-05, #24 network | External volume ejection, display information, interface reset tests |
| base | #15, #24 storage and distribution | Tests that depend on timing, storage performance measurement ([ADR-007](ADR/ADR-007-storage-scale.md)), `Scripts/package.sh` |

Design decisions:

- The pill panel is chosen in Settings: only the screen with a notch (default), the main screen, or the screen with the pointer. The pointer position is not watched constantly; it is checked again when the active app, Space, or screen configuration changes.
- The volume HUD appears when the volume changes in this app or with this app's shortcuts. The keyboard volume keys keep the macOS HUD. Brightness is left out because there is no public API.
- Music players are told apart with a two-value enum instead of a protocol. The two apps have nearly the same Apple Events structure, so only codes and units differ. Browser tab control is left out because the user would have to change the browser's developer settings.
- ZIP is handled with `ditto` and always extracts into a new folder. Video uses `AVFoundation` and GIF uses `ImageIO`, so both work without `ffmpeg`.
- Downloads tidying first shows the list of files to move. When the user runs it, files move into category folders inside the same folder. Nothing is ever deleted.

## 5. Stage 2: 7 Recommended Features

| Order | Feature | Location | Approach |
|---|---|---|---|
| 1 | Mirror and microphone mute | New `mirror` module | Runs `AVCaptureSession` only while the tab is visible. The microphone uses the mute of the CoreAudio default input device; if that is not supported, the input volume is lowered to 0 and restored later |
| 2 | Album cover and equalizer in the collapsed notch, shuffle, repeat, app volume | Media | Adds an image and a playing indicator to `CompactContent`. The rest are Apple Events properties |
| 3 | Bluetooth battery and connections | System | Battery levels from `system_profiler` JSON, connections with `IOBluetooth` |
| 4 | Launcher calculator, units, currency, time zones | Workspace | A custom expression parser. Units are calculated from defined values with `Decimal`. Only currency uses the network, and it is off by default |
| 5 | Color preview, QR, removing formatting | Clipboard | `CIQRCodeGenerator`, global shortcut `plainText` |
| 6 | Adding from arXiv and job completion notices | Research, Developer | The public arXiv API. Notices come from JSON files placed in the `inbox` in the app data folder and from process exit detection |
| 7 | Focus sounds | Timer | Generates noise and rain sounds directly with `AVAudioEngine`; cafe sounds and others loop the user's own files |

Completion criteria:

1. Closing the tab turns the camera off. A microphone muted by this app is restored when the app quits.
2. The equalizer moves only during playback and stops when Reduce Motion is on.
3. Devices without a battery level are left blank, never guessed. The rest of the System screen works without the permission.
4. The launcher answers `150*1.1`, `32000 KRW to USD`, and `2pm PST in KST`, and Enter copies the answer. Dividing by 0 or an unfinished expression does not stop the app.
5. Nothing is stored that is not in the clipboard history. Removing formatting leaves a clipboard without text untouched.
6. arXiv requests are sent only when the user presses Add. The contents of notice files are never run as commands, and their size and number are limited.
7. Sounds play only during focus time and stop during breaks, on pause, and at the end.

## 6. Merge Order and Checks

1. Merge base, core, files-tools, files-tidy, media, workspace, and devices in that order. Features 2, 4, and 3 go into media, workspace, and devices as separate commits.
2. Merge mirror, clipboard, research-jobs, and ambient.
3. Build and run all tests after every merge.
4. Look directly at the screen PNGs saved with `TEST_RUNNER_MYNOTCH_GALLERY`.
5. Install the Release build, check the signature and that it runs, then merge `develop` into `main`.

Automated tests cannot check the real camera, microphone, Bluetooth connections, external volume ejection, or external monitors. These are added to the manual checklist in issue #17.
