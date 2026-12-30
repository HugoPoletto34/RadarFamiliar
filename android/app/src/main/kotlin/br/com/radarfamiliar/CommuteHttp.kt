package br.com.radarfamiliar

import android.content.Context
import android.os.PowerManager
import org.json.JSONObject
import java.io.BufferedReader
import java.io.OutputStreamWriter
import java.net.HttpURLConnection
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone

/// Chamadas REST ao Supabase a partir do nativo (app fechado).
object CommuteHttp {
    private val iso = SimpleDateFormat("yyyy-MM-dd'T'HH:mm:ss.SSS'Z'", Locale.US).apply {
        timeZone = TimeZone.getTimeZone("UTC")
    }

    fun start(context: Context, direction: String): JSONObject? {
        val device = CommuteStore.deviceId(context) ?: return null
        val body = JSONObject()
            .put("p_direction", direction)
            .put("p_event_time", iso.format(Date()))
            .put("p_device_id", device)
        return rpc(context, "commute_start", body)
    }

    fun sendLocation(
        context: Context,
        sessionId: String,
        lat: Double,
        lng: Double,
        accuracy: Float?,
        speed: Float?,
    ): JSONObject? {
        val body = JSONObject()
            .put("p_session_id", sessionId)
            .put("p_lat", lat)
            .put("p_lng", lng)
            .put("p_recorded_at", iso.format(Date()))
        if (accuracy != null) body.put("p_accuracy_m", accuracy.toDouble())
        if (speed != null) body.put("p_speed", speed.toDouble())
        return rpc(context, "commute_location", body)
    }

    fun end(context: Context, sessionId: String?, reason: String): JSONObject? {
        val body = JSONObject().put("p_reason", reason)
        if (sessionId != null) body.put("p_session_id", sessionId)
        return rpc(context, "commute_end", body)
    }

    fun sendDestLocation(
        context: Context,
        tripId: String,
        lat: Double,
        lng: Double,
        accuracy: Float?,
        speed: Float?,
    ): JSONObject? {
        val body = JSONObject()
            .put("p_trip_id", tripId)
            .put("p_lat", lat)
            .put("p_lng", lng)
            .put("p_recorded_at", iso.format(Date()))
        if (accuracy != null) body.put("p_accuracy_m", accuracy.toDouble())
        if (speed != null) body.put("p_speed", speed.toDouble())
        return rpc(context, "destination_trip_location", body)
    }

    fun endDest(context: Context, tripId: String?, reason: String): JSONObject? {
        val body = JSONObject().put("p_reason", reason)
        if (tripId != null) body.put("p_trip_id", tripId)
        return rpc(context, "destination_trip_end", body)
    }

    private fun rpc(context: Context, name: String, body: JSONObject): JSONObject? {
        val wake = shortWake(context)
        return try {
            val token = ensureAccessToken(context) ?: return null
            val p = CommuteStore.prefs(context)
            val url = p.getString("supabase_url", null) ?: return null
            val anon = p.getString("anon_key", null) ?: return null
            val conn = (URL("$url/rest/v1/rpc/$name").openConnection() as HttpURLConnection)
            conn.requestMethod = "POST"
            conn.connectTimeout = 15_000
            conn.readTimeout = 15_000
            conn.doOutput = true
            conn.setRequestProperty("Content-Type", "application/json")
            conn.setRequestProperty("apikey", anon)
            conn.setRequestProperty("Authorization", "Bearer $token")
            OutputStreamWriter(conn.outputStream).use { it.write(body.toString()) }
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val text = stream?.bufferedReader()?.use(BufferedReader::readText).orEmpty()
            conn.disconnect()
            if (code !in 200..299) return null
            if (text.isBlank()) JSONObject() else JSONObject(text)
        } catch (_: Exception) {
            null
        } finally {
            wake?.let { if (it.isHeld) it.release() }
        }
    }

    private fun ensureAccessToken(context: Context): String? {
        val p = CommuteStore.prefs(context)
        val token = p.getString("access_token", null) ?: return null
        val expiresAt = p.getLong("expires_at", 0L)
        val now = System.currentTimeMillis() / 1000
        if (expiresAt == 0L || expiresAt - now > 30) return token
        if (CommuteStore.flutterOwnsRefresh(context)) return token
        return refresh(context) ?: token
    }

    private fun refresh(context: Context): String? {
        return try {
            val p = CommuteStore.prefs(context)
            val url = p.getString("supabase_url", null) ?: return null
            val anon = p.getString("anon_key", null) ?: return null
            val refresh = p.getString("refresh_token", null) ?: return null
            val conn = (URL("$url/auth/v1/token?grant_type=refresh_token").openConnection() as HttpURLConnection)
            conn.requestMethod = "POST"
            conn.connectTimeout = 15_000
            conn.readTimeout = 15_000
            conn.doOutput = true
            conn.setRequestProperty("Content-Type", "application/json")
            conn.setRequestProperty("apikey", anon)
            val payload = JSONObject().put("refresh_token", refresh).toString()
            OutputStreamWriter(conn.outputStream).use { it.write(payload) }
            val code = conn.responseCode
            val stream = if (code in 200..299) conn.inputStream else conn.errorStream
            val text = stream?.bufferedReader()?.use(BufferedReader::readText).orEmpty()
            conn.disconnect()
            if (code !in 200..299) return null
            val json = JSONObject(text)
            CommuteStore.applyTokenJson(context, json)
            json.optString("access_token").ifEmpty { null }
        } catch (_: Exception) {
            null
        }
    }

    private fun shortWake(context: Context): PowerManager.WakeLock? {
        val pm = context.getSystemService(PowerManager::class.java) ?: return null
        return pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "radarfamiliar:commute_http").apply {
            setReferenceCounted(false)
            acquire(8_000)
        }
    }
}
