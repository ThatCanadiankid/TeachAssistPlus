# Development

You need Flutter **3.50+** (Dart 3.14) and Android Studio with an emulator or a phone.

```bash
flutter pub get
flutter test          # parsers, maths, session, controller, assistant; no network needed
flutter run           # on an emulator or phone
```

The first build also downloads the on-device AI engine's native library (LiteRT-LM, from GitHub) through a Dart build hook, so it needs internet access.

## Project layout

```
lib/
  ta/          TeachAssist access (pure Dart): parsers, grade maths, HTTP client, session/re-login
  data/        secure credential storage, cache, refresh/diff logic, settings, demo data
  app/         theme, shared widgets, app controller
  features/    screens: setup, login, course list, course detail, history, goals, calculator, settings
    assistant/ AI assistant screens: guided setup, chat, memory, settings section
  assistant/   AI assistant logic: tools that do the maths, course lookup, memory, prompt,
               Claude / OpenAI-compatible / on-device backends, phone check
  background/  30-minute WorkManager check and new-mark notifications
  system/      Android permissions and device info (MainActivity method channel)
  update/      in-app updates from GitHub Releases
test/
  fixtures/    real TeachAssist pages (redacted) and synthetic variants
tool/
  screenshots/ renders the screens to PNG with demo data
  icon/        renders the launcher icon
docs/PLAN.md   research notes, TeachAssist page structure, decisions
```

## Previewing the UI without a device

```bash
flutter test tool/screenshots/screenshots_test.dart --update-goldens
# → tool/screenshots/out/*.png
```

## Release signing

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

## Branches and releases

- Work happens on **`dev`**. Each push there runs analysis and tests, and builds an APK (Actions artifact). Nothing reaches users.
- Every push to **`main`** also publishes a GitHub Release tagged `v<version>-<build>`. The build number is the CI run number. Installed apps see the release and offer the update.
- Publishing **requires the signing secrets above**. Without them the release job fails on purpose, because an APK signed with a different key can't install over the app.
- For each user-facing change, add an entry to **`assets/whats_new.json`** and bump `version:` in `pubspec.yaml`. That entry becomes the release notes and the in-app "What's new". A test fails if the pubspec version has no entry.
