package br.com.radarfamiliar

import android.content.Context
import org.json.JSONObject

/// Preferências do trajeto automático, lidas com o app fechado.
object CommuteStore {
    private const val PREFS = "pino_commute"

    fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun saveSession(
        context: Context,
        supabaseUrl: String,
        anonKey: String,
        accessToken: String,
        refreshToken: String,
        expiresAt: Long,
    ) {
        prefs(context).edit()
            .putString("supabase_url", supabaseUrl)
            .putString("anon_key", anonKey)
            .putString("access_token", accessToken)
            .putString("refresh_token", refreshToken)
            .putLong("expires_at", expiresAt)
            .apply()
    }

    fun savePlaces(
        context: Context,
        deviceId: String,
        homeLat: Double,
        homeLng: Double,
        homeRadius: Float,
        workLat: Double,
        workLng: Double,
        workRadius: Float,
    ) {
        prefs(context).edit()
            .putBoolean("enabled", true)
            .putString("device_id", deviceId)
            .putFloat("home_lat", homeLat.toFloat())
            .putFloat("home_lng", homeLng.toFloat())
            .putFloat("home_radius", homeRadius)
            .putFloat("work_lat", workLat.toFloat())
            .putFloat("work_lng", workLng.toFloat())
            .putFloat("work_radius", workRadius)
            .apply()
    }

    fun clear(context: Context) {
        prefs(context).edit()
            .putBoolean("enabled", false)
            .remove("session_id")
            .apply()
    }

    fun enabled(context: Context) = prefs(context).getBoolean("enabled", false)

    fun deviceId(context: Context) = prefs(context).getString("device_id", null)

    fun sessionId(context: Context) = prefs(context).getString("session_id", null)

    fun setSession(context: Context, id: String?, expiresAt: String?) {
        prefs(context).edit()
            .putString("session_id", id)
            .putString("session_expires", expiresAt)
            .apply()
    }

    fun flutterForeground(context: Context, active: Boolean) {
        prefs(context).edit()
            .putLong("flutter_active_at", if (active) System.currentTimeMillis() else 0L)
            .apply()
    }

    fun flutterOwnsRefresh(context: Context): Boolean {
        val at = prefs(context).getLong("flutter_active_at", 0L)
        return System.currentTimeMillis() - at < 30_000
    }

    fun applyTokenJson(context: Context, json: JSONObject) {
        val access = json.optString("access_token")
        val refresh = json.optString("refresh_token")
        val expiresAt = json.optLong("expires_at", 0L)
        if (access.isNotEmpty()) {
            prefs(context).edit()
                .putString("access_token", access)
                .putString("refresh_token", refresh)
                .putLong("expires_at", expiresAt)
                .apply()
        }
    }
}
