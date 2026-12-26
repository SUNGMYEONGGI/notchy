# ADR-004: Module Contract and Local JSON Storage

- Status: Accepted
- Date: 2026-12-25
- Related items: CORE-03, CORE-05, FILE-01, CLIP-01 to 03, PROD-01 to 05, SYS-01 to 03, MED-03

## Decision

Each feature is one `NotchModule`, and modules included in the app are registered with one line each in the list in `App/Modules.swift`.

- `init` does nothing. Observation and timers start in `start()` and all stop in `stop()`. A module that is turned off uses no CPU.
- Modules do not reference each other. Anything worth announcing goes to `NoticeCenter`, which decides priority and expiry.
- Notices do not expand the notch automatically. They appear briefly beside the collapsed notch.

Data is stored in one JSON file per module.

| Approach | Assessment |
|---|---|
| JSON file (`JSONStore`) | Accepted. With a few hundred items, rewriting everything is fast enough, and the user can open the file directly |
| SQLite, SwiftData | On hold. Switch if items grow into the thousands and saving becomes slow |

## Data Protection

- Folders are saved with 0700 permissions and files with 0600, and files are replaced in one step. Nothing is encrypted.
- Files that cannot be parsed are renamed and kept, not deleted. Files that cannot be opened are never overwritten. `JSONStore` refuses to save until it can read the file again, so modules do not need their own checks.
- The file shelf stores only bookmarks. PDF and image results are always new files, with a number added when names conflict.

## Clipboard Privacy

- The clipboard is not read until the user consents by pressing "Start Recording".
- Content marked as confidential or transient, and content copied from excluded apps, is not stored.
- Items past the retention period or maximum count are deleted. Pinned items stay.
- macOS has no clipboard change notification, so the change count is checked periodically. The content is read only when the count changes.

## Limitations

- Clipboard exclusion is based on the frontmost app at the moment of copying, so content copied by a background app may not be told apart.
- Keep awake cannot prevent sleep when the lid is closed or the user chooses Sleep.
- Meeting links open only https addresses of known meeting services.
