// ==UserScript==
// @name         Teach Assist Plus (web preview)
// @namespace    https://github.com/ThatCanadiankid/TeachAssistPlus
// @version      0.1
// @description  Shows your TeachAssist marks in the Teach Assist Plus style, right on TeachAssist. Nothing is sent anywhere.
// @match        https://ta.yrdsb.ca/live/students/listReports.php*
// @grant        none
// ==/UserScript==
(() => {
  const s = document.createElement('script');
  s.src = 'https://cdn.jsdelivr.net/gh/ThatCanadiankid/TeachAssistPlus@dev/web-poc/tap.js';
  document.head.appendChild(s);
})();
