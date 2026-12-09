<p align="center">
  <img src="docs/logo.png" width="112" alt="Teach Assist Plus logo">
</p>

<h1 align="center">Teach Assist Plus</h1>

An unofficial Android app that shows your **YRDSB TeachAssist** marks in a clean, modern UI.

<p>
  <img src="docs/screenshots/home.png" width="200" alt="Course list">
  <img src="docs/screenshots/course.png" width="200" alt="Course detail">
  <img src="docs/screenshots/calculator.png" width="200" alt="Final mark calculator">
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
- **New-mark notifications.** It checks your course list every 30 minutes from 7 AM to 11 PM, only with "Remember me" on.
- **Works offline.** Your last marks are cached on the phone.
- **Goals.** Set a target average (the ring around your average fills toward it and turns gold when reached) and goals for single courses.
- **Mark history.** Tap your average or a course's chart button to see how your marks have moved, over time or assessment by assessment.
- **Final mark calculator.** Pick a goal and see what you need on the final, with an adjustable estimate for participation where a course grades it.
- **AI assistant (optional).** Ask about your marks in plain words ("how much could my next test raise my math mark?"). It looks up your courses and works out what-ifs and final-exam targets from your real marks, asks when it can't know something (like a teacher's uneven test weights), and remembers what you tell it. Runs free on your phone (Android 11+, 64-bit; a one-time 345 MB or 2.6 GB download) or with your own API key.
- **One-tap updates.** When a new version is released, the app downloads and installs it for you, then shows a short "What's new".
- **Light and dark themes**, plus a **demo mode** with made-up data.

## Privacy

- There is **no server**. Your login and marks only go between your phone and `ta.yrdsb.ca`.
- The app also asks GitHub's public API whether a newer release exists. Nothing about you is sent.
- If you choose "Remember me", your password is stored **encrypted with a key in the Android Keystore**. Otherwise only your student number is kept, to prefill the login form.
- **No analytics, no tracking, no ads.** Android backups are turned off, so nothing is copied off the device.
- **The AI assistant is off unless you turn it on.** The on-device model is downloaded once from Hugging Face, and after that nothing you ask leaves the phone. If you use your own API key instead, your questions and the marks needed to answer them go to the AI company you picked, under your account with them. The key is stored encrypted like your password.
- **Sign out** wipes your password, session and cached marks, plus the AI key and what the assistant remembers.

## Install

Download `teach-assist-plus.apk` from the latest **Release**. Open it on your phone and allow "install unknown apps" when asked. After that, the app tells you when an update is out.

> TeachAssist blocks many VPN and cloud IP addresses. If the app can't connect, turn off your VPN.

## Licence

MIT. See [LICENSE](LICENSE). Building the app or contributing? See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md). The bundled Montserrat font is under the SIL Open Font License (`assets/fonts/OFL.txt`).
