# Teach Assist Plus: Plan (v1)

Last updated 2026-12-01.

An unofficial, client-side Android app (Flutter) that presents YRDSB TeachAssist (TA) marks in a clean UI. There is no server: the phone talks directly to `ta.yrdsb.ca`.

---

## 1. Decisions

| Topic | Decision |
|---|---|
| Board / server | YRDSB. The base URL is configurable in Settings, with `https://ta.yrdsb.ca` as the default. |
| Audience | Friends. APKs come from GitHub Releases or CI artifacts; no Play Store for now. |
| Licence | MIT, FOSS (public repo). |
| Accounts | One account per install. |
| Sessions | TA allows several concurrent sessions, so automatic re-login won't kick the user out of a browser. |
| "Remember me" off | When TA ends the session, the user just logs in again; the student number stays prefilled. |
| Guidance appointments | Out of scope for now. |
| Background refresh | Every ~2 h (Android WorkManager). Needs "Remember me". |
| Screenshot blocking | No. |
| Marks display | Percent by default. If a teacher reports a course as levels, show levels, with a toggle to see the percentage. |
| Look and feel | Warm peach, coral and charcoal palette; white rounded cards; playful circle blobs. Taken from the reference image the user supplied. |
| Who builds it | Claude writes all of it. The user tests on a Fedora laptop (Android Studio + emulator) and a phone. |

---

## 2. TeachAssist, confirmed from real pages (2026-12-01)

Redacted copies of the saved pages live in `test/fixtures/`.

### 2.1 Login

- Two login pages exist: `GET /yrdsb/` and `GET /live/index.php`. Both serve the same form.
- The form is `<form action="…/index.php" method="post">` with fields `username`, `password` and `submit=Login`. **We POST**, so the password never appears in a URL.
- Bad credentials → `/live/index.php?error_message=3`. That page has `<h2><font color="red">Invalid Login</font></h2>`, plus the same form again.
- Success → redirect to `/live/students/listReports.php?student_id=NNNNNN`.
  - Cookies: `session_token` and `student_id`.
  - We follow redirects ourselves so we keep the cookies from every hop.
- Detecting the login page: it contains `name="loginForm"`, or a `password` input. That's how we spot an expired session.
- The login page footer states that use is subject to the Board's "Appropriate Use of Technology" policy.

### 2.2 Student Reports (home): `listReports.php`

- `<h1>Student Reports for <student number></h1>`, plus a `logout.php` link.
- Course table `<table width="85%">`. Header row: *Course Name | Date | Mark*. Then one row per course:
  - **Cell 1:** `MHF4U1-3 : Advanced Functions <br> Block: P2 - rm. 353`.
    - The name can be empty, e.g. `LUNCH-1 :` or `NOCOURSE-9 :`.
    - The code includes a section suffix (`-3`).
  - **Cell 2:** `2026-09-08 ~ 2027-02-02`.
  - **Cell 3**, one of:
    - plain text "Please see teacher for current status regarding achievement in the course". Hidden or no mark; no link.
    - optional `<span …>MIDTERM MARK: 81%</span>` (FINAL MARK presumably looks the same), then optional `<a href="…viewReport.php?subject_id=NNNNNN&student_id=NNNNNN"> current mark =  84.1%</a>`.
- The rest of the page:
  - school name `<h2>`
  - a yesterday/today/tomorrow calendar with **day cycle** ("Day 1")
  - links containing `school_id=NN`
  - the appointment booking form, which we ignore

### 2.3 Course report: `viewReport.php?subject_id=…&student_id=…`

- **Header:** `<h3><student number> in</h3><h2>MHF4U1-3</h2>`.
- **Assessment table.** Its header row lists the course's categories **dynamically** as `<td bgcolor="ffffaa"><b>Knowledge/Understanding</b></td>`.
  - Seen so far: K `ffffaa`, T `c0fea4`, C `afafff`, A `ffd490`, F "Final Culminating" `cccccc`, **P "Attendance and Participation" `ffdddd`**, which is a custom one.
  - ⇒ Categories are read from the header, not hard-coded.
- **Each assessment is two rows:**
  - Row 1: `<td rowspan="2">Name</td>`, then one cell per category, either:
    - `9.5 / 11 : 86% <br><font size="-2">weight=11</font>` (`id="e,<markId>"`), or
    - `&nbsp;` (not assessed in that category).
  - Row 2: `<td colspan="N" bgcolor="white">feedback or &nbsp;</td>`.
- **Cell background states:**

  | Background | Meaning | Mark text | Counts towards mark? |
  |---|---|---|---|
  | `#ffaaaa` | not handed in or not marked yet | ` / 4 : ` (empty mark) | No |
  | `#999999` | "No Mark" | — | No |
- **Category averages table:** `K : Knowledge/Understanding | 89.6%` (empty if no marks).
- **Category weights** appear only in the rose-chart image URL: `rose_custom.php?category[]=K&weight[]=0.2&value[]=0.896…&category[]=T&weight[]=0.15…`. They sum to 1.0.
- **Course mark:** a big `<div>` holding ` 84.1%`, plus `report generated on 2026/12/01 10:15`.
- An HTML comment contains a PHP `print_r` of the marks. We **ignore it**; it's not stable.
- **Maths (checked against the fixture; it reproduces 84.1% exactly):**
  - Category average = Σ(mark/max × weight) / Σ weight, over cells that count.
  - Course mark = Σ(cat weight × cat avg) / Σ cat weight, over categories that have marks.
- **OE layout** (`viewReportOE.php`, Overall Expectations) has **no real sample yet**. The parser for it is a best-effort guess from secondary sources.
- **Levels:** no real sample yet. The parser accepts `Level 4-`-style marks wherever a percent can appear.

### 2.4 Network

- TA resets TLS connections from cloud or data-centre IPs, and the open-source clients warn users to turn off VPNs.
- ⇒ Client-side only.
- ⇒ CI uses fixtures only.
- ⇒ The app shows a "Can't reach TeachAssist, VPN?" hint.

---

## 3. Architecture

```
lib/
  ta/                      # pure Dart, no Flutter imports, unit-tested against fixtures
    models.dart            # Course, CourseReport, Assessment, CategoryMark, …
    parsers.dart           # login/home/report page parsers
    grade_math.dart        # averages, course mark, levels ⇄ percent
    ta_client.dart         # HTTP (package:http), manual redirects, cookie store
    session.dart           # login, expiry detection, single-flight re-login
  data/
    credential_store.dart  # flutter_secure_storage (Android Keystore)
    snapshot_store.dart    # last good data + mark history (JSON file)
    grades_repository.dart # fetch → parse → diff → cache
    demo_data.dart         # offline demo account
  app/                     # theme, router, providers
  features/                # login, courses, course_detail, settings
  background/              # WorkManager task + notifications
```

- **Packages:** `http`, `html`, `flutter_secure_storage`, `flutter_riverpod`, `path_provider`, `workmanager`, `flutter_local_notifications`, `fl_chart`.
- **Fonts:** bundled, so there are no runtime downloads.
- **No code generation**, to keep the build simple.

### Re-login rules

- Any response that is the login page is treated as an expired session. With stored credentials, the app logs in again **once** and retries.
- Concurrent requests share the same in-flight re-login.
- `Invalid Login` → **stop**, clear the stored password and ask the user to sign in. There is never a retry loop.
- Network timeout of 20 s per request. On failure, show cached data with a "last updated" badge.

---

## 4. Milestones

| # | Milestone | Status |
|---|---|---|
| M0 | Scaffold, lints, CI (analyze, test, build APK) | done; CI to be confirmed on first run |
| M1 | TA layer + fixtures + tests | done |
| M2 | Login, secure storage, course list, silent re-login, cache | done; needs testing on a real device against live TA |
| M3 | Course detail: categories, weights, assessments, feedback, levels toggle | done; same caveat |
| M4 | Background refresh (2 h) + "new mark" notifications | done; same caveat |
| M5 | Release signing (stable key in GitHub secrets), GitHub Release with APK | wired up; the user needs to add the secrets |
| M6 | What-if calculator, trends, widget | later |

---

## 5. Still unknown

These need samples from the user.

- An **OE report** page (`viewReportOE.php`), if any course uses it.
- A course where the teacher shows **levels**.
- A report row **with feedback text**, and a **No Mark** (`#999999`) cell.
- What **FINAL MARK** looks like on the home page.
- Exactly when TA ends sessions: 24 h after login, or midnight. The re-login logic handles either.
