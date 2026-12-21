package app.erinna

import android.app.Notification
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Log

/**
 * Liest neue Benachrichtigungen ausgewählter Messenger mit und schickt den Text an den Erinna-Server.
 * Android erlaubt das nur, wenn der Nutzer unter "Benachrichtigungszugriff" ausdrücklich zustimmt.
 * Gelesen wird nur, was als Benachrichtigung ankommt (keine alten Chats, keine stummgeschalteten Chats).
 */
class ErinnaNotificationListener : NotificationListenerService() {

    companion object {
        /** Paketname -> Anzeigename der Quelle. Nur diese Apps werden gelesen. */
        val SOURCES = mapOf(
            "com.whatsapp" to "WhatsApp",
            "com.whatsapp.w4b" to "WhatsApp",
            "org.telegram.messenger" to "Telegram",
            "org.thoughtcrime.securesms" to "Signal",
            "com.google.android.apps.messaging" to "SMS",
            "com.samsung.android.messaging" to "SMS",
            "com.instagram.android" to "Instagram",
            "com.google.android.gm" to "E-Mail",
            "com.microsoft.office.outlook" to "E-Mail",
        )
        private val recent = ArrayDeque<String>()
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        // Der Dienst läuft dauerhaft im Hintergrund, also beobachten wir hier auch neue Screenshots
        DeviceSync.watchScreenshots(this)
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        val source = SOURCES[sbn.packageName] ?: return
        if (!Prefs.isEnabled(this, sbn.packageName)) return
        val n = sbn.notification
        // Gruppen-Zusammenfassungen ("5 neue Nachrichten") überspringen
        if (n.flags and Notification.FLAG_GROUP_SUMMARY != 0) return

        val extras = n.extras
        val sender = extras.getCharSequence(Notification.EXTRA_TITLE)?.toString().orEmpty()
        val messages = extras.getParcelableArray(Notification.EXTRA_MESSAGES)
        val texts: List<String> = if (messages != null && messages.isNotEmpty()) {
            Notification.MessagingStyle.Message.getMessagesFromBundleArray(messages)
                .mapNotNull { it.text?.toString() }
                .takeLast(1) // nur die neueste Nachricht, ältere wurden schon geschickt
        } else {
            listOfNotNull(
                (extras.getCharSequence(Notification.EXTRA_BIG_TEXT) ?: extras.getCharSequence(Notification.EXTRA_TEXT))?.toString()
            )
        }

        for (text in texts) {
            if (text.isBlank()) continue
            val key = "$source|$sender|$text"
            synchronized(recent) {
                if (recent.contains(key)) return@synchronized
                recent.addLast(key)
                if (recent.size > 200) recent.removeFirst()
                Log.d("Erinna", "Neue Nachricht von $sender über $source")
                Uploader.send(this, source, sender, text)
            }
        }
    }
}
