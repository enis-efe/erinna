import test from "node:test";
import assert from "node:assert/strict";
import { parseIcs, parseVcf } from "./importers.js";

test("ICS: Termin mit Uhrzeit, ganztägig, vergangene werden ignoriert", () => {
  const ics = [
    "BEGIN:VCALENDAR",
    "BEGIN:VEVENT", "UID:a", "DTSTART;TZID=Europe/Berlin:20261203T090000", "DTEND;TZID=Europe/Berlin:20261203T110000", "SUMMARY:Klausur Datenbanken", "LOCATION:Raum 1\\, Gebäude 4", "END:VEVENT",
    "BEGIN:VEVENT", "UID:b", "DTSTART;VALUE=DATE:20261224", "SUMMARY:Heiligabend", "END:VEVENT",
    "BEGIN:VEVENT", "UID:c", "DTSTART:20250101T100000", "SUMMARY:Alt", "END:VEVENT",
    "END:VCALENDAR",
  ].join("\r\n");
  const out = parseIcs(ics, "2026-12-01").map((e) => [e.title, e.category, e.date, e.time, e.end_time]);
  assert.deepEqual(out, [["Klausur Datenbanken", "uni", "2026-12-03", "09:00", "11:00"], ["Heiligabend", "termin", "2026-12-24", null, null]]);
});

test("VCF: Geburtstage mit und ohne Jahr", () => {
  const vcf = "BEGIN:VCARD\nFN:Mama\nBDAY:1975-03-14\nEND:VCARD\nBEGIN:VCARD\nFN:Ali\nBDAY:--1205\nEND:VCARD\nBEGIN:VCARD\nFN:Ohne\nEND:VCARD";
  const out = parseVcf(vcf, "2026-12-01").map((e) => [e.title, e.date, e.recurrence, e.details]);
  assert.deepEqual(out, [["Geburtstag Mama", "2027-03-14", "yearly", "wird 52"], ["Geburtstag Ali", "2026-12-05", "yearly", ""]]);
});
