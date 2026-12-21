package app.erinna

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.widget.*
import androidx.appcompat.app.AppCompatActivity
import androidx.core.app.NotificationManagerCompat

/**
 * Einfacher Einrichtungs-Bildschirm: Server-Adresse, Token, Benachrichtigungszugriff, welche Apps gelesen werden.
 * Nimmt außerdem geteilten Text aus dem Teilen-Menü an.
 */
class MainActivity : AppCompatActivity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleShare(intent)

        val pad = (16 * resources.displayMetrics.density).toInt()
        val root = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(pad, pad * 2, pad, pad) }

        root.addView(TextView(this).apply { text = "Erinna"; textSize = 28f })
        root.addView(TextView(this).apply { text = "Erinna liest neue Nachrichten deiner Apps mit und erinnert dich an alles, was zu tun ist." })

        val server = EditText(this).apply { hint = "Server, z. B. http://192.168.178.20:3000"; setText(Prefs.server(this@MainActivity)) }
        val token = EditText(this).apply { hint = "Token (optional)"; setText(Prefs.token(this@MainActivity)) }
        root.addView(server); root.addView(token)
        root.addView(Button(this).apply {
            text = "Speichern"
            setOnClickListener {
                Prefs.save(this@MainActivity, server.text.toString(), token.text.toString())
                Toast.makeText(this@MainActivity, "Gespeichert", Toast.LENGTH_SHORT).show()
            }
        })

        val access = Button(this)
        fun refresh() {
            val granted = NotificationManagerCompat.getEnabledListenerPackages(this).contains(packageName)
            access.text = if (granted) "✓ Benachrichtigungszugriff aktiv" else "Benachrichtigungszugriff erlauben"
        }
        access.setOnClickListener { startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS)) }
        root.addView(access); refresh()

        root.addView(TextView(this).apply { text = "\nWeitere Quellen auf dem Handy:"; textSize = 16f })
        root.addView(Button(this).apply {
            text = "Kalender-Termine übernehmen"
            setOnClickListener { withPermission(Manifest.permission.READ_CALENDAR) { DeviceSync.syncCalendar(this@MainActivity); toast("Kalender wird übernommen") } }
        })
        root.addView(Button(this).apply {
            text = "Geburtstage aus Kontakten übernehmen"
            setOnClickListener { withPermission(Manifest.permission.READ_CONTACTS) { DeviceSync.syncBirthdays(this@MainActivity); toast("Geburtstage werden übernommen") } }
        })
        root.addView(CheckBox(this).apply {
            text = "Neue Screenshots auswerten (Tickets, Briefe, Chats)"
            isChecked = Prefs.screenshots(this@MainActivity)
            setOnCheckedChangeListener { _, on ->
                Prefs.setScreenshots(this@MainActivity, on)
                if (on) withPermission(if (Build.VERSION.SDK_INT >= 33) Manifest.permission.READ_MEDIA_IMAGES else Manifest.permission.READ_EXTERNAL_STORAGE) {
                    DeviceSync.watchScreenshots(this@MainActivity)
                }
            }
        })

        root.addView(TextView(this).apply { text = "\nDiese Apps liest Erinna:"; textSize = 16f })
        ErinnaNotificationListener.SOURCES.entries.distinctBy { it.value + it.key.substringBefore('.') }.forEach { (pkg, name) ->
            root.addView(CheckBox(this).apply {
                text = "$name ($pkg)"
                isChecked = Prefs.isEnabled(this@MainActivity, pkg)
                setOnCheckedChangeListener { _, on -> Prefs.setEnabled(this@MainActivity, pkg, on) }
            })
        }

        setContentView(ScrollView(this).apply { addView(root) })
    }

    private var pending: (() -> Unit)? = null
    private fun withPermission(perm: String, action: () -> Unit) {
        if (checkSelfPermission(perm) == android.content.pm.PackageManager.PERMISSION_GRANTED) action()
        else { pending = action; requestPermissions(arrayOf(perm), 1) }
    }
    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (grantResults.firstOrNull() == android.content.pm.PackageManager.PERMISSION_GRANTED) pending?.invoke()
        pending = null
    }
    private fun toast(msg: String) = Toast.makeText(this, msg, Toast.LENGTH_SHORT).show()

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleShare(intent)
    }

    private fun handleShare(intent: Intent?) {
        if (intent?.action != Intent.ACTION_SEND) return
        val type = intent.type ?: ""
        if (type.startsWith("image/") || type == "application/pdf") {
            @Suppress("DEPRECATION")
            val uri = intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM) ?: return
            val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: return
            Uploader.upload(this, uri.lastPathSegment ?: "datei", type, bytes)
            toast("An Erinna geschickt"); finish(); return
        }
        val text = intent.getStringExtra(Intent.EXTRA_TEXT) ?: return
        Uploader.send(this, "Geteilt", intent.getStringExtra(Intent.EXTRA_SUBJECT) ?: "", text)
        Toast.makeText(this, "An Erinna geschickt", Toast.LENGTH_SHORT).show()
        finish()
    }
}
