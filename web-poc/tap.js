/*
 * Teach Assist Plus, web preview (proof of concept).
 *
 * Runs inside TeachAssist's own page (loaded by a bookmarklet or a
 * userscript), so it can read the course list and reports the same way the
 * site does: no server, nothing sent anywhere. It shows the course list with
 * each mark calculated from the report, the same way the Android app does.
 *
 * Deliberately small: no history, goals, notifications or AI.
 */
(() => {
  'use strict';
  const ID = 'tap-web-preview';
  const old = document.getElementById(ID);
  if (old) { old.remove(); return; } // running it again closes it

  const C = {
    coral: '#F0663A', paper: '#FFFAF6', card: '#FFFFFF', ink: '#2A2230', charcoal: '#3A2F3D',
    muted: '#A0979C', soft: '#FCE3D4', track: '#F1E6DF', gold: '#E9B425',
  };

  // ---------------------------------------------------------------- parsing

  const clean = (s) => (s || '').replace(/\s+/g, ' ').trim();
  const parse = (html) => new DOMParser().parseFromString(html, 'text/html');
  // Same-origin path for a TeachAssist link (works on the real site and on a
  // local copy for testing).
  const local = (href) => { const u = new URL(href, location.href); return u.pathname + u.search; };

  async function get(path) {
    const res = await fetch(path, { credentials: 'include' });
    if (!res.ok) throw new Error(`${path}: ${res.status}`);
    return res.text();
  }

  function parseHome(doc) {
    let table = doc.querySelector('table[width="85%"]');
    if (!table) {
      table = [...doc.querySelectorAll('table')].find((t) =>
        [...t.querySelectorAll('th')].some((th) => clean(th.textContent) === 'Course Name'));
    }
    if (!table) return null;
    const courses = [];
    for (const row of table.querySelectorAll('tr')) {
      const cells = [...row.children].filter((e) => e.tagName === 'TD');
      if (cells.length < 3) continue;
      const first = clean(cells[0].innerText || cells[0].textContent).split('\n')[0];
      const text = clean(cells[0].textContent);
      const m = text.match(/^([A-Z0-9-]+)\s*:\s*(.*?)(?:\s*Block:.*)?$/i);
      const code = m ? m[1] : first;
      const name = m ? clean(m[2]) : '';
      if (!name || /^(lunch|spare)/i.test(name) || /^(LUNCH|SHAL|SPARE)/i.test(code)) continue;
      const dates = cells[1].textContent.match(/\d{4}-\d{2}-\d{2}/g) || [];
      const link = [...cells[2].querySelectorAll('a')].find((a) => (a.getAttribute('href') || '').includes('viewReport'));
      const linkText = link ? clean(link.textContent) : '';
      const taMark = linkText.match(/(-?\d+(?:\.\d+)?)\s*%/);
      const mid = clean(cells[2].textContent).match(/MIDTERM MARK:\s*(\d+(?:\.\d+)?)/i);
      courses.push({
        code, name,
        start: dates[0], end: dates[1],
        report: link ? local(link.getAttribute('href')) : null,
        taText: linkText.replace(/current mark\s*=\s*/i, ''),
        taMark: taMark ? parseFloat(taMark[1]) : null,
        midterm: mid ? parseFloat(mid[1]) : null,
      });
    }
    return courses;
  }

  function parseReport(doc) {
    // Category keys and weights, in column order, from the rose chart URL.
    const rose = [...doc.querySelectorAll('img')].map((i) => i.getAttribute('src') || '').find((s) => s.includes('rose'));
    const q = new URLSearchParams(rose ? rose.slice(rose.indexOf('?') + 1).replace(/&amp;/g, '&') : '');
    const keys = q.getAll('category[]');
    const weights = q.getAll('weight[]').map(parseFloat);
    // Category names from the assessment table's header row.
    const header = [...doc.querySelectorAll('tr')].find((r) => [...r.querySelectorAll('th')].some((th) => clean(th.textContent) === 'Assignment'));
    const names = header ? [...header.querySelectorAll('td')].map((td) => clean(td.textContent)) : [];
    const cats = keys.map((k, i) => ({ key: k, name: names[i] || k, weight: weights[i] || 0, got: 0, of: 0 }));
    if (!cats.length) return null;

    for (const nameCell of doc.querySelectorAll('td[rowspan="2"]')) {
      let cell = nameCell.nextElementSibling;
      for (let i = 0; cell && i < cats.length; i++, cell = cell.nextElementSibling) {
        const t = clean(cell.textContent);
        const color = (cell.getAttribute('bgcolor') || '').replace('#', '').toLowerCase();
        if (color === 'ffaaaa' || color === '999999') continue; // not marked / no mark
        const s = t.match(/^([\d.]+)\s*\/\s*([\d.]+)/);
        const w = t.match(/weight\s*=\s*([\d.]+)/i);
        if (!s || !w) continue;
        const score = parseFloat(s[1]); const outOf = parseFloat(s[2]); const weight = parseFloat(w[1]);
        if (!(outOf > 0) || !(weight > 0)) continue;
        cats[i].got += (score / outOf) * weight;
        cats[i].of += weight;
      }
    }
    let total = 0; let used = 0;
    for (const c of cats) {
      c.avg = c.of > 0 ? (c.got / c.of) * 100 : null;
      if (c.avg != null && c.weight > 0) { total += c.avg * c.weight; used += c.weight; }
    }
    return { cats, mark: used > 0 ? total / used : null };
  }

  // ---------------------------------------------------------------- UI

  const el = (tag, style, text) => {
    const e = document.createElement(tag);
    if (style) e.setAttribute('style', style);
    if (text != null) e.textContent = text;
    return e;
  };
  const pct = (v) => (v == null ? '—' : `${v.toFixed(1)}%`);

  const font = document.createElement('link');
  font.rel = 'stylesheet';
  font.href = 'https://fonts.googleapis.com/css2?family=Montserrat:wght@400;500;600;700;800&display=swap';
  document.head.appendChild(font);

  const root = el('div', `position:fixed;inset:0;z-index:2147483647;overflow:auto;background:${C.paper};color:${C.ink};
    font-family:Montserrat,system-ui,sans-serif;-webkit-font-smoothing:antialiased;`);
  root.id = ID;
  const wrap = el('div', 'max-width:560px;margin:0 auto;padding:20px 16px 48px;box-sizing:border-box;');
  root.appendChild(wrap);

  const top = el('div', 'display:flex;align-items:center;justify-content:space-between;gap:12px;');
  const title = el('div');
  title.appendChild(el('div', 'font-size:26px;font-weight:800;letter-spacing:-0.4px;', 'Your marks'));
  title.appendChild(el('div', `font-size:13px;color:${C.muted};margin-top:2px;`, 'Teach Assist Plus · web preview'));
  const close = el('button', `border:0;background:${C.card};width:44px;height:44px;border-radius:14px;font-size:22px;
    color:${C.ink};box-shadow:0 8px 20px rgba(58,47,61,.08);cursor:pointer;`, '×');
  close.setAttribute('aria-label', 'Back to TeachAssist');
  close.onclick = () => root.remove();
  top.append(title, close);
  wrap.appendChild(top);

  const status = el('div', `margin:28px 0;color:${C.muted};font-size:14px;`, 'Reading your marks from TeachAssist…');
  wrap.appendChild(status);
  document.body.appendChild(root);

  function averageCard(avg, count) {
    const card = el('div', `background:${C.charcoal};color:#fff;border-radius:24px;padding:20px 22px;margin:18px 0 22px;
      position:relative;overflow:hidden;`);
    card.appendChild(el('div', 'font-size:13px;opacity:.8;', 'Average this semester'));
    card.appendChild(el('div', 'font-size:40px;font-weight:800;letter-spacing:-1px;margin-top:4px;', pct(avg)));
    card.appendChild(el('div', 'font-size:12px;opacity:.7;margin-top:2px;', `across ${count} course${count === 1 ? '' : 's'} with marks`));
    card.appendChild(el('div', `position:absolute;right:-30px;bottom:-40px;width:120px;height:120px;border-radius:50%;background:${C.coral};`));
    return card;
  }

  function courseCard(c) {
    const mark = c.calc ?? c.taMark;
    const card = el('div', `background:${C.card};border-radius:22px;padding:16px 18px;margin-bottom:12px;
      box-shadow:0 10px 24px rgba(58,47,61,.07);cursor:${c.cats ? 'pointer' : 'default'};`);
    const row = el('div', 'display:flex;align-items:center;gap:12px;');
    const left = el('div', 'flex:1;min-width:0;');
    left.appendChild(el('div', 'font-weight:700;font-size:16px;', c.name));
    left.appendChild(el('div', `font-size:12.5px;color:${C.muted};margin-top:3px;`,
      [c.code, c.midterm != null ? `Midterm ${c.midterm}%` : null].filter(Boolean).join(' · ')));
    const pill = el('div', `font-weight:800;font-size:15px;padding:8px 12px;border-radius:12px;white-space:nowrap;
      background:${mark == null ? C.track : C.soft};color:${mark == null ? C.muted : C.coral};`,
      mark == null ? (c.report ? '…' : 'Hidden') : pct(mark));
    row.append(left, pill);
    card.appendChild(row);
    if (c.calc != null && c.taMark != null && Math.abs(c.calc - c.taMark) >= 0.05) {
      card.appendChild(el('div', `font-size:11.5px;color:${C.muted};margin-top:8px;`, `TeachAssist shows ${c.taText}`));
    }
    if (c.cats) {
      const details = el('div', 'display:none;margin-top:14px;');
      for (const k of c.cats) {
        if (!(k.weight > 0)) continue;
        const line = el('div', 'margin-bottom:10px;');
        const head = el('div', 'display:flex;justify-content:space-between;font-size:12.5px;');
        head.append(el('span', '', `${k.name} · ${Math.round(k.weight * 100)}%`), el('span', 'font-weight:700;', pct(k.avg)));
        const bar = el('div', `height:8px;border-radius:5px;background:${C.track};margin-top:5px;overflow:hidden;`);
        bar.appendChild(el('div', `height:100%;width:${Math.max(0, Math.min(100, k.avg ?? 0))}%;background:${C.coral};border-radius:5px;`));
        line.append(head, bar);
        details.appendChild(line);
      }
      card.appendChild(details);
      card.onclick = () => { details.style.display = details.style.display === 'none' ? 'block' : 'none'; };
    }
    return card;
  }

  // ---------------------------------------------------------------- run

  (async () => {
    try {
      const onList = location.pathname.includes('listReports');
      const homeDoc = onList ? document : parse(await get('/live/students/listReports.php'));
      const courses = parseHome(homeDoc);
      if (!courses) {
        status.textContent = 'Couldn’t find your courses. Log in to TeachAssist first, then run this again.';
        return;
      }
      const today = new Date().toISOString().slice(0, 10);
      const current = courses.filter((c) => (!c.start || c.start <= today) && (!c.end || c.end >= today));
      const shown = current.length ? current : courses;
      // One at a time, to be gentle with TeachAssist.
      for (const c of shown) {
        if (!c.report) continue;
        try {
          const r = parseReport(parse(await get(c.report)));
          if (r) { c.calc = r.mark; c.cats = r.cats; }
        } catch (e) { /* keep TeachAssist's number */ }
      }
      status.remove();
      const marks = shown.map((c) => c.calc ?? c.taMark).filter((m) => m != null);
      const avg = marks.length ? marks.reduce((a, b) => a + b, 0) / marks.length : null;
      wrap.appendChild(averageCard(avg, marks.length));
      wrap.appendChild(el('div', 'font-weight:700;font-size:17px;margin:0 4px 12px;', 'This semester'));
      for (const c of shown) wrap.appendChild(courseCard(c));
      wrap.appendChild(el('div', `text-align:center;font-size:12px;color:${C.muted};margin-top:18px;line-height:1.5;`,
        'Marks are read from this TeachAssist page and calculated on your phone. Nothing is sent anywhere. ' +
        'Tap a course for its categories; tap × to go back to TeachAssist.'));
    } catch (e) {
      status.textContent = `Something went wrong: ${e.message}`;
    }
  })();
})();
