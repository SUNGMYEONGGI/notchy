# ADR-006: Automation Safeguards and External Script Policy

- Status: Accepted
- Date: 2026-12-25
- Related items: WORK-03, DEV-01 to 04, RES-03, AUTO-01 to 03

## Decision

Every module that can run external programs and user scripts (`Workspace`, `Developer`, `Research`, `Automation`) goes through the shared runner and the same checks before running.

| Layer | Safeguards | Purpose |
|---|---|---|
| `ProcessRunner` | Allowlist of absolute paths, argument array (no shell), only basic environment variables passed, time limit, process group termination on cancel (`SIGTERM` → `SIGKILL`), output size limit | Prevents shell injection, leaking tokens in environment variables, zombie processes, and runaway memory use |
| `Redactor` | Replaces the home path, redacts key, token, and password patterns, keeps the last 4,000 characters | Helps keep secrets from appearing as is in logs and on screen |
| `ScriptLibrary` | Owner check (the user or root), no group/other write permission (`go-w`), execute permission check, up to 50 log entries | Prevents running files that could have been tampered with, and duplicate runs between the launcher and automation |
| `AutomationModule` | Global kill switch, duplicate-run prevention, monotonic-clock cooldown, test without side effects (dry-run), confirmation gate (`requiresConfirmation` or `script.confirms`), automatic stop after 3 failures in a row | Prevents infinite loops, malfunctions, and running risky actions without confirmation |
| `FolderTidy` | Only regular files directly inside the folder, moves only within the same folder with `renamex_np(RENAME_EXCL)`, no deleting or overwriting, undo record saved before moving | Prevents losing files and moving them to another volume |
| `OpenTarget` | Blocks `file:`, `javascript:`, and `data:` | Prevents registered addresses from running local files or scripts |

## How It Works

- **Rule model**: schedules (weekday and time), app switches, folder changes (extension filter), and device events (power connected or disconnected, wake from sleep, unlock, volume mounted) are defined as type-safe enums, and each connects to one action: send a notice, open an item, run a registered script, or tidy a folder.
- **Detection**: uses `NSWorkspace` notifications, `DistributedNotificationCenter` (`com.apple.screenIsUnlocked`), `IOPowerSources` notifications, a `DispatchSource` on the folder opened with `O_EVTONLY`, and wall-deadline timers, so there is no idle polling.
- **Pending confirmation**: rules that need confirmation and scripts with `confirms` on do not run right away when triggered automatically. They show a notice and a pending banner, and run only when the user presses `Run`.
- **Folder tidy**: choosing this action in the rule editor turns on "Confirm before running". With a folder change condition, it runs 5 minutes after the last change and ignores changes in the category folders, so tidying does not trigger more tidying. Files the user has moved back are not moved again automatically. A test (dry-run) only records the list of files to move.
- **Automatic stop**: when `.failed`, `.timedOut`, or `.exited` occurs 3 times in a row, the rule is turned off and a notice is sent. Turning it back on resets the failure count.
- **Stop everything**: turning off the global toggle in the notch or Settings removes all watchers and schedule timers, immediately cancels running actions and automation scripts, and clears pending requests.

## Limitations and Known Issues

- `Redactor` is a regex-based aid, so it cannot perfectly redact secrets in every format.
- Schedule triggers that passed while the app was closed are not run retroactively.
- The app cannot block file deletion or network requests that a script performs itself. Always keep "Confirm before running" on for risky scripts.
- `folderChanged` watches for changes in the directory's file list, sizes, and modification times with a debounce, and does not watch deep changes inside subfolders.
- `GitClient` blocks `filter`, `fsmonitor`, `hooksPath`, and `showSignature` from repository config and remote fetches in partial clones, and `DockerClient` queries only `unix://` local socket contexts.
