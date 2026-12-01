# Teach Assist Plus: Research Notes & Plan (draft v0)

Status: **draft, waiting on answers to the open questions (§9).**
Date: 2026-12-01

---

## 1. Goal

A Flutter app for Android that shows YRDSB TeachAssist (TA) marks in a clean UI.

- **Client-side only.** The phone talks directly to `ta.yrdsb.ca`. There is no server, no analytics and no third-party relay.
- **Opt-in "Remember me".** If the student accepts, the password goes in Android Keystore-backed secure storage. The app then logs back in on its own whenever TA ends the session.

---

## 2. What we know about TeachAssist

None of this has been checked against the live site yet, because TA refuses connections from the cloud dev box (see §2.6). It comes from reading three open-source clients, two of which were updated in 2026. Every item needs checking against real HTML before we rely on it.

### 2.1 Endpoints

| Purpose | URL | Notes |
|---|---|---|
| Login | `https://ta.yrdsb.ca/live/index.php?subject_id=0` | Fields: `username` (student number), `password`, `submit=Login`. Both recent clients send these as **GET query parameters**. We should check whether the real form uses POST and use POST if it does, so the password stays out of URLs and server logs. |
| Bad credentials | redirect → `/live/index.php?error_message=3` | Clear signal for "wrong password". |
| Home ("Student Reports") | `/live/students/listReports.php?...` (reached by the redirect after login) | Lists every course. The page contains the text "Student Reports". |
| Course report | `/live/students/viewReport.php?subject_id=NNNNNN&student_id=…` (some clients also send `&school_id=…`) | Assignments, category marks and weights. `subject_id` appears to be 6 digits. |
| Course report, Overall Expectations variant | `/live/students/viewReportOE.php?...` | Completely different layout (see 2.4). Used by some courses, for example French. |
| Guidance appointments | `/live/students/bookAppointment.php?school_id=…&student_id=…&inputDate=…` | Out of scope for v1, but it exists. |

### 2.2 Session

- Cookies: **`session_token`** and **`student_id`**. `school_id` is scraped from links in the HTML.
- Detecting an expired session: TA returns the login page (contains "log in") instead of the content.
- One client notes that **TA can hang for a long time on requests made with an expired session** before it finally redirects to login. That client logs back in ahead of time if the last login was more than about 15 minutes ago. We'll copy the idea: short timeouts, plus a staleness check before making requests.
- The Flutter client turned off automatic redirects and followed them by hand so it could keep cookies from every hop. Worth remembering when we pick an HTTP stack.

### 2.3 Home page structure

- The course table is `<table width="85%">`, with one row per course:
  - Cell 1: `CODE : Course Name<br>Block: P1 - rm. 123`
  - Cell 2: `YYYY-MM-DD ~ YYYY-MM-DD` (start and end dates)
  - Cell 3: one of:
    - a link `current mark = 87.5%` pointing to the report URL
    - `MIDTERM MARK: xx%` or `FINAL MARK: xx%`
    - "Please see teacher for current status…" when the mark is hidden. Report URLs for hidden courses can return the homepage, so don't overwrite the cache with that.
- Courses come in semester 1, semester 2, full-year and summer-school varieties.

### 2.4 Course report structure

- **Standard report (`viewReport.php`)**
  - The assignment table has one row per assignment, followed by a row with that assignment's feedback.
  - Each category cell holds `mark / total = percent%`, then `weight=N` or `no weight`.
  - Categories are identified by **cell background colour**:

    | bgcolor | Category |
    |---|---|
    | `ffffaa` | K: Knowledge/Understanding |
    | `c0fea4` | T: Thinking |
    | `afafff` | C: Communication |
    | `ffd490` | A: Application |
    | `eeeeee` / `dedede` | O: Other/Culminating |
    | `cccccc` | F: Final/Culminating |

  - A separate **weighting table** has a "Course Weighting" column per category (typically term 70% / culminating 30%).
- **OE report (`viewReportOE.php`)**
  - An expectations table: expectation code, description, `xx.x%`, `(total weight: N)`.
  - An "Assessment Tasks" table with columns task, expectation, mark, `/ total`, weight and feedback.
  - A "Final Culminating Task" table.
- Some marks are **levels** (`Level 4-`) instead of percentages, so the model has to handle both.

### 2.5 Prior art

| Project | Stack | Last update | Notes |
|---|---|---|---|
| prmntr/teachassist | React Native / Expo | 2026 | On the Play Store. Most complete: notifications, history, guidance booking, biometric lock, demo account for store review. **GPL-2.0.** |
| lucaslng/teachassist | Flutter | Feb 2026 | Small app. Parses with brittle `nth-child` CSS selectors. **No licence file**, which means all rights reserved. |
| teachassistapp/TeachAssist | React Native | 2023 | "15k+ users". Sent passwords **through a third-party server** (`ta-api.vercel.app`). That's the approach we're avoiding. |

➡ **We will not copy code from any of these.** The GPL licence and the missing licence make copying a problem. We'll write our own parser and use them only as references for how TA behaves.

### 2.6 Network behaviour (observed)

- From the cloud dev container, the TLS handshake to `ta.yrdsb.ca` is **reset by the remote end after about 10 seconds**, even with the domain allow-listed.
- prmntr's client separately warns users to **turn off VPNs**.
- Likely explanation: TA blocks data-centre, VPN or non-Canadian IPs. This is an inference, not confirmed.
- What follows from this:
  - Being client-side is required, not just a preference. A server-side design probably wouldn't even work.
  - CI can't test against the live site. **Parser tests must use saved HTML fixtures.**
  - The app needs a clear "Can't reach TeachAssist. Are you on a VPN?" error.
  - Live testing has to happen on a real device on a Canadian home or school network.

---

## 3. Architecture

```
lib/
  core/            # result types, errors, logging (never logs credentials)
  ta/              # TeachAssist access, no Flutter imports, pure Dart
    ta_client.dart       # HTTP plus cookie jar, timeouts, redirect handling
    session_manager.dart # login, expiry detection, single-flight re-login
    parsers/             # home, report, report_oe, all pure functions taking HTML and returning models
    models/              # Course, Assessment, CategoryMark, Weighting… (immutable)
  data/
    credential_store.dart  # flutter_secure_storage wrapper
    cache/                 # local DB: last snapshot plus grade history
    grades_repository.dart # single source of truth for the UI
  features/        # login, courses, course_detail, settings, (calculator, trends)
  background/      # WorkManager task: refresh, diff, notify
test/
  fixtures/        # REDACTED real TA HTML pages
  parsers/         # one test file per parser and fixture
```

### Proposed packages (open to change)

| Need | Package | Why |
|---|---|---|
| HTTP and cookies | `dio` + `cookie_jar` (or `package:http` with manual cookies) | Interceptors fit "detect expiry → re-login → retry" well. |
| HTML parsing | `html` (dart-lang) | Real DOM. We match on structure, text and bgcolor, not `nth-child` chains. |
| Secure storage | `flutter_secure_storage` | Android Keystore-backed. |
| State management | `riverpod` | Testable, works well with async data. |
| Navigation | `go_router` | |
| Local DB | `drift` (SQLite) | Grade history, for trends and change detection. |
| Background work | `workmanager` + `flutter_local_notifications` | Android WorkManager; minimum period is 15 minutes. |
| Charts | `fl_chart` | |
| App lock (optional) | `local_auth` | |
| Models | `freezed` + `json_serializable` | |

### Why the parser is a separate pure-Dart layer

TA's HTML is old, table-based and changes without notice. Keeping parsers pure has three benefits:

- **Unit-testable against fixtures**, with no network and no Flutter.
- **Fail loudly and precisely.** A parse error says which page and which field broke, and the cached data stays as it was.
- **Runnable from a small Dart CLI** (`dart run tool/ta_probe.dart`) on a home machine, to check the live site.

---

## 4. Credentials, sessions and auto re-login

### 4.1 Storage

- "Remember me" **ON**: `flutter_secure_storage` holds the student number and password, encrypted with an Android Keystore key.
- "Remember me" **OFF**: only the student number is stored. The password stays in memory for the session.
- Credentials never appear in logs, crash reports, URLs we build ourselves (if POST works), screenshots or backups.
  - Set `android:allowBackup="false"` or add backup exclusion rules.
  - Optionally set `FLAG_SECURE` on screens showing grades. Worth asking whether we want that.
- HTTPS only: the network security config disallows cleartext.
- "Sign out" wipes credentials, cookies and cached grades.

### 4.2 Re-login flow

```
request(url)
  ├─ response is real content → done
  └─ response is the login page or a redirect to index.php (session expired)
       ├─ no stored password → send user to login screen (student number prefilled)
       └─ stored password →
            single-flight relogin()   # concurrent requests wait on the same Future
              ├─ success → retry original request once
              ├─ error_message=3 (bad credentials) → STOP, clear password,
              │     ask user to sign in again (password probably changed)
              └─ network/timeout → back off; show cached data with a "stale" badge
```

Guardrails:

- **Never retry bad credentials in a loop.** An unknown lockout policy could lock the student's account.
- At most one re-login in flight at a time, and a cap on attempts per hour.
- Proactive re-login if the last successful auth is older than about 15 minutes, to avoid TA's hang on expired sessions.
- Request timeouts of about 15 seconds.

---

## 5. Features: proposed tiers

**MVP (v0.1)**

1. Login screen with a "Remember me" toggle and a clear explanation of what is stored and where.
2. Course list: code, name, period and room, current mark or midterm/final/hidden state, and overall average.
3. Course detail: assignments; K/T/C/A/O/F breakdown with marks, weights and feedback; category weightings; OE layout support.
4. Pull-to-refresh, offline cache with a "last updated" time, silent re-login.
5. Settings: sign out (wipes everything), theme (light, dark, system).

**v0.2**

6. Background refresh and **"new mark" notifications**.
7. Grade history and trend charts per course.
8. What-if calculator: add or edit hypothetical assessments, or answer "what do I need on the final?".

**Later / maybe**

9. App lock (biometrics or PIN).
10. Home-screen widget.
11. Guidance appointments.
12. Export or share a grade summary.
13. Multiple accounts.

---

## 6. Testing strategy

- **Parser tests** against redacted real HTML fixtures, covering:
  - normal course
  - OE course
  - hidden mark
  - midterm and final marks
  - level-based marks
  - empty course
  - login page
  - bad-credentials page
- **Session manager tests** with a fake HTTP server, covering:
  - expiry, then re-login, then retry
  - bad credentials, then stop
  - concurrent requests during re-login
  - timeouts
- **Widget and golden tests** for main screens, using fixture data.
- **Live smoke test**: `tool/ta_probe.dart`, run by hand on a home network. It is never run in CI and never committed with credentials.
- **CI** (GitHub Actions): `flutter analyze`, `flutter test`, build a debug or release APK as an artifact.

---

## 7. Risks

| Risk | Impact | Mitigation |
|---|---|---|
| TA changes its HTML | App shows nothing or wrong data | Pure parsers with fixtures and precise errors; keep last good cache; release fixes quickly. |
| TA rate-limits or flags automated access | Account flagged or locked | Polite request rate; background refresh no more than every 1–2 h during the day; no retry loops on bad credentials. Optykan's 2018 scraper README says "all my accounts are disabled". Unverified, but worth taking seriously. |
| IP or VPN blocking | "Doesn't work" reports | Clear in-app message. |
| Board policy or acceptable-use concerns | Takedown requests | "Unofficial, not affiliated with YRDSB" disclaimer; no YRDSB or TA logos; data never leaves the device. |
| Play Store policy (impersonation, login review) | Rejection | Neutral name and branding; privacy policy page; offline **demo mode** with fake data for Google's reviewers. |
| Users are minors | Privacy expectations | No analytics or tracking at all; data-safety form says "no data collected". |
| Single-session behaviour (unknown) | Re-login might kick the student out of a browser session, or the other way round | Must find out (question 3.2). |

---

## 8. Milestones (proposed)

| # | Milestone | Done when |
|---|---|---|
| M0 | Scaffold: Flutter project (Android only), lints, CI building an APK | CI green, APK downloadable |
| M1 | `ta/` layer: client, session manager, parsers, fixtures, tests, `ta_probe` CLI | Probe logs in from a home machine and prints parsed courses |
| M2 | Login + secure storage + course list + silent re-login | Usable app on a phone |
| M3 | Course detail (standard and OE), feedback, weightings | Matches the website for real courses |
| M4 | Offline cache, history, polish, sign-out wipe | Survives airplane mode and expired sessions |
| M5 | Background refresh + notifications | Notified within about 1–2 h of a new mark |
| M6 | What-if calculator, trends, app lock, release signing, store listing (if publishing) | v1.0 |

---

## 9. Open questions

These are being asked in chat; this section will be updated with the answers.

1. **Scope and distribution**: YRDSB only? Personal or sideloaded APK, or Play Store? Final name? Open source, and under which licence?
2. **Feature priorities**: which items in §5 are in the MVP?
3. **TA behaviour**:
   - How does the daily boot actually happen?
   - Does logging in on one device end the session on another?
   - Any known lockout after failed attempts?
4. **Design**: Material You or a custom look? References or mockups? How to show percentages vs levels?
5. **Dev logistics**:
   - Redacted HTML samples from the user, since TA blocks the cloud box.
   - The user's local setup: Flutter, Android Studio, a test phone.
   - Flutter experience level, and who writes what.
