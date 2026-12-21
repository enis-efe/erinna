// E-Mail-Postfach automatisch lesen (IMAP). Funktioniert mit Gmail, Outlook, GMX, Web.de, iCloud.
// Gmail: 2-Faktor an, dann ein App-Passwort erstellen (myaccount.google.com/apppasswords).
// In Produktion: Gmail-/Microsoft-API mit OAuth statt Passwort.
import { ImapFlow } from "imapflow";
import { simpleParser } from "mailparser";
import { getDb, save } from "./store.js";
import { ingest } from "./planner.js";
import { canReadFiles } from "./extract.js";

const cfg = {
  host: process.env.ERINNA_IMAP_HOST,
  port: Number(process.env.ERINNA_IMAP_PORT || 993),
  user: process.env.ERINNA_IMAP_USER,
  pass: process.env.ERINNA_IMAP_PASS,
};
export const mailConfigured = () => !!(cfg.host && cfg.user && cfg.pass);

// Absender, die fast nie etwas Erinnerungswürdiges schicken (spart KI-Kosten)
const SKIP = /(newsletter|no-?reply@.*(linkedin|facebook|instagram|tiktok|pinterest)|marketing|news@|promo)/i;
// Mails müssen nach etwas klingen, das man tun oder wissen muss
const HINT = /(termin|rechnung|zahl|fällig|frist|bestätig|buchung|flug|zug|ticket|hotel|lieferung|zustell|sendung|paket|abhol|kündig|vertrag|erinnerung|einladung|prüfung|klausur|anmeld|rückmeld|bewerbung|interview|gespräch|\d{1,2}\.\d{1,2}\.)/i;
const MAX_TEXT = 8000; // lange Mails (Newsletter-artig) werden gekürzt; Termine stehen fast immer oben

let running = false;
export async function pollMail() {
  if (!mailConfigured() || running) return { checked: 0 };
  running = true;
  const db = getDb();
  db.settings.mail ||= { lastUid: 0, lastCheck: null, error: null };
  const state = db.settings.mail;
  const client = new ImapFlow({ host: cfg.host, port: cfg.port, secure: true, auth: { user: cfg.user, pass: cfg.pass }, logger: false });
  let checked = 0;
  try {
    await client.connect();
    const lock = await client.getMailboxLock("INBOX");
    try {
      const since = new Date(Date.now() - 14 * 86400000);
      const uids = (await client.search(state.lastUid ? { uid: `${state.lastUid + 1}:*` } : { since }, { uid: true })) || [];
      for (const uid of uids.slice(-50)) {
        if (uid <= state.lastUid) continue;
        const msg = await client.fetchOne(String(uid), { source: true }, { uid: true });
        const mail = await simpleParser(msg.source);
        state.lastUid = Math.max(state.lastUid, uid);
        checked++;
        const from = mail.from?.value?.[0];
        const subject = mail.subject || "";
        const body = (mail.text || "").replace(/\n{3,}/g, "\n\n");
        if (SKIP.test(from?.address || "") || !HINT.test(subject + " " + body.slice(0, 3000))) continue;
        // PDF-Anhänge (Rechnungen, Tickets) kann nur Claude lesen
        const attachments = canReadFiles()
          ? (mail.attachments || []).filter((a) => a.contentType === "application/pdf" && a.size < 5_000_000).slice(0, 2)
              .map((a) => ({ mediaType: "application/pdf", data: a.content.toString("base64") }))
          : [];
        await ingest({
          source: "E-Mail",
          sender: from?.name || from?.address || "",
          text: `Betreff: ${subject}\n\n${body.slice(0, MAX_TEXT)}`,
          receivedAt: (mail.date || new Date()).toISOString(),
          attachments,
        });
      }
    } finally { lock.release(); }
    await client.logout();
    state.error = null;
  } catch (e) {
    state.error = e.message;
    console.warn("[erinna] Mail-Abruf fehlgeschlagen:", e.message);
  } finally {
    state.lastCheck = new Date().toISOString();
    save();
    running = false;
  }
  return { checked };
}
