# MyNotch 7-Day Real-Use Log (S3-06)

- Installed version: `/Applications/MyNotch.app` (Release build, local Apple Development signature)
- Period: start date to end date (7 days)
- Goals: whether app switching feels reduced, 0 cases of data loss, 0 crashes, average idle CPU of 1% or less, and RSS of 150MB or less

| Day | Date | Modules Used Most | How App Switching Felt | Errors and Annoyances | Data Loss and Crashes |
|---|---|---|---|---|---|
| Day 1 |  |  |  |  |  |
| Day 2 |  |  |  |  |  |
| Day 3 |  |  |  |  |  |
| Day 4 |  |  |  |  |  |
| Day 5 |  |  |  |  |  |
| Day 6 |  |  |  |  |  |
| Day 7 |  |  |  |  |  |

## Long-Run Measurement

Command for the 8-hour continuous run (run it while the app is open):

```bash
Scripts/soak.sh 480 60
```

- Log location: `~/Library/Logs/MyNotch/soak-*.csv`
- What to check: whether the app exited, average CPU%, maximum RSS MB, number of wakes from sleep, and number of `~/Library/Logs/DiagnosticReports/MyNotch-*` crash reports

## Checklist After Real Use

- [ ] Turn on Launch at Login, then log out and back in to confirm the app launches automatically
- [ ] Turn off the login item in System Settings and confirm the menu shows "Approval Needed in System Settings…"
- [ ] Check whether the Spotify automation permission is requested again after rebuilding and reinstalling
- [ ] Confirm calendar notices arrive while the notch is hidden
- [ ] Confirm the Calendar tab reflects a Calendar permission change made in System Settings
- [ ] Confirm the last character is kept when saving snippets, notes, and tasks while composing Korean text
- [ ] Confirm multi-page TIFF conversion
- [ ] Confirm workspace window layout (with the Accessibility permission allowed), and that only app launching works when it is denied
- [ ] Confirm the automation kill switch, dry-run, and pending confirmation banner work
