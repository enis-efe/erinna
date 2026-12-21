import test from "node:test";
import assert from "node:assert/strict";
import { heuristicExtract } from "./extract.js";

const REF = "2026-12-01"; // Dienstag
const one = (t) => heuristicExtract(t, REF).map((i) => [i.type, i.title, i.date, i.time]);

test("WhatsApp: Reifen wechseln (Datum aus Nachbarsatz)", () => {
  assert.deepEqual(one("Ja, wir müssen Reifen wechseln. Am besten diese Woche noch."), [["task", "Reifen wechseln", "2026-12-06", null]]);
});
test("Telegram: Wasser holen ohne Datum", () => {
  assert.deepEqual(one("Du musst noch Wasser holen gehen!"), [["task", "Wasser holen", null, null]]);
});
test("Notiz: Arzttermin 13.06. liegt im nächsten Jahr", () => {
  assert.deepEqual(one("am 13.06. habe ich einen Arzttermin"), [["event", "Arzttermin", "2027-06-13", null]]);
});
test("Notiz: Termin mit Uhrzeit und Dr.-Abkürzung", () => {
  assert.deepEqual(one("3.12. Arzttermin um 10:15 bei Dr. Weber"), [["event", "Arzttermin bei Dr. Weber", "2026-12-03", "10:15"]]);
});
test("Ziel mit Betrag und Monat", () => {
  const [g] = heuristicExtract("Ziel: Auto kaufen bis November, 30.000 Euro", REF);
  assert.equal(g.type, "goal");
  assert.equal(g.title, "Auto kaufen");
  assert.equal(g.date, "2027-11-30");
  assert.equal(g.goal_amount_eur, 30000);
});
test("Smalltalk wird ignoriert", () => {
  assert.deepEqual(one("Bro, hast du GTA schon durch? 😂"), []);
});
test("Mail mit Frist", () => {
  assert.deepEqual(one("Bitte überweisen Sie den offenen Betrag bis 15.12. Vielen Dank."), [["task", "Rechnung bezahlen", "2026-12-15", null]]);
});
test("Wochentag und Uhrzeit", () => {
  assert.deepEqual(one("Treffen mit Lisa am Samstag um 19.30 Uhr"), [["event", "Treffen mit Lisa", "2026-12-05", "19:30"]]);
});

test("Paket, Rechnung, Flug, Geburtstag: Kategorien", () => {
  const cat = (t) => heuristicExtract(t, REF).map((i) => [i.category, i.title, i.date, i.time, i.recurrence]);
  assert.deepEqual(cat("Ihre Sendung wird voraussichtlich am 04.12. zugestellt."), [["paket", "Paket kommt", "2026-12-04", null, "none"]]);
  assert.deepEqual(cat("Rechnung Nr. 4711: Bitte zahlen Sie 84,20 € bis zum 20.12."), [["zahlung", "Rechnung bezahlen (84,20 €)", "2026-12-20", null, "none"]]);
  assert.deepEqual(cat("Dein Flug LH1300 nach Istanbul am 22.12. um 07:35"), [["reise", "Flug LH1300 nach Istanbul", "2026-12-22", "07:35", "none"]]);
  assert.deepEqual(cat("Geburtstag Mama am 14.03."), [["geburtstag", "Geburtstag Mama", "2027-03-14", null, "yearly"]]);
});

test("Umgangssprache: kannst du, trennbare Verben, übermorgen", () => {
  assert.deepEqual(one("Kannst du morgen die Winterjacke von der Reinigung abholen?"), [["task", "Winterjacke von der Reinigung abholen", "2026-12-02", null]]);
  assert.deepEqual(one("Vergiss nicht, Oma am Sonntag zum Geburtstag anzurufen"), [["task", "Oma zum Geburtstag anrufen", "2026-12-06", null]]);
  assert.deepEqual(one("Bitte reichen Sie Ihre Rückmeldung bis 15.01. ein. Frist beachten."), [["task", "Rückmeldung einreichen", "2027-01-15", null]]);
  assert.deepEqual(one("Ihre Sendung wird voraussichtlich übermorgen zugestellt."), [["event", "Paket kommt", "2026-12-03", null]]);
});
