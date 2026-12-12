# Phone CCTV - Phase 1 (live view)

Old phone = camera, your phone = viewer. Video goes phone-to-phone over WebRTC;
your shared hosting only handles accounts and the signaling handshake (HTTP polling).

## 1. Backend (shared hosting)
1. Import `backend/sql/schema.sql` into your MySQL database (phpMyAdmin).
2. Copy into your CI3 project, keeping paths:
   - `backend/application/controllers/Api.php`
   - `backend/application/config/cctv.php`
3. Make sure `application/config/database.php` points at the database, and that CSRF protection is off for this controller (CI3 default is off).
4. Use HTTPS. Test: open `https://YOURDOMAIN/index.php/api/ice_config` -> should return `{"error":"Unauthorized"}`.

## 2. Build the APK (GitHub Actions)
1. Push this whole folder to a GitHub repo (branch `main`).
2. Repo > Settings > Secrets and variables > Actions > New secret:
   `API_BASE` = `https://YOURDOMAIN/index.php/api`
3. Actions tab > "Build APK" > run. Download the `phone-cctv-apk` artifact, unzip, install the APK on both phones.

## 3. Use it
- Phone A (old phone, plugged in): log in > "Use this phone as camera". Keep the screen on.
- Phone B: log in with the same account > tap the camera.
- Idle camera checks in every 4s, so the first connection takes a few seconds.

## Known limits (Phase 1)
- No foreground service yet: the camera phone must keep the app open with screen on (wakelock is enabled).
- Strict mobile networks may need a TURN server: add one in `config/cctv.php`.
- Android only for the camera role.
