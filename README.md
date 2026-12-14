<p align="center">
  <img src="docs/logo.png" width="112" alt="Teach Assist Plus logo">
</p>

<h1 align="center">Teach Assist Plus</h1>

<p align="center">
  An unofficial Android app for <b>YRDSB TeachAssist</b>: your marks in a clean, modern app, with goals,
  mark history, a final-exam calculator and an optional AI assistant.
</p>

<p align="center">
  <img src="docs/screenshots/home.png" width="240" alt="Course list with the average and its goal ring">
  <img src="docs/screenshots/course.png" width="240" alt="Course detail with a course goal">
  <img src="docs/screenshots/assistant.png" width="240" alt="AI assistant answering a what-if question">
</p>
<p align="center">
  <img src="docs/screenshots/history.png" width="240" alt="Average history chart">
  <img src="docs/screenshots/calculator.png" width="240" alt="Final mark calculator">
  <img src="docs/screenshots/home_dark.png" width="240" alt="Dark mode">
</p>

> **Not affiliated with YRDSB or the TeachAssist Foundation.** Use of TeachAssist is subject to the Board's Appropriate Use of Technology policy.

## Features

### Your marks

- **Course list** with current, midterm and final marks, plus your semester average.
- **Course detail:** the category breakdown (K/T/C/A/…, including custom categories) with TeachAssist's weights, and every assessment with its marks, weights and teacher feedback.
- **Levels or percentages.** If a teacher reports a course in levels, you see levels, with a toggle to see percentages.
- **Works offline.** Your last marks are saved on the phone.

### Keeping track

- **Goals.** Set a target average: the ring around your average fills toward it and turns gold when you reach it. Courses can have their own goals too.
- **Mark history.** Tap your average, or the chart button on a course, to see how your marks have moved, over time or assessment by assessment.
- **New-mark notifications.** The app checks your course list every 30 minutes from 7 AM to 11 PM and tells you when a mark changes.
- **Stays logged in.** With "Remember me" on, the app logs back in by itself when TeachAssist signs you out (about once a day).

### Planning ahead

- **Final mark calculator.** Pick the mark you want to finish with and see what you need on the final, with an adjustable estimate for participation where a course grades it.
- **AI assistant (optional).** Ask about your marks in plain words. [More below.](#ai-assistant)

### The app

- **One-tap updates.** When a new version is out, the app downloads and installs it for you, then shows a short "What's new".
- **Guided setup** for login, theme, notifications, goals and the assistant.
- **Light and dark themes**, plus a **demo mode** with made-up marks.

## AI assistant

Ask things like:

> *"How much could my next math test pull up my grade?"*
> *"What do I need on the English exam to keep an 85?"*
> *"Which course is pulling my average down?"*

- **The numbers come from your real marks.** The app does the math (what-ifs, final-exam targets, your average) and the AI explains the results, so it isn't guessing at arithmetic.
- **It's honest when it can't know.** If a teacher weighs tests unevenly, or there's no past test to compare with, it asks you how much the next one is worth. If you don't know, it gives a range and says the answer isn't certain.
- **It explains TeachAssist's weights.** A test "weighted 50" isn't 50% of your mark; weights only count against other work in the same category. Ask, and it works out how much each test or quiz really counts.
- **It remembers what you tell it**, like "my chem tests are usually worth 25%" or "keep answers short". You can see and delete these notes, and it never stores your marks; it reads them fresh each time.
- **It only reads what the app already has.** The assistant never connects to TeachAssist itself.

There are three ways to run it. Setup walks you through the choice, checks your phone first, and shows the download size before anything downloads.

| | On-device AI | Basic mode | Your own API key |
| --- | --- | --- | --- |
| **What it does** | Answers any question about your marks | No AI: the app answers what-ifs, finals, goals and weights itself, and lists what it can do otherwise | Answers any question about your marks |
| **Cost** | Free | Free | Paid per use to the AI company (some have free tiers) |
| **Privacy** | Nothing you ask leaves the phone | Nothing you ask leaves the phone | Your questions, and the marks needed to answer them, go to the company you pick |
| **Works offline** | Yes | Yes | No |
| **What you need** | Android 11+, a 64-bit phone, about 6–8 GB of RAM, and a one-time 2.6 GB download (Gemma 4 E2B) | Nothing | A key from Anthropic (Claude), OpenRouter, Google Gemini, Groq, OpenAI, or any OpenAI-compatible service |

**Think longer** (on by default, in Settings → AI assistant) lets the AI reason before it answers: more careful, but slower, especially on a phone.

Turning it off is one tap in **Settings → AI assistant**, either keeping the download or key for later, or deleting everything.

## Privacy

- There is **no Teach Assist Plus server**. Your login and marks only go between your phone and `ta.yrdsb.ca`.
- The app asks GitHub's public API whether a newer release exists. Nothing about you is sent.
- If you choose "Remember me", your password is stored **encrypted with a key in the Android Keystore**. Otherwise only your student number is kept, to prefill the login form.
- **No analytics, no tracking, no ads.** Android backups are turned off, so nothing is copied off the device.
- **The AI assistant is off unless you turn it on.** The on-device model is downloaded once from Hugging Face; after that, nothing you ask leaves the phone. If you use your own API key instead, your questions and the marks needed to answer them go to the AI company you picked, under your account with them. The key is stored encrypted, like your password.
- **Sign out** wipes your password, session and saved marks, plus the AI key and what the assistant remembers.

## Install

Download `teach-assist-plus.apk` from the latest [**Release**](https://github.com/ThatCanadiankid/TeachAssistPlus/releases/latest). Open it on your phone and allow "install unknown apps" when asked. After that, the app tells you when an update is out.

- Needs **Android 7.0 or newer**. The on-device AI needs Android 11 or newer (see [above](#ai-assistant)).
- TeachAssist blocks many VPN and cloud IP addresses. If the app can't connect, turn off your VPN.

## Licence

MIT. See [LICENSE](LICENSE). Building the app or contributing? See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

The bundled Montserrat font is under the SIL Open Font License (`assets/fonts/OFL.txt`). The optional on-device AI model (Gemma 4 E2B) is not part of this repository; it is downloaded from Hugging Face under the Apache 2.0 licence.
