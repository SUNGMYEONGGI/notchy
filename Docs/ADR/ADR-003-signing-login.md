# ADR-003: Local Certificate Signing and Launch at Login with SMAppService

- Status: Accepted, not yet checked in practice
- Date: 2026-12-25
- Related items: S0-05, CORE-04

## Decision

Sign with the Apple Development certificate set in `Config/Local.xcconfig`, without joining the paid Apple Developer Program.

| Signature | How macOS Identifies the App | After a Rebuild |
|---|---|---|
| Apple Development certificate | Bundle ID and certificate name | The conditions for being treated as the same app still hold |
| ad-hoc (default) | Code hash | The hash changes, so permissions may be requested again |

Launch at login is implemented with `SMAppService.mainApp` from ServiceManagement.

| Approach | Assessment |
|---|---|
| `SMAppService.mainApp` | Accepted. No separate helper app or LaunchAgent file needed |
| Installing a LaunchAgent plist directly | Rejected. The app would have to install and manage a separate plist file |

## How It Works

- Turn it on and off with "Launch at Login" in the menu bar icon's menu. It is off by default.
- The state is read from the system, not stored in the app. It can also be turned off in System Settings > General > Login Items.
- Turning off approval in System Settings keeps the registration and only blocks the launch. In that case the menu stays checked and shows "Approval Needed in System Settings…".
- If turning it on or off fails, an error code appears the next time the menu opens.

## What Was Confirmed

- On 2026-12-25, the designated requirement (the condition macOS uses to decide whether it is the same app) of the certificate-signed Debug build was compared with that of the `/Applications/MyNotch.app` Release build (with all 16 modules), and the two were identical. It consists of `identifier "io.github.sungmyeonggi.MyNotch"` and an `Apple Development` certificate condition (personal email and team ID masked), and it does not contain the code hash (cdhash) that changes with every build.
- `Info.plist` contains `CFBundleIdentifier = io.github.sungmyeonggi.MyNotch`, `LSUIElement = 1`, and 3 TCC usage descriptions (`NSAppleEventsUsageDescription`, `NSCalendarsFullAccessUsageDescription`, `NSRemindersFullAccessUsageDescription`).
- `codesign --verify --strict /Applications/MyNotch.app` passed, and the `LoginItemTests` automated tests passed.
- The TCC permissions currently used are Spotify automation (music), Calendar (events), Reminders (tasks, optional), Notifications (timer and calendar), pasting from other apps (clipboard, after consent), and Accessibility (workspace window layout, optional). Each is requested only when its feature is first used or requested, and denying one disables only that feature.
- App Sandbox is off. The Release build uses the hardened runtime without `get-task-allow`, so another process of the same user cannot inject code into MyNotch and borrow its permissions. `Config/Release.entitlements` allows only Apple Events, the camera, and Calendar and Reminders. The Debug build has neither, because tests and the debugger need to attach.

## Limitations

- Installation deletes the existing app before copying. `ditto` does not remove old files, so signature verification failed when a Release build was copied over a Debug build.
- Do not move or delete the app after turning on Launch at Login. Turn it on from the app copied to `/Applications`, not the one in the `build` folder.
- The current certificate expires on 2027-11-25. Signing with a new certificate after that may trigger permission prompts again. This has not been checked yet.

## To Check in Practice

The signing conditions were compared only on build output. The user needs to check the items below.

- [ ] Turning it on in the menu adds MyNotch to the login items
- [ ] The app launches automatically after logging out and back in
- [ ] Turning off approval in System Settings shows "Approval Needed in System Settings…" in the menu
- [ ] Rebuilding and reinstalling does not ask for the Spotify permission again
