# Phone CCTV

Old phone = camera, your phone = viewer. Video goes phone-to-phone over WebRTC;
your shared hosting handles accounts, signaling (HTTP polling), motion events and snapshots.

## Backend (shared hosting, CI3 in /cctv)
1. Fresh install: import `backend/sql/schema.sql`.
   Upgrading from Phase 1: import `backend/sql/phase2_migration.sql` ONCE instead.
2. Upload `backend/application/controllers/Api.php` to `cctv/application/controllers/`.
3. Optional settings in `application/config/cctv.php` (defaults used if absent):
   `$config['retention_days'] = 7;  $config['max_events_per_user'] = 300;  $config['ntfy_server'] = 'https://ntfy.sh';`
4. The first snapshot creates `cctv/uploads/` (blocked from web access, served only through the API).

## App (GitHub Actions builds the APK)
Push to `main`, then download the `phone-cctv-apk` artifact from the Actions run.
The API address default is in `app/lib/config.dart` (or set the `API_BASE` secret).

## Features
- Live video + audio, two-way talk (Talk button on the viewer)
- Camera phone: switch front/back, flashlight, orientation lock, quality, dim screen,
  foreground service so it keeps running with the screen off
- Motion detection (sensitivity + optional night schedule) -> snapshot saved + phone notification
- Motion events list with photos (auto-deleted after the retention period)
- Phone alerts use the free ntfy app: open "Phone alerts" in the app for your private topic

## Known limits
- Android only for the camera role. Strict mobile networks may need a TURN server (`config/cctv.php`).
- Some phone brands (Tecno, Infinix, Xiaomi, etc.) kill background apps: set the app to
  "unrestricted" battery use (camera screen > sensor icon > Allow background running).
- No video clip recording and no battery-level reporting yet.
