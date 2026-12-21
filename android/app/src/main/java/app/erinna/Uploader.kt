package app.erinna

import android.content.Context
import android.util.Log
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.time.Instant
import java.util.Base64
import java.util.concurrent.Executors

/** Schickt eine Nachricht an POST {server}/api/ingest. */
object Uploader {
    private val pool = Executors.newSingleThreadExecutor()

    /** Datei an POST {server}/api/upload (Foto, PDF, .ics, .vcf). */
    fun upload(ctx: Context, filename: String, mediaType: String, bytes: ByteArray) {
        val body = JSONObject()
            .put("filename", filename)
            .put("mediaType", mediaType)
            .put("data", Base64.getEncoder().encodeToString(bytes))
            .toString()
        post(ctx, "/api/upload", body)
    }

    private fun post(ctx: Context, path: String, body: String) {
        val server = Prefs.server(ctx).trimEnd('/')
        val token = Prefs.token(ctx)
        if (server.isBlank()) return
        pool.execute {
            try {
                val conn = (URL("$server$path").openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"; doOutput = true; connectTimeout = 10_000; readTimeout = 120_000
                    setRequestProperty("Content-Type", "application/json; charset=utf-8")
                    if (token.isNotBlank()) setRequestProperty("Authorization", "Bearer $token")
                }
                conn.outputStream.use { it.write(body.toByteArray()) }
                Log.d("Erinna", "$path: HTTP ${conn.responseCode}")
                conn.disconnect()
            } catch (e: Exception) {
                Log.w("Erinna", "$path fehlgeschlagen", e)
            }
        }
    }

    fun send(ctx: Context, source: String, sender: String, text: String) {
        val server = Prefs.server(ctx).trimEnd('/')
        val token = Prefs.token(ctx)
        if (server.isBlank()) return
        pool.execute {
            try {
                val body = JSONObject()
                    .put("source", source)
                    .put("sender", sender)
                    .put("text", text)
                    .put("receivedAt", Instant.now().toString())
                    .toString()
                val conn = (URL("$server/api/ingest").openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    doOutput = true
                    connectTimeout = 10_000
                    readTimeout = 60_000
                    setRequestProperty("Content-Type", "application/json; charset=utf-8")
                    if (token.isNotBlank()) setRequestProperty("Authorization", "Bearer $token")
                }
                conn.outputStream.use { it.write(body.toByteArray()) }
                Log.d("Erinna", "Upload: HTTP ${conn.responseCode}")
                conn.disconnect()
            } catch (e: Exception) {
                // Prototyp: verworfen. Produktion: in Room-DB puffern und mit WorkManager erneut senden.
                Log.w("Erinna", "Upload fehlgeschlagen", e)
            }
        }
    }
}
