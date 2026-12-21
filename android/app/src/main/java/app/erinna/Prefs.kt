package app.erinna

import android.content.Context

object Prefs {
    private fun p(ctx: Context) = ctx.getSharedPreferences("erinna", Context.MODE_PRIVATE)
    fun server(ctx: Context) = p(ctx).getString("server", "http://192.168.178.20:3000")!!
    fun token(ctx: Context) = p(ctx).getString("token", "")!!
    fun isEnabled(ctx: Context, pkg: String) = p(ctx).getBoolean("app_$pkg", true)
    fun save(ctx: Context, server: String, token: String) =
        p(ctx).edit().putString("server", server).putString("token", token).apply()
    fun screenshots(ctx: Context) = p(ctx).getBoolean("screenshots", false)
    fun setScreenshots(ctx: Context, on: Boolean) = p(ctx).edit().putBoolean("screenshots", on).apply()
    fun setEnabled(ctx: Context, pkg: String, on: Boolean) = p(ctx).edit().putBoolean("app_$pkg", on).apply()
}
