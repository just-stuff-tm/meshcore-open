# Watch Trails

Companion radios with a GPS and the watch trail firmware feature (for example the LilyGO T-Impulse Plus build) record GPS trails on the radio and can lead you back along them (backtrack). The app shows **Settings → Trails** only when the connected radio reports the `trail` custom variable, or when trails are already saved in the app.

## What the screen does

- **Status:** switches for recording, backtrack and haptic buzz, the backtrack target (retrace the trail or go straight to the start), the trail being followed, and storage on the radio (points used of the budget, trails, favourites).
- **Sync:** on connect the app pulls every trail the radio has not marked synced, saves it in the app, then marks it synced on the radio. A trail still being recorded is copied but not marked, so it syncs again when finished. The sync button runs it on demand.
- **Saved trails:** kept in the app until you delete them, also after the radio drops them. Each row shows the date, duration, distance and number of points; a watch icon means the trail is still on the radio.
- **Trail detail:** the trail on the map (start and finish marked), plus:
  - **Favourite** (star): pins the trail on the radio so it is never dropped. The radio holds 4 favourites; when it is full the app says so and nothing changes. A trail that is no longer on the radio becomes an app-only favourite.
  - **Rename**, **Export GPX** (same save/share path as the contact GPX export), **Delete** from the app, **Delete from fob**.
  - **Send to fob:** uploads the trail as a favourite. *Follow the route forward* reverses it so backtrack leads from the first point to the last; *Return along it* sends it as recorded so backtrack leads back to the start.
  - **Backtrack this trail:** selects the trail on the radio for backtrack.

## On the main map

Saved trails are drawn on the node map (pink; favourites in yellow and thicker). When the fob is backtracking along a saved trail, that trail is drawn thickest and a green flag marks where backtrack leads (the trail's first point). The map legend lists the trail entries; tap the **Trail** row, or use **Show trails on the map** in the map filter sheet, to hide or show them (on by default).

Nothing here transmits over LoRa. All commands go over the companion connection (BLE, USB or TCP).

## Radio limits (T-Impulse Plus build)

20 trails, 32,768 points in total, 8,192 points per trail, 4 favourites. When space runs out the radio drops the oldest finished trail that is not a favourite, synced or not, so connect the app now and then to keep everything.

## Protocol

Command and reply code `0xD0`, little-endian, `[0xD0][sub][args]`. Data replies start `[0xD0][sub]`; other subcommands reply `RESP_CODE_OK`, or `RESP_CODE_ERR` with 2 not found, 3 full, 4 bad state, 5 I/O, 6 bad argument.

| Sub | Name | Request args | Reply |
|-----|------|--------------|-------|
| 0x01 | Status | – | `rec u8, back u8, buzz u8, target u8, active_id u16, follow_id u16, trails u8, pins u8, used_points u32, budget u32, max_trails u8, max_pins u8` (22 bytes) |
| 0x02 | List | `start u8` | `total u8, start u8, n u8, n × entry` (entry 16 bytes: `id u16, flags u8, reserved u8, start_epoch u32, end_epoch u32, points u32`) |
| 0x03 | Read | `id u16, offset u32, max u8` | `id u16, offset u32, total u32, n u8, n × point` |
| 0x04 | Delete | `id u16` | OK |
| 0x05 | Synced | `id u16, 0/1` | OK |
| 0x06 | Favourite | `id u16, 0/1` | OK, ERR 3 when 4 are pinned |
| 0x07 | Control | `what u8, value` (1 recording, 2 backtrack, 3 buzz, 4 target 0 retrace / 1 start, 5 select `id u16`) | OK |
| 0x08 | Upload begin | `points u32, start_epoch u32` | `id u16` |
| 0x09 | Upload data | `id u16, offset u32, n u8, n × point` | OK |
| 0x0A | Upload end | `id u16` | OK |
| 0x0B | Delete all | – | OK |

Entry flags: 1 favourite, 2 synced, 4 uploaded, 8 recording, 16 partial. A point is 18 bytes: `epoch u32, lat i32, lon i32` (micro-degrees), `alt i16` (m), `speed u16` (cm/s), `course u16` (0.01°, `0xFFFF` unknown). The app sends 8 points per frame to stay within the 172-byte frame limit. Backtrack runs from a trail's last point to its first.

Custom variables (also settable from the radio's own buttons): `trail`, `backtrack`, `trail_buzz`, `trail_target`, `trail_follow`.

Saved trails live in the app's support directory (`watch_trails/<key>.bin`, raw 18-byte points) with an index in shared preferences; on web the points are stored base64 in preferences.

## Private tracker (design only, disabled)

`kWatchTrackerEnabled` in `lib/services/watch_trail_service.dart` is `false` and nothing is wired to it. The planned design: while recording, the radio sends its position at a set interval either on a private channel or as a direct message to your own companion, with the interval, destination and a hard airtime cap set from this screen. It needs a firmware change and will not be turned on or tested on air without the radio owner's explicit go-ahead, since it transmits.
