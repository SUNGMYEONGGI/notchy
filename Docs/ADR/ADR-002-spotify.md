# ADR-002: Integrate Spotify and Apple Music with Apple Events

- Status: Accepted
- Date: 2026-12-25
- Related items: S0-04, S0-05, MED-01

## Decision

Call the scripting definition published by the Spotify app (`Spotify.sdef`, checked in 1.3.13) directly with Apple Events.

| Approach | Assessment |
|---|---|
| Apple Events | Accepted. Provides the title, artist, playback state, and previous, play/pause, and next, with no key or login |
| Spotify Web API | Rejected. Needs a network and account authentication, which does not fit the offline-first principle |
| System Now Playing (MediaRemote) | Rejected. Private API |

## How It Works

- Events are sent only to the pid of a running Spotify. Sending by app name could launch Spotify when it is closed.
- Sending events and checking permission happen on a dedicated serial queue. The screen does not freeze while a permission prompt is open, and the order of button presses is kept.
- Permission is requested only when the notch expands or a button is pressed. It is never requested at launch or during background updates.
- There is no periodic polling. State is read again only when the notch expands, a button is used, Spotify launches or quits, or a playback state notification arrives.
- Clicking a button does not pin the panel, so skipping a track does not take keyboard focus.

## Apple Music

Added on 2026-12-26. The structure found in `com.apple.Music.sdef` on macOS 27 is almost the same as Spotify's, so both use the same code and only the differing values live in `MusicApp`.

| Item | Spotify | Apple Music |
|---|---|---|
| Command suite | `spfy` | `hook` |
| Track length | Milliseconds (the dictionary says seconds) | Seconds |
| Cover | Image address `aUrl` | Raw data `pRaw` of `artwork 1`. Reads up to 12MB and keeps it in memory only |
| Change notification | `com.spotify.client.PlaybackStateChanged` | `com.apple.Music.playerInfo` |

- The default is automatic. It shows the app that is playing, and checks Spotify first when both are running. A paused track stays until another app starts playing.
- In automatic mode, the Apple Music permission is requested when you open the Media tab while Spotify is closed and Apple Music is running. If you use only Spotify, you see no extra permission prompt.
- Shuffle, repeat, and app volume can be read and written in both apps. Repeat is on or off in Spotify, and off, all, or one in Apple Music. Buttons are hidden for values that cannot be read.
- For tracks without a length, such as radio, the progress bar is hidden and the track name reported by the station is shown.
- Browser tab control was left out. The user would have to turn on "Allow JavaScript from Apple Events" in the browser, and an app that only wants to control music would gain access to the content of every page.

## Limitations

- `com.spotify.client.PlaybackStateChanged` and `com.apple.Music.playerInfo` are undocumented notifications. Their contents are not used; they only signal that state should be read again. If the notifications disappear, a track change is not reflected until the notch is expanded again.
- Right after a button press, the previous track may show briefly.
- If the music app does not respond within 2 seconds, error code -1712 is shown. The next update tries again.
- Automation permission is tied to the app signature. Rebuilding with an ad-hoc signature can trigger the permission prompt again, so the fixed certificate in `Config/Local.xcconfig` is used. Whether the permission really persists is checked in S0-05.

- Behavior with the real Apple Music app has not been checked yet. `current track` may not be readable for streamed tracks that are not in the library, in which case only the app name and buttons are shown.

## Checked with Real Spotify

Automated tests used fake responses. The user checked the behavior with the real Spotify app on 2026-12-25.

- [x] No permission prompt at launch; it appears the first time the notch expands
- [x] After allowing access, the title and artist match Spotify
- [x] While hovering, all 3 buttons respond to the first click and the app you were typing in keeps focus
- [x] Changing or pausing the track in Spotify updates the expanded notch automatically
- [x] Quitting Spotify shows a message, and expanding the notch does not relaunch Spotify
- [x] Turning the permission off shows a message and a settings button, and turning it back on recovers
