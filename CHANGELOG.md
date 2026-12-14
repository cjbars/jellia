# Changelog

The section for a version goes into its GitHub release notes.

## 0.2.0

### New

- Navidrome support, with two ways to sign in: over its Jellyfin API (`ND_JELLYFIN_ENABLED=true`) or over
  the Subsonic API. Pick one on the sign-in screen; the server address can be the root or the address
  copied from the browser.
- 0–5 star ratings for tracks (in lists and the player) and albums (in the album header).
- Artist top tracks: your own most played on Jellyfin, popular tracks from Navidrome's metadata agents
  over Subsonic.
- Similar artists and albums on artist and album pages.
- When macOS blocks local network access, Jellia says so and offers a button that opens the right
  Settings pane.

### Fixed

- Streaming from a server whose address has a path (for example `/jellyfin`).
- A track shows its own artist rather than the album artist; artists that only appear on tracks are
  listed too.
- Playback stop is reported when switching tracks, at the end of a track and on quit.
- Smart playlist collages no longer get stuck on a placeholder image.
- The playing indicator redraws less often and pauses while the window is inactive.
- No burst of `429 Too Many Requests` when loading many covers.

### Known issues

- After signing in over Subsonic, going back to 0.1.6 cannot open the saved session: sign out and sign in again.
- Over Subsonic, playback position is not synced and artists have no "appears on" list.
- Star ratings were tested against Navidrome only, not against a Jellyfin server.
