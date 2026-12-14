# Web preview (proof of concept)

A small experiment: can Teach Assist Plus work on an iPhone without a server?

Browsers won't let another website read TeachAssist, but code running **inside** TeachAssist's own page can. `tap.js` is loaded into `ta.yrdsb.ca` (by a bookmarklet or a userscript), reads the course list and reports the same way the site does, and shows them in the app's style, with each mark calculated from the report like the Android app. Nothing is sent anywhere.

It's deliberately small: course list, precise marks, semester average and category breakdowns. No history, goals, notifications or AI. The Android app doesn't use any of this.

`tap.js` is served straight from this repo by jsDelivr, so a push to `dev` updates it (jsDelivr may cache a branch for a while).

## Try it

Log in at ta.yrdsb.ca first, then use either option. Running it again (or tapping ×) closes it.

**Bookmarklet.** Make a bookmark whose address is:

```
javascript:(()=>{const s=document.createElement('script');s.src='https://cdn.jsdelivr.net/gh/ThatCanadiankid/TeachAssistPlus@dev/web-poc/tap.js?'+Date.now();document.head.appendChild(s);})();void 0
```

- iPhone (Safari): bookmark any page, then edit it: name it "TA Plus" and paste the line above as its address. On TeachAssist, open Bookmarks and tap it.
- Android: Samsung Internet runs it from the bookmarks list. In Chrome, type `javascript:` in the address bar yourself and paste the rest (Chrome strips it when pasted).

**Userscript (opens by itself).** Install a userscript manager (Userscripts for Safari on iPhone, Violentmonkey in Firefox on Android, Tampermonkey on a computer), create a new script and paste `tap.user.js`.
