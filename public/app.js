// Erinna Web-App: Kalender (Tag, Woche, Monat, Liste), Heute-Spalte, Quellen, Ziele.
const $ = (s, r = document) => r.querySelector(s);
const $$ = (s, r = document) => [...r.querySelectorAll(s)];
const api = async (url, opts = {}) => {
  const r = await fetch(url, { headers: { "content-type": "application/json" }, ...opts, body: opts.body ? JSON.stringify(opts.body) : undefined });
  const data = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(data.error || r.statusText);
  return data;
};
const store = {
  get: (k) => { try { return localStorage.getItem("erinna." + k); } catch { return null; } },
  set: (k, v) => { try { localStorage.setItem("erinna." + k, v); } catch {} },
};
const esc = (s = "") => String(s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

// ---------------------------------------------------------------- Metadaten
const CAT = {
  termin: { e: "📅", label: "Termin" }, gesundheit: { e: "🩺", label: "Gesundheit" }, uni: { e: "🎓", label: "Uni" },
  reise: { e: "✈️", label: "Reise" }, geburtstag: { e: "🎂", label: "Geburtstag" }, paket: { e: "📦", label: "Paket" },
  zahlung: { e: "💶", label: "Zahlung" }, frist: { e: "⏰", label: "Frist" }, vertrag: { e: "📄", label: "Vertrag" },
  ziel: { e: "🎯", label: "Ziel" }, aufgabe: { e: "✅", label: "Aufgabe" },
};
const catOf = (i) => CAT[i.category] ? i.category : i.type === "goal" ? "ziel" : i.type === "event" ? "termin" : "aufgabe";
const catStyle = (i) => `--c: var(--c-${catOf(i)}); --cbg: var(--c-${catOf(i)}-bg);`;
const SRC = {
  WhatsApp: ["--s-whatsapp", "W"], Telegram: ["--s-telegram", "T"], SMS: ["--s-sms", "S"], Signal: ["--s-sms", "S"], Instagram: ["--s-photo", "I"],
  "E-Mail": ["--s-mail", "@"], Kalender: ["--s-cal", "K"], Kontakte: ["--s-contacts", "♥"], Notizen: ["--s-notes", "N"],
  Foto: ["--s-photo", "◉"], PDF: ["--s-pdf", "P"], Sprache: ["--s-voice", "🎙"], Geteilt: ["--s-sms", "↗"], manuell: ["--s-sms", "+"],
};
const srcColor = (s) => `var(${(SRC[s] || SRC.manuell)[0]})`;
const srcDot = (s, extra = "") => `<span class="srcdot" style="--sc:${srcColor(s)}"><i></i>${esc(s)}${extra}</span>`;

// ---------------------------------------------------------------- Datum
const DOW = ["So", "Mo", "Di", "Mi", "Do", "Fr", "Sa"];
const DOW_LONG = ["Sonntag", "Montag", "Dienstag", "Mittwoch", "Donnerstag", "Freitag", "Samstag"];
const MON = ["Januar", "Februar", "März", "April", "Mai", "Juni", "Juli", "August", "September", "Oktober", "November", "Dezember"];
const pad = (n) => String(n).padStart(2, "0");
const iso = (d) => `${d.getFullYear()}-${pad(d.getMonth() + 1)}-${pad(d.getDate())}`;
const parse = (s) => { const [y, m, d] = s.split("-").map(Number); return new Date(y, m - 1, d); };
const add = (s, n) => { const d = parse(s); d.setDate(d.getDate() + n); return iso(d); };
const addMonths = (s, n) => { const d = parse(s); d.setDate(1); d.setMonth(d.getMonth() + n); return iso(d); };
const todayIso = () => iso(new Date());
const diff = (a, b) => Math.round((parse(b) - parse(a)) / 86400000);
const monday = (s) => { const d = parse(s); return add(s, -((d.getDay() + 6) % 7)); };
const fmtShort = (s) => { const d = parse(s); return `${DOW[d.getDay()]}, ${d.getDate()}. ${MON[d.getMonth()].slice(0, 3)}${d.getMonth() === 4 ? "" : "."}`.replace("Mai.", "Mai"); };
const toMin = (t) => { const [h, m] = t.split(":").map(Number); return h * 60 + m; };
function relDay(s) {
  const n = diff(todayIso(), s);
  return n === 0 ? "heute" : n === 1 ? "morgen" : n === 2 ? "übermorgen" : n === -1 ? "gestern" : n > 0 && n < 7 ? `in ${n} Tagen` : fmtShort(s);
}

// ---------------------------------------------------------------- Zustand
const mq = matchMedia("(max-width: 1180px)");
const small = matchMedia("(max-width: 640px)");
const state = {
  items: [], messages: [], digest: null, status: null,
  view: store.get("view") || (mq.matches ? "list" : "week"),
  cursor: todayIso(),
  mini: todayIso().slice(0, 8) + "01",
};

/** Alle Vorkommen eines Eintrags im Zeitraum (wiederkehrende Termine werden aufgefächert). */
function occurrences(item, from, to) {
  if (!item.date || item.status === "dismissed") return [];
  const out = [];
  const rec = item.recurrence || "none";
  if (rec === "none") return item.date >= from && item.date <= to ? [item.date] : [];
  if (rec === "weekly") {
    let d = item.date;
    while (d > from) d = add(d, -7);
    for (; d <= to; d = add(d, 7)) if (d >= from) out.push(d);
  } else if (rec === "monthly" || rec === "yearly") {
    const step = rec === "monthly" ? 1 : 12;
    const [, , day] = item.date.split("-");
    let d = item.date;
    for (let i = 0; i < 40 && d > from; i++) d = addMonths(d, -step).slice(0, 8) + day;
    for (let i = 0; i < 40 && d <= to; i++) { if (d >= from) out.push(d); d = addMonths(d, step).slice(0, 8) + day; }
  }
  return out;
}
function itemsInRange(from, to, { daily = true } = {}) {
  const res = [];
  for (const it of state.items) for (const d of occurrences(it, from, to)) res.push({ it, d });
  // Überfällige offene Aufgaben erscheinen heute
  const t = todayIso();
  if (t >= from && t <= to) for (const it of state.items) {
    if (it.type === "task" && it.status === "open" && it.date && it.date < t) res.push({ it, d: t, overdue: true });
    // Aufgaben ohne Datum: Erinna erinnert jeden Tag, also stehen sie heute im Kalender
    if (daily && it.type === "task" && it.status === "open" && !it.date) res.push({ it, d: t, daily: true });
  }
  return res;
}
const byDay = (list) => list.reduce((m, x) => ((m[x.d] ||= []).push(x), m), {});
const sortDay = (a, b) => (a.it.time ? 1 : 0) - (b.it.time ? 1 : 0) || (a.it.time || "").localeCompare(b.it.time || "") || a.it.title.localeCompare(b.it.title);

// ---------------------------------------------------------------- Render: Toolbar
function rangeOf() {
  const v = state.view, c = state.cursor;
  if (v === "day") return [c, c];
  if (v === "week") { const days = small.matches ? 3 : 7; const s = small.matches ? c : monday(c); return [s, add(s, days - 1)]; }
  if (v === "month") { const first = c.slice(0, 8) + "01"; const s = monday(first); return [s, add(s, 41)]; }
  return [c, add(c, 45)];
}
function renderToolbar() {
  const [s, e] = rangeOf();
  const c = parse(state.cursor);
  let title;
  if (state.view === "day") title = `${DOW_LONG[c.getDay()]}, ${c.getDate()}. ${MON[c.getMonth()]}`;
  else if (state.view === "month") title = `${MON[c.getMonth()]} <span>${c.getFullYear()}</span>`;
  else if (state.view === "list") title = state.cursor === todayIso() ? "Demnächst" : `Ab ${fmtShort(state.cursor)}`;
  else {
    const a = parse(s), b = parse(e);
    title = a.getMonth() === b.getMonth() ? `${MON[a.getMonth()]} <span>${a.getFullYear()}</span>` : `${MON[a.getMonth()].slice(0, 3)} – ${MON[b.getMonth()].slice(0, 3)} <span>${b.getFullYear()}</span>`;
  }
  $("#rangeTitle").innerHTML = title;
  $$("#viewSwitch button").forEach((b) => b.setAttribute("aria-selected", String(b.dataset.view === state.view)));
  $("#engine").textContent = state.status?.extractor || "";
}

// ---------------------------------------------------------------- Render: Woche / Tag
function renderWeek() {
  const [s, e] = rangeOf();
  const days = diff(s, e) + 1;
  const list = itemsInRange(s, e);
  const map = byDay(list);
  const timed = list.filter((x) => x.it.time && !x.overdue);
  const earliest = Math.min(7, ...timed.map((x) => Math.floor(toMin(x.it.time) / 60)));
  const startH = Math.max(0, earliest), endH = 24;
  const H = parseFloat(getComputedStyle(document.documentElement).getPropertyValue("--hour")) || 52;
  const t = todayIso();
  const dates = Array.from({ length: days }, (_, i) => add(s, i));

  let html = `<div class="wk" style="--days:${days}">`;
  // Kopfzeile
  html += `<div class="wk-head" style="grid-column:1/-1;display:grid;grid-template-columns:inherit"><div></div>` +
    dates.map((d) => { const dt = parse(d); return `<div class="cell ${d === t ? "today" : ""}" data-goto="${d}"><div class="dow">${DOW[dt.getDay()]}</div><div class="num">${dt.getDate()}</div></div>`; }).join("") + `</div>`;
  // Ganztägig
  html += `<div class="wk-allday" style="grid-column:1/-1;display:grid;grid-template-columns:inherit"><div class="lbl">ganzt.</div>` +
    dates.map((d) => `<div class="cell">${(map[d] || []).filter((x) => !x.it.time || x.overdue).sort(sortDay).map(chip).join("")}</div>`).join("") + `</div>`;
  // Stunden
  html += `<div style="grid-column:1;">` + Array.from({ length: endH - startH }, (_, i) => `<div class="hour-lbl">${i === 0 ? "" : pad(startH + i) + ":00"}</div>`).join("") + `</div>`;
  for (const d of dates) {
    const dt = parse(d);
    const evs = (map[d] || []).filter((x) => x.it.time && !x.overdue).map((x) => {
      const st = toMin(x.it.time);
      let en = x.it.endTime ? toMin(x.it.endTime) : st + 60;
      if (en <= st) en = st + 60;
      return { ...x, st, en };
    }).sort((a, b) => a.st - b.st || b.en - a.en);
    // Überschneidungen nebeneinander legen
    const lanes = [];
    for (const ev of evs) {
      let lane = lanes.findIndex((end) => end <= ev.st);
      if (lane === -1) { lane = lanes.length; lanes.push(0); }
      lanes[lane] = ev.en; ev.lane = lane;
    }
    for (const ev of evs) ev.lanes = Math.max(1, ...evs.filter((o) => o.st < ev.en && o.en > ev.st).map((o) => o.lane + 1));
    const isWeekend = dt.getDay() === 0 || dt.getDay() === 6;
    html += `<div class="col ${d === t ? "today" : ""} ${isWeekend ? "weekend" : ""}" style="height:${(endH - startH) * H}px">`;
    if (d === t) {
      const now = new Date(); const m = now.getHours() * 60 + now.getMinutes();
      if (m >= startH * 60) html += `<div class="now" style="top:${((m - startH * 60) / 60) * H}px"></div>`;
    }
    for (const ev of evs) {
      const top = ((ev.st - startH * 60) / 60) * H;
      const height = Math.max(26, ((ev.en - ev.st) / 60) * H - 2);
      const w = 100 / ev.lanes;
      html += `<div class="ev ${ev.it.status === "done" ? "done" : ""}" data-id="${ev.it.id}" style="${catStyle(ev.it)}top:${top}px;height:${height}px;left:calc(${ev.lane * w}% + 3px);right:auto;width:calc(${w}% - 6px)">
        <span class="t">${ev.it.time}${ev.it.endTime ? "–" + ev.it.endTime : ""}</span>
        <b>${CAT[catOf(ev.it)].e} ${esc(ev.it.title)}</b>
        ${height > 52 ? `<span class="src">${srcDot(ev.it.source)}</span>` : ""}
      </div>`;
    }
    html += `</div>`;
  }
  html += `</div>`;
  $("#calendar").innerHTML = html;
  // Zum Vormittag bzw. zur aktuellen Uhrzeit scrollen
  if (!mq.matches) {
    const now = new Date().getHours();
    $("#calendar").scrollTop = Math.max(0, (Math.max(startH, Math.min(now - 2, 8)) - startH) * H);
  }
}
function chip(x) {
  const it = x.it;
  const pre = x.overdue ? "überfällig: " : x.daily ? "" : it.dateKind === "deadline" && it.type === "task" ? "bis: " : "";
  return `<div class="chip ${it.status === "done" ? "done" : ""} ${x.daily ? "daily" : ""}" data-id="${it.id}" style="${catStyle(it)}" title="${esc(it.title)}"><span class="e">${CAT[catOf(it)].e}</span><span class="x">${pre}${esc(it.title)}</span></div>`;
}

// ---------------------------------------------------------------- Render: Monat
function renderMonth() {
  const [s] = rangeOf();
  const map = byDay(itemsInRange(s, add(s, 41), { daily: false }));
  const m = parse(state.cursor).getMonth();
  const t = todayIso();
  let html = `<div class="mo">` + ["Mo", "Di", "Mi", "Do", "Fr", "Sa", "So"].map((d) => `<div class="dow">${d}</div>`).join("");
  for (let i = 0; i < 42; i++) {
    const d = add(s, i), dt = parse(d);
    const list = (map[d] || []).sort(sortDay);
    const max = small.matches ? 2 : 3;
    html += `<div class="day ${dt.getMonth() !== m ? "other" : ""} ${d === t ? "today" : ""}" data-goto="${d}">
      <span class="n">${dt.getDate()}</span>
      ${list.slice(0, max).map(chip).join("")}
      ${list.length > max ? `<span class="more">+${list.length - max} mehr</span>` : ""}
    </div>`;
  }
  $("#calendar").innerHTML = html + `</div>`;
}

// ---------------------------------------------------------------- Render: Liste
function renderList() {
  const [s, e] = rangeOf();
  const map = byDay(itemsInRange(s, e));
  const t = todayIso();
  let html = `<div class="agenda">`;
  let shown = 0;
  for (let d = s; d <= e; d = add(d, 1)) {
    const list = (map[d] || []).sort(sortDay);
    if (!list.length && d !== s) continue;
    shown++;
    const dt = parse(d);
    html += `<div class="ag-day ${d === t ? "today" : ""}">
      <div class="ag-date"><div class="dow">${DOW[dt.getDay()]}</div><div class="num">${dt.getDate()}</div><div class="dow">${MON[dt.getMonth()].slice(0, 3)}</div></div>
      <div class="ag-items">${list.length ? list.map(agItem).join("") : `<div class="ag-empty">Nichts geplant.</div>`}</div>
    </div>`;
  }
  $("#calendar").innerHTML = html + (shown < 2 ? `<p class="ag-empty">In den nächsten Wochen steht sonst nichts an.</p>` : "") + `</div>`;
}
function agItem(x) {
  const it = x.it;
  const when = x.overdue ? "überfällig" : x.daily ? "heute erledigen" : it.time ? `${it.time}${it.endTime ? "–" + it.endTime : ""}` : it.dateKind === "deadline" && it.type === "task" ? "Frist" : "ganztags";
  return `<div class="ag-item ${it.status === "done" ? "done" : ""}" data-id="${it.id}" style="${catStyle(it)}">
    <span class="bar-c"></span>
    <div><b>${CAT[catOf(it)].e} ${esc(it.title)}</b><div class="meta">${srcDot(it.source, it.sender ? " · " + esc(it.sender) : "")}${it.mentions > 1 ? `<span>${it.mentions}× erwähnt</span>` : ""}</div></div>
    <span class="when">${when}</span>
  </div>`;
}

// ---------------------------------------------------------------- Render: Tagesleiste (Handy)
function renderDayStrip() {
  const s = add(monday(state.cursor), -7);
  const map = byDay(itemsInRange(s, add(s, 27)));
  const t = todayIso();
  $("#dayStrip").innerHTML = Array.from({ length: 28 }, (_, i) => {
    const d = add(s, i), dt = parse(d);
    const dots = [...new Set((map[d] || []).map((x) => catOf(x.it)))].slice(0, 3).map((c) => `<i style="--c:var(--c-${c})"></i>`).join("");
    return `<button data-goto="${d}" class="${d === state.cursor ? "sel" : ""} ${d === t ? "today" : ""}"><span class="dow">${DOW[dt.getDay()]}</span><span class="num">${dt.getDate()}</span><span class="dots">${dots}</span></button>`;
  }).join("");
  const sel = $("#dayStrip .sel");
  if (sel) sel.scrollIntoView({ inline: "center", block: "nearest" });
}

// ---------------------------------------------------------------- Render: Seitenleiste
function renderMini() {
  const first = state.mini;
  const s = monday(first);
  const m = parse(first).getMonth();
  const map = byDay(itemsInRange(s, add(s, 41)));
  const t = todayIso();
  $("#miniTitle").textContent = `${MON[m]} ${parse(first).getFullYear()}`;
  $("#miniGrid").innerHTML = ["M", "D", "M", "D", "F", "S", "S"].map((d) => `<span class="dow">${d}</span>`).join("") +
    Array.from({ length: 42 }, (_, i) => {
      const d = add(s, i), dt = parse(d);
      return `<button data-goto="${d}" class="${dt.getMonth() !== m ? "other" : ""} ${d === t ? "today" : ""} ${d === state.cursor && d !== t ? "sel" : ""} ${map[d] ? "has" : ""}">${dt.getDate()}</button>`;
    }).join("");
}
function renderSources() {
  $("#sources").innerHTML = (state.status?.sources || []).map((s) => {
    const [cv, letter] = SRC[s.id] || SRC.manuell;
    return `<li class="${s.on ? "" : "off"}" title="${esc(s.how)}"><span class="ico" style="background:var(${cv})">${letter}</span>
      <span><span class="name">${esc(s.label)}</span><span class="how">${esc(s.how)}</span></span>
      <span class="cnt">${s.count || ""}</span></li>`;
  }).join("");
}
function renderGoals() {
  const goals = state.items.filter((i) => i.type === "goal" && i.status === "open");
  $("#goals").innerHTML = goals.length ? goals.map((g) => {
    const left = g.date ? Math.max(0, diff(todayIso(), g.date)) : null;
    const total = g.date ? Math.max(1, diff(g.createdAt.slice(0, 10), g.date)) : 1;
    const passed = g.date ? Math.min(total, Math.max(0, diff(g.createdAt.slice(0, 10), todayIso()))) : 0;
    const months = left !== null ? Math.max(1, Math.ceil(left / 30.4)) : null;
    const per = g.goalAmount && months ? Math.ceil(g.goalAmount / months).toLocaleString("de-DE") + " €/Monat" : "";
    return `<div class="goal" data-id="${g.id}">
      <div class="goal-top"><b>🎯 ${esc(g.title)}</b>${left !== null ? `<span class="left">${left} Tage</span>` : ""}</div>
      <div class="sub">${g.goalAmount ? g.goalAmount.toLocaleString("de-DE") + " €" : ""}${per ? " · " + per : ""}${g.date ? " · bis " + fmtShort(g.date) : ""}</div>
      <div class="ring-row"><div class="bar"><span style="width:${Math.max(4, (passed / total) * 100)}%"></span></div></div>
    </div>`;
  }).join("") : `<p class="muted small">Noch keine Ziele. Schreib irgendwo „Ziel: …“ auf, dann taucht es hier auf.</p>`;
}

// ---------------------------------------------------------------- Render: Heute-Spalte
function renderToday() {
  const d = state.digest; if (!d) return;
  const dt = parse(d.date);
  const byId = Object.fromEntries(state.items.map((i) => [i.id, i]));
  $("#briefingDate").textContent = `${DOW_LONG[dt.getDay()]}, ${dt.getDate()}. ${MON[dt.getMonth()]}`;
  $("#briefingTitle").textContent = d.title;
  $("#briefingList").innerHTML = d.rows.slice(0, 7).map((r) => `<li data-id="${r.id}"><span class="e">${byId[r.id] ? CAT[catOf(byId[r.id])].e : "•"}</span><span>${esc(r.text)}</span></li>`).join("");

  const undated = state.items.filter((i) => i.type === "task" && !i.date && i.status !== "dismissed")
    .sort((a, b) => (a.status === "done") - (b.status === "done") || b.createdAt.localeCompare(a.createdAt));
  $("#undatedCount").textContent = `${undated.filter((i) => i.status === "open").length} offen`;
  $("#undated").innerHTML = undated.map((i) => `<li>
      <button class="check ${i.status === "done" ? "on" : ""}" data-toggle="${i.id}" aria-label="Erledigt"></button>
      <div><div class="t" data-id="${i.id}" style="${i.status === "done" ? "text-decoration:line-through;color:var(--muted)" : ""}">${esc(i.title)}</div>
      <div class="m">${srcDot(i.source, i.sender ? " · " + esc(i.sender) : "")}${i.mentions > 1 ? ` · ${i.mentions}× erwähnt` : ""}</div></div>
    </li>`).join("") || `<li class="muted small">Alles erledigt.</li>`;

  $("#feed").innerHTML = state.messages.slice(0, 25).map((m) => {
    const found = (m.itemIds || []).map((id) => byId[id]).filter(Boolean);
    const when = new Date(m.receivedAt).toLocaleString("de-DE", { day: "2-digit", month: "2-digit", hour: "2-digit", minute: "2-digit" });
    return `<li><div class="top">${srcDot(m.source, m.sender ? " · " + esc(m.sender) : "")}<span>${when}</span></div>
      <div class="txt">${m.hasAttachment ? "📎 " : ""}${esc(m.text)}</div>
      ${found.length ? `<div class="out">→ ${found.map((f) => `${CAT[catOf(f)].e} ${esc(f.title)}`).join(", ")}</div>` : `<div class="out none">nichts zu tun, ignoriert</div>`}</li>`;
  }).join("") || `<li class="muted small">Noch nichts eingegangen.</li>`;
}

function renderCalendar() {
  renderToolbar();
  if (state.view === "month") renderMonth();
  else if (state.view === "list") renderList();
  else renderWeek();
  renderDayStrip();
  renderMini();
}
function renderAll() { renderCalendar(); renderSources(); renderGoals(); renderToday(); }

async function load() {
  const [items, messages, digest, status] = await Promise.all([api("/api/items"), api("/api/messages"), api("/api/digest"), api("/api/status")]);
  Object.assign(state, { items, messages, digest, status });
  renderAll();
}

// ---------------------------------------------------------------- Detail
function openDetail(id) {
  const it = state.items.find((i) => i.id === id); if (!it) return;
  const c = catOf(it);
  const when = it.date
    ? `${fmtShort(it.date)} (${relDay(it.date)})${it.time ? ` · ${it.time}${it.endTime ? "–" + it.endTime : ""}` : ""}${it.recurrence === "yearly" ? " · jedes Jahr" : it.recurrence === "weekly" ? " · jede Woche" : ""}`
    : it.type === "task" ? "ohne Datum, Erinna erinnert dich jeden Morgen" : "ohne Datum";
  $("#detailBody").innerHTML = `
    <div class="sheet-head" style="align-items:flex-start">
      <div class="d-head" style="${catStyle(it)}">
        <div class="d-ico">${CAT[c].e}</div>
        <div><div class="d-cat">${CAT[c].label}${it.dateKind === "deadline" && it.type === "task" ? " · Frist" : ""}</div><h2>${esc(it.title)}</h2></div>
      </div>
      <button class="icon-btn" data-close aria-label="Schließen">✕</button>
    </div>
    <div class="d-rows">
      <div class="d-row"><span class="i">🕒</span><span>${when}</span></div>
      <div class="d-row"><span class="i">↳</span><span>Erkannt aus ${srcDot(it.source)}${it.sender ? ` von <b>${esc(it.sender)}</b>` : ""}${it.mentions > 1 ? `, ${it.mentions}× erwähnt (${(it.sources || []).join(", ")})` : ""}</span></div>
      ${it.details && it.details !== it.quote ? `<div class="d-row"><span class="i">ℹ︎</span><span>${esc(it.details)}</span></div>` : ""}
    </div>
    ${it.quote ? `<p class="quote" style="${catStyle(it)}">„${esc(it.quote)}“</p>` : ""}
    <div class="d-edit"><input type="date" id="dDate" value="${it.date || ""}" aria-label="Datum" /><input type="time" id="dTime" value="${it.time || ""}" aria-label="Uhrzeit" /></div>
    <div class="d-actions">
      ${it.status === "done"
        ? `<button class="btn" data-act="open" style="grid-column:span 2">Wieder öffnen</button>`
        : `<button class="btn btn-primary" data-act="done">✓ ${it.type === "goal" ? "Ziel erreicht" : it.type === "event" ? "Erledigt / war da" : "Erledigt"}</button>
           <button class="btn" data-act="snooze">Morgen erinnern</button>
           <button class="btn" data-act="dismiss">Ignorieren</button>`}
    </div>`;
  $("#detail").dataset.id = id;
  $("#detail").showModal();
}
$("#detail").addEventListener("click", async (e) => {
  if (e.target === $("#detail") || e.target.closest("[data-close]")) return $("#detail").close();
  const b = e.target.closest("[data-act]"); if (!b) return;
  const act = b.dataset.act, id = $("#detail").dataset.id;
  const body = act === "done" ? { status: "done" } : act === "dismiss" ? { status: "dismissed" } : act === "open" ? { status: "open" } : { snoozeDays: 1 };
  await api(`/api/items/${id}`, { method: "PATCH", body });
  $("#detail").close();
  toast(act === "done" ? "Stark, erledigt ✅" : act === "snooze" ? "Ich erinnere dich morgen." : act === "dismiss" ? "Ausgeblendet. Ähnliches erkenne ich künftig vorsichtiger." : "Wieder offen.");
  load();
});
$("#detail").addEventListener("change", async (e) => {
  if (!e.target.matches("#dDate, #dTime")) return;
  await api(`/api/items/${$("#detail").dataset.id}`, { method: "PATCH", body: { date: $("#dDate").value, time: $("#dTime").value } });
  toast("Gespeichert"); load();
});

// ---------------------------------------------------------------- Klicks
document.addEventListener("click", async (e) => {
  const t = e.target;
  const toggle = t.closest("[data-toggle]");
  if (toggle) {
    const it = state.items.find((i) => i.id === toggle.dataset.toggle);
    await api(`/api/items/${it.id}`, { method: "PATCH", body: { status: it.status === "done" ? "open" : "done" } });
    if (it.status !== "done") toast("Erledigt ✅");
    return load();
  }
  const idEl = t.closest("[data-id]");
  if (idEl && !t.closest("dialog")) return openDetail(idEl.dataset.id);
  const go = t.closest("[data-goto]");
  if (go) {
    state.cursor = go.dataset.goto;
    state.mini = state.cursor.slice(0, 8) + "01";
    if (go.closest(".mo") || go.closest(".wk-head")) setView("day");
    if (go.closest(".mini-grid") && mq.matches) setPane("calendar");
    return renderCalendar();
  }
  const nav = t.closest("[data-nav]");
  if (nav) {
    const n = Number(nav.dataset.nav);
    if (n === 0) state.cursor = todayIso();
    else if (state.view === "day") state.cursor = add(state.cursor, n);
    else if (state.view === "week") state.cursor = add(state.cursor, n * (small.matches ? 3 : 7));
    else if (state.view === "month") state.cursor = addMonths(state.cursor, n);
    else state.cursor = add(state.cursor, n * 7);
    state.mini = state.cursor.slice(0, 8) + "01";
    return renderCalendar();
  }
  const mini = t.closest("[data-mini]");
  if (mini) { state.mini = addMonths(state.mini, Number(mini.dataset.mini)); return renderMini(); }
  const view = t.closest("[data-view]");
  if (view) { setView(view.dataset.view); return renderCalendar(); }
  const pane = t.closest("[data-pane]");
  if (pane && pane.tagName === "BUTTON") return setPane(pane.dataset.pane);
  const open = t.closest("[data-open]");
  if (open) return openDialog(open.dataset.open);
  if (t.closest("[data-close]")) return t.closest("dialog").close();
  if (t.tagName === "DIALOG") t.close(); // Klick auf den Hintergrund
});
function setView(v) { state.view = v; store.set("view", v); }
function setPane(p) {
  document.body.dataset.pane = p;
  $$("#bottomNav [data-pane]").forEach((b) => b.classList.toggle("active", b.dataset.pane === p));
  window.scrollTo({ top: 0 });
}

// ---------------------------------------------------------------- Hinzufügen
function openDialog(name) {
  if (name === "settings") {
    $("#sName").value = state.status?.settings?.name || "";
    $("#sTime").value = state.status?.settings?.digestTime || "08:00";
    $("#icsUrl").value = `${location.origin}/calendar.ics`;
    updatePushState();
  }
  if (name === "add") {
    $("#addResult").textContent = "";
    $("#fileHint").textContent = state.status?.canReadFiles ? "Fotos und PDFs liest die KI." : "Hinweis: Fotos und PDFs brauchen den KI-Schlüssel. Kalender (.ics) und Kontakte (.vcf) gehen auch ohne.";
  }
  $("#" + name).showModal();
}
$("#addTabs").addEventListener("click", (e) => {
  const b = e.target.closest("[data-addtab]"); if (!b) return;
  $$("#addTabs button").forEach((x) => x.setAttribute("aria-selected", String(x === b)));
  $("#addText").hidden = b.dataset.addtab !== "text";
  $("#addFile").hidden = b.dataset.addtab !== "file";
  $("#addCal").hidden = b.dataset.addtab !== "cal";
  $("#addResult").textContent = "";
});

const EXAMPLES = [
  ["WhatsApp", "Papa", "Kannst du morgen die Winterjacke von der Reinigung abholen?"],
  ["E-Mail", "Deutsche Bahn", "Betreff: Ihre Fahrkarte\n\nIhr Zug ICE 571 nach Berlin am Freitag um 08:12"],
  ["E-Mail", "Hermes", "Ihre Sendung wird voraussichtlich übermorgen zugestellt."],
  ["Notizen", "", "Ziel: 5.000 € Notgroschen bis Juni"],
  ["E-Mail", "Frankfurt UAS", "Bitte reichen Sie Ihre Rückmeldung bis 15.01. ein. Frist beachten."],
  ["Telegram", "Lisa", "Vergiss nicht, Oma am Sonntag zum Geburtstag anzurufen"],
];
$("#examples").innerHTML = EXAMPLES.map((x, i) => `<button type="button" data-ex="${i}">${esc(x[2].replace(/^Betreff:[^\n]*\n+/, "").slice(0, 24))}…</button>`).join("");
$("#examples").addEventListener("click", (e) => {
  const b = e.target.closest("[data-ex]"); if (!b) return;
  const [src, sender, text] = EXAMPLES[b.dataset.ex];
  $("#cSource").value = src; $("#cSender").value = sender; $("#cText").value = text; $("#cText").focus();
});

function showResult(r) {
  const items = r.items || [];
  $("#addResult").innerHTML = items.length
    ? `<b>Eingetragen:</b> ${items.map((i) => `${CAT[catOf(i)].e} ${esc(i.title)}${i.date ? " (" + relDay(i.date) + ")" : ""}`).join(", ")}`
    : r.note ? esc(r.note) : "Nichts zu tun gefunden. Das landet nicht in deinem Kalender.";
}
let usedVoice = false;
$("#addText").addEventListener("submit", async (e) => {
  e.preventDefault();
  const text = $("#cText").value.trim(); if (!text) return;
  $("#cSubmit").disabled = true; $("#addResult").textContent = "Erinna liest …";
  try {
    const r = await api("/api/ingest", { method: "POST", body: { source: usedVoice ? "Sprache" : $("#cSource").value, sender: $("#cSender").value, text } });
    showResult(r); $("#cText").value = ""; usedVoice = false; await load();
  } catch (err) { $("#addResult").innerHTML = `<span class="err">${esc(err.message)}</span>`; }
  finally { $("#cSubmit").disabled = false; }
});

// Sprachnotiz (Web Speech API, läuft in Chrome, Edge und Safari)
const Rec = window.SpeechRecognition || window.webkitSpeechRecognition;
let rec = null;
$("#mic").addEventListener("click", () => {
  if (!Rec) return toast("Dein Browser kann keine Spracheingabe. Probier Chrome oder Safari.");
  if (rec) { rec.stop(); return; }
  rec = new Rec(); rec.lang = "de-DE"; rec.interimResults = true; rec.continuous = false;
  const base = $("#cText").value ? $("#cText").value + " " : "";
  rec.onresult = (ev) => { $("#cText").value = base + [...ev.results].map((r) => r[0].transcript).join(""); usedVoice = true; };
  rec.onend = () => { $("#mic").classList.remove("rec"); rec = null; };
  rec.onerror = () => toast("Mikrofon nicht verfügbar.");
  $("#mic").classList.add("rec"); rec.start();
});

// Dateien
const drop = $("#drop");
["dragenter", "dragover"].forEach((ev) => drop.addEventListener(ev, (e) => { e.preventDefault(); drop.classList.add("over"); }));
["dragleave", "drop"].forEach((ev) => drop.addEventListener(ev, (e) => { e.preventDefault(); drop.classList.remove("over"); }));
drop.addEventListener("drop", (e) => e.dataTransfer.files[0] && uploadFile(e.dataTransfer.files[0]));
$("#fileInput").addEventListener("change", (e) => e.target.files[0] && uploadFile(e.target.files[0]));
async function uploadFile(file) {
  if (file.size > 15_000_000) return ($("#addResult").textContent = "Die Datei ist größer als 15 MB.");
  $("#addResult").textContent = `Lese ${file.name} …`;
  const data = await new Promise((res, rej) => { const fr = new FileReader(); fr.onload = () => res(String(fr.result).split(",")[1]); fr.onerror = rej; fr.readAsDataURL(file); });
  try {
    const r = await api("/api/upload", { method: "POST", body: { filename: file.name, mediaType: file.type || "", data } });
    showResult(r); await load();
  } catch (err) { $("#addResult").innerHTML = `<span class="err">${esc(err.message)}</span>`; }
  $("#fileInput").value = "";
}
$("#addCal").addEventListener("submit", async (e) => {
  e.preventDefault();
  $("#addResult").textContent = "Verbinde Kalender …";
  try {
    const r = await api("/api/sources/calendar", { method: "POST", body: { url: $("#calUrl").value } });
    $("#addResult").innerHTML = `<b>Verbunden.</b> ${r.imported} Termine übernommen, wird stündlich aktualisiert.`;
    $("#calUrl").value = ""; load();
  } catch (err) { $("#addResult").innerHTML = `<span class="err">${esc(err.message)}</span>`; }
});

// ---------------------------------------------------------------- Push & Einstellungen
function b64ToUint8(b64) {
  const p = "=".repeat((4 - (b64.length % 4)) % 4);
  const raw = atob((b64 + p).replace(/-/g, "+").replace(/_/g, "/"));
  return Uint8Array.from([...raw].map((c) => c.charCodeAt(0)));
}
async function currentSub() { try { return await (await navigator.serviceWorker.ready).pushManager.getSubscription(); } catch { return null; } }
async function enablePush() {
  if (!("serviceWorker" in navigator) || !("PushManager" in window)) { toast("Push geht hier nicht. iPhone: erst „Zum Home-Bildschirm“, Verbindung muss https sein."); return false; }
  if ((await Notification.requestPermission()) !== "granted") { toast("Push wurde nicht erlaubt."); return false; }
  const reg = await navigator.serviceWorker.ready;
  const sub = await reg.pushManager.subscribe({ userVisibleOnly: true, applicationServerKey: b64ToUint8(state.status.vapidPublicKey) });
  await api("/api/push/subscribe", { method: "POST", body: sub.toJSON() });
  updatePushState(); return true;
}
async function updatePushState() { $("#pushState").textContent = (await currentSub()) ? "Aktiv auf diesem Gerät." : "Noch nicht aktiv."; }
$("#enablePush").addEventListener("click", enablePush);
$("#sendPush").addEventListener("click", async () => {
  if (!(await currentSub()) && !(await enablePush())) return;
  const r = await api("/api/push/test", { method: "POST" });
  toast(r.sent ? `Briefing an ${r.sent} Gerät(e) geschickt` : "Kein Gerät für Push registriert.");
});
$("#settings").addEventListener("close", async () => {
  await api("/api/settings", { method: "PUT", body: { name: $("#sName").value.trim(), digestTime: $("#sTime").value } });
  load();
});
$("#copyIcs").addEventListener("click", async () => { try { await navigator.clipboard.writeText($("#icsUrl").value); toast("Link kopiert"); } catch { $("#icsUrl").select(); } });
$("#checkMail").addEventListener("click", async () => { const r = await api("/api/sources/mail/check", { method: "POST" }); toast(r.checked ? `${r.checked} neue Mails gelesen` : "Keine neuen Mails (oder Postfach nicht verbunden)."); load(); });
$("#resetDemo").addEventListener("click", async () => { await api("/api/demo/reset", { method: "POST" }); $("#settings").close(); toast("Demo zurückgesetzt"); load(); });

function toast(msg) {
  const t = $("#toast"); t.textContent = msg; t.classList.add("show");
  clearTimeout(toast.t); toast.t = setTimeout(() => t.classList.remove("show"), 2800);
}

// ---------------------------------------------------------------- Start
mq.addEventListener("change", renderCalendar);
small.addEventListener("change", renderCalendar);
setPane(document.body.dataset.pane || "calendar");
if ("serviceWorker" in navigator) navigator.serviceWorker.register("/sw.js").catch(() => {});
load();
setInterval(load, 60_000);
