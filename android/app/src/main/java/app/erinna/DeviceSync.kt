package app.erinna

import android.content.Context
import android.database.ContentObserver
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.CalendarContract
import android.provider.ContactsContract
import android.provider.MediaStore
import android.util.Log
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/**
 * Weitere Quellen auf dem Handy:
 * - Kalender: Termine der nächsten 90 Tage (alle Konten: Google, Samsung, Outlook-App, Uni …)
 * - Kontakte: Geburtstage
 * - Screenshots: neue Screenshots (z. B. von Chats, Tickets, Briefen) werden von der KI ausgewertet
 * Alles nur nach Zustimmung des Nutzers (Laufzeit-Berechtigungen + Schalter in der App).
 */
object DeviceSync {

    fun syncCalendar(ctx: Context) {
        val now = System.currentTimeMillis()
        val uri = CalendarContract.Instances.CONTENT_URI.buildUpon()
            .appendPath(now.toString()).appendPath((now + 90L * 86_400_000).toString()).build()
        val fmtUtc = SimpleDateFormat("yyyyMMdd'T'HHmmss'Z'", Locale.ROOT).apply { timeZone = TimeZone.getTimeZone("UTC") }
        val fmtDay = SimpleDateFormat("yyyyMMdd", Locale.ROOT).apply { timeZone = TimeZone.getTimeZone("UTC") }
        val sb = StringBuilder("BEGIN:VCALENDAR\r\nVERSION:2.0\r\n")
        try {
            ctx.contentResolver.query(
                uri,
                arrayOf(CalendarContract.Instances.EVENT_ID, CalendarContract.Instances.BEGIN, CalendarContract.Instances.END,
                    CalendarContract.Instances.TITLE, CalendarContract.Instances.EVENT_LOCATION, CalendarContract.Instances.ALL_DAY),
                null, null, CalendarContract.Instances.BEGIN
            )?.use { c ->
                while (c.moveToNext()) {
                    val allDay = c.getInt(5) == 1
                    val begin = Date(c.getLong(1)); val end = Date(c.getLong(2))
                    sb.append("BEGIN:VEVENT\r\nUID:android-${c.getLong(0)}-${c.getLong(1)}\r\n")
                    if (allDay) sb.append("DTSTART;VALUE=DATE:${fmtDay.format(begin)}\r\n")
                    else sb.append("DTSTART:${fmtUtc.format(begin)}\r\nDTEND:${fmtUtc.format(end)}\r\n")
                    sb.append("SUMMARY:${esc(c.getString(3))}\r\n")
                    c.getString(4)?.takeIf { it.isNotBlank() }?.let { sb.append("LOCATION:${esc(it)}\r\n") }
                    sb.append("END:VEVENT\r\n")
                }
            }
        } catch (e: SecurityException) {
            Log.w("Erinna", "Keine Kalender-Berechtigung"); return
        }
        sb.append("END:VCALENDAR\r\n")
        Uploader.upload(ctx, "handy-kalender.ics", "text/calendar", sb.toString().toByteArray())
    }

    fun syncBirthdays(ctx: Context) {
        val sb = StringBuilder()
        try {
            ctx.contentResolver.query(
                ContactsContract.Data.CONTENT_URI,
                arrayOf(ContactsContract.Contacts.DISPLAY_NAME, ContactsContract.CommonDataKinds.Event.START_DATE),
                "${ContactsContract.Data.MIMETYPE}=? AND ${ContactsContract.CommonDataKinds.Event.TYPE}=?",
                arrayOf(ContactsContract.CommonDataKinds.Event.CONTENT_ITEM_TYPE, ContactsContract.CommonDataKinds.Event.TYPE_BIRTHDAY.toString()),
                null
            )?.use { c ->
                while (c.moveToNext()) {
                    val name = c.getString(0) ?: continue
                    val date = c.getString(1) ?: continue // "1999-03-14" oder "--03-14"
                    sb.append("BEGIN:VCARD\nFN:$name\nBDAY:$date\nEND:VCARD\n")
                }
            }
        } catch (e: SecurityException) {
            Log.w("Erinna", "Keine Kontakte-Berechtigung"); return
        }
        if (sb.isNotEmpty()) Uploader.upload(ctx, "geburtstage.vcf", "text/vcard", sb.toString().toByteArray())
    }

    private var observer: ContentObserver? = null
    private var lastSeen = 0L

    /** Beobachtet neue Screenshots und schickt sie zur Auswertung (nur wenn eingeschaltet). */
    fun watchScreenshots(ctx: Context) {
        if (observer != null) return
        val app = ctx.applicationContext
        lastSeen = System.currentTimeMillis() / 1000
        observer = object : ContentObserver(Handler(Looper.getMainLooper())) {
            override fun onChange(selfChange: Boolean, uri: Uri?) {
                if (!Prefs.screenshots(app)) return
                try {
                    app.contentResolver.query(
                        MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                        arrayOf(MediaStore.Images.Media._ID, MediaStore.Images.Media.DISPLAY_NAME, MediaStore.Images.Media.RELATIVE_PATH, MediaStore.Images.Media.DATE_ADDED, MediaStore.Images.Media.MIME_TYPE),
                        "${MediaStore.Images.Media.DATE_ADDED} > ?", arrayOf(lastSeen.toString()),
                        "${MediaStore.Images.Media.DATE_ADDED} DESC"
                    )?.use { c ->
                        while (c.moveToNext()) {
                            lastSeen = maxOf(lastSeen, c.getLong(3))
                            val path = c.getString(2) ?: ""
                            if (!path.contains("Screenshot", ignoreCase = true)) continue
                            val itemUri = Uri.withAppendedPath(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, c.getLong(0).toString())
                            val bytes = app.contentResolver.openInputStream(itemUri)?.use { it.readBytes() } ?: continue
                            if (bytes.size > 10_000_000) continue
                            Uploader.upload(app, c.getString(1) ?: "screenshot.png", c.getString(4) ?: "image/png", bytes)
                        }
                    }
                } catch (e: SecurityException) {
                    Log.w("Erinna", "Keine Foto-Berechtigung")
                }
            }
        }
        app.contentResolver.registerContentObserver(MediaStore.Images.Media.EXTERNAL_CONTENT_URI, true, observer!!)
    }

    private fun esc(s: String?) = (s ?: "").replace("\\", "\\\\").replace(",", "\\,").replace(";", "\;").replace("\n", "\\n")
}
