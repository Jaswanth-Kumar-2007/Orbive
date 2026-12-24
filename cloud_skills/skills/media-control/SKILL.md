---
name: media-control
version: 1.1.0
author: built-in
description: "Play music in Spotify and other apps by operating the app on screen, control playback keys and open Maps searches."
platforms: [android]
permissions: [accessibility_service]
tools: [media_control, media_now_playing, maps_search, maps_directions, ui_observe, ui_tap_element, ui_click, ui_tap_at, ui_type, ui_submit, ui_scroll, ui_swipe, ui_press, app_list, app_open]
requires: []
sensitivity: low
---
# Instructions

- `media_control` sends play/pause/next/previous to whatever app is playing. `media_now_playing` reports the current track (needs Notification access).
- **Play a song / artist / playlist in Spotify (or another music app):** do it like a person would, with the pointer visible:
  1. `app_list` if you do not know the package (Spotify is `com.spotify.music`), then `app_open`.
  2. `ui_observe`. If a different tab is showing, tap the "Search" tab (bottom bar) with `ui_tap_element`.
  3. Tap the search box ("Search" / "What do you want to play?"), `ui_type` the name the user said (the pointer visits the keyboard keys), `ui_submit` with purpose "search".
  4. `ui_observe` and tap the best matching result (the track or artist title). If the user said "go down and pick the next one" or "the third one", `ui_scroll` down and observe again; count results in the order shown.
  5. On an artist or album page tap the green Play / Shuffle play button (or the first track). Verify with `media_now_playing` or `ui_observe` and tell the user what is playing.
  6. If a Premium / ad / "Not now" popup blocks the screen, tap the dismiss option; never subscribe, pay or log in.
- `maps_search` shows places; `maps_directions` starts navigation (asks the user first).

# Safety restrictions

- Do not claim a song started playing until you saw it on screen or in `media_now_playing`.
- Never enter passwords, subscribe, or accept payment screens.
