// Einfacher Datei-Speicher für den Prototyp. In Produktion: Postgres (EU-Region) mit Verschlüsselung.
import fs from "node:fs";
import path from "node:path";
import crypto from "node:crypto";

const DATA_DIR = process.env.ERINNA_DATA_DIR || path.resolve("data");
const FILE = path.join(DATA_DIR, "db.json");

const empty = () => ({
  messages: [],      // Rohnachrichten, die reingekommen sind (Quelle, Absender, Text)
  items: [],         // erkannte Aufgaben, Termine, Ziele
  subscriptions: [], // Web-Push-Abos
  settings: { digestTime: "08:00", lastDigestDate: null, name: "" },
});

let db = load();

function load() {
  try {
    return { ...empty(), ...JSON.parse(fs.readFileSync(FILE, "utf8")) };
  } catch {
    return empty();
  }
}

export function save() {
  fs.mkdirSync(DATA_DIR, { recursive: true });
  const tmp = FILE + ".tmp";
  fs.writeFileSync(tmp, JSON.stringify(db, null, 2));
  fs.renameSync(tmp, FILE);
}

export const id = () => crypto.randomUUID();
export const getDb = () => db;
export function reset() {
  db = empty();
  save();
}
