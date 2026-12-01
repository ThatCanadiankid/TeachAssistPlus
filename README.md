# Teach Assist Plus

An unofficial Android app that shows your **YRDSB TeachAssist** marks in a clean, modern UI.

<p>
  <img src="docs/screenshots/home.png" width="200" alt="Course list">
  <img src="docs/screenshots/course.png" width="200" alt="Course detail">
  <img src="docs/screenshots/levels.png" width="200" alt="Level-based course">
  <img src="docs/screenshots/home_dark.png" width="200" alt="Dark mode">
</p>

> **Not affiliated with YRDSB or the TeachAssist Foundation.** Use of TeachAssist is subject to the Board's Appropriate Use of Technology policy.

## Features

- **Course list** with current, midterm and final marks, plus your semester average.
- **Course detail:**
  - category breakdown (K/T/C/A/…, including custom categories) with TeachAssist's weights
  - every assessment, with its marks, weights and teacher feedback
- **Levels or percentages.** If a teacher reports a course in levels, you see levels, with a toggle to see percentages.
- **Stays logged in.** With "Remember me" on, the app logs back in when TeachAssist signs you out, which happens about daily.
- **New-mark notifications.** It checks about every 2 hours, and only with "Remember me" on.
- **Works offline.** Your last marks are cached on the phone.
- **Update prompts.** When a new version is released you're offered the update, and after updating you see a short "What's new".
- **Light and dark themes**, plus a **demo mode** with made-up data.

## Privacy

- There is **no server**. Your login and marks only go between your phone and `ta.yrdsb.ca`.
- The app also asks GitHub's public API whether a newer release exists. Nothing about you is sent.
- If you choose "Remember me", your password is stored **encrypted with a key in the Android Keystore**. Otherwise only your student number is kept, to prefill the login form.
- **No analytics, no tracking, no ads.** Android backups are turned off, so nothing is copied off the device.
- **Sign out** wipes your password, session and cached marks.

## Install

Download `teach-assist-plus.apk` from the latest **Release**. Open it on your phone and allow "install unknown apps" when asked. After that, the app tells you when an update is out.

> TeachAssist blocks many VPN and cloud IP addresses. If the app can't connect, turn off your VPN.

## Development

You need Flutter **3.50+** (Dart 3.14) and Android Studio with an emulator or a phone.

```bash
flutter pub get
flutter test          # parsers, maths, session, controller; no network needed
flutter run           # on an emulator or phone
```

### Project layout

```
lib/
  ta/          TeachAssist access (pure Dart): parsers, grade maths, HTTP client, session/re-login
  data/        secure credential storage, cache, refresh/diff logic, settings, demo data
  app/         theme, shared widgets, app controller
  features/    screens: login, course list, course detail, settings
  background/  2-hourly WorkManager check and notifications
test/
  fixtures/    real TeachAssist pages (redacted) and synthetic variants
tool/
  screenshots/ renders the screens to PNG with demo data
  icon/        renders the launcher icon
docs/PLAN.md   research notes, TeachAssist page structure, decisions
```

### Previewing the UI without a device

```bash
flutter test tool/screenshots/screenshots_test.dart --update-goldens
# → tool/screenshots/out/*.png
```

### Release signing

Each CI build otherwise gets a new throwaway debug key, so friends couldn't install updates over an older version. To sign every build with the same key:

1. Create a keystore once and keep it somewhere safe. Never commit it.

   ```bash
   keytool -genkey -v -keystore release.jks -keyalg RSA -keysize 2048 -validity 10000 -alias teachassistplus
   ```

2. Add these repository secrets on GitHub (Settings → Secrets and variables → Actions):
   - `TAP_KEYSTORE_BASE64`: the output of `base64 -w0 release.jks`
   - `TAP_KEYSTORE_PASSWORD`
   - `TAP_KEY_ALIAS`: `teachassistplus`
   - `TAP_KEY_PASSWORD`

3. For local release builds, use `android/key.properties` instead (git-ignored). See `android/app/build.gradle.kts`.

### Branches and releases

- Work happens on **`dev`**. Each push there runs analysis and tests, and builds an APK (Actions artifact). Nothing reaches users.
- Every push to **`main`** also publishes a GitHub Release tagged `v<version>-<build>`. The build number is the CI run number. Installed apps see the release and offer the update.
- Publishing **requires the signing secrets above**. Without them the release job fails on purpose, because an APK signed with a different key can't install over the app.
- For each user-facing change, add an entry to **`assets/whats_new.json`** and bump `version:` in `pubspec.yaml`. That entry becomes the release notes and the in-app "What's new". A test fails if the pubspec version has no entry.

## Licence

MIT. See [LICENSE](LICENSE). The bundled Montserrat font is under the SIL Open Font License (`assets/fonts/OFL.txt`).
