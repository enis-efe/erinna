// Baut aus server/dates.js + der Regel-Erkennung in server/extract.js eine Swift-Datei,
// die das JavaScript als Text enthält (läuft auf dem iPhone in JavaScriptCore, ohne Internet).
// Aufruf: node ios/tools/build-heuristic.mjs
import fs from "node:fs";
const root = new URL("../../", import.meta.url);
const dates = fs.readFileSync(new URL("server/dates.js", root), "utf8");
const extract = fs.readFileSync(new URL("server/extract.js", root), "utf8");
const start = extract.indexOf("const MONTH_IDX");
const strip = (s) => s.replace(/^export\s+\{[^}]*\};?\s*$/gm, "").replace(/^export\s+/gm, "");
// Schnittstelle für Swift (JavaScriptCore). erinnaFindDate nutzt die Apple-KI-Erkennung, um Wochentage mit
// derselben Logik wie die Regel-Erkennung nachzurechnen (siehe OnDeviceAI.fixDates).
const js = `(function(){\n${strip(dates)}\n${strip(extract.slice(start))}\n` +
  `this.erinnaExtract = function(text, refDate){ return JSON.stringify(heuristicExtract(String(text), String(refDate))); };\n` +
  `this.erinnaFindDate = function(text, refDate){ return JSON.stringify(findDate(String(text), String(refDate))); };\n` +
  `this.erinnaCategorize = function(type, text){ return categorize(String(type), String(text)); };\n}).call(this);\n`;
if (js.includes('"""#')) throw new Error("JS enthält Swift-Raw-String-Ende");
const swift = `// Automatisch erzeugt aus server/extract.js + server/dates.js (node ios/tools/build-heuristic.mjs). Nicht von Hand ändern.\nenum HeuristicJS {\n    static let source = #"""\n${js}"""#\n}\n`;
fs.writeFileSync(new URL("ios/Erinna/HeuristicJS.swift", root), swift);
fs.writeFileSync(new URL("ios/tools/heuristic.bundle.js", root), js);
console.log("ok", js.length, "Zeichen");
