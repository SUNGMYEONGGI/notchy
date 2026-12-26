# ADR-007: Keep JSON Storage, and When to Switch to SQLite

- Status: Accepted
- Date: 2026-12-26
- Related items: issue #24, [ADR-004](ADR-004-modules-storage.md)

## Decision

Keep `JSONStore`. Even with 10,000 items, one save finishes within a single frame (16ms).

These are the times `StoreScaleTests` took to save and read clipboard items, measured once each with a Debug build on an Apple silicon Mac.

| Items | File Size | Save | Read |
|---|---|---|---|
| 500 | 0.3MB | 1.0ms | 1.0ms |
| 2,000 | 1.3MB | 3.4ms | 3.8ms |
| 10,000 | 6.6MB | 15.5ms | 18.3ms |

The clipboard is limited to 200 items by default and 5MB of unpinned text, so it does not exceed this range.

## When to Reconsider

- When a file exceeds 20MB or one save takes more than 50ms
- When a feature needs to find part of the data without reading all of it

If a switch happens, modules move one at a time. The existing JSON is read and inserted into SQLite in one transaction, the counts are compared, and the original is kept under a new name. `Backup` copies the whole folder, so a step that merges the WAL must be added before copying.

## Distribution

`Scripts/package.sh` creates the files for GitHub Releases. There is no paid Developer ID, so the app is not notarized, and people who download it have to allow it themselves in System Settings the first time they open it.
