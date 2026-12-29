package br.com.radarfamiliar

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.os.Build
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class CommuteChannel(
    private val context: Context,
) : MethodChannel.MethodCallHandler {
    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "syncSession" -> {
                    CommuteStore.saveSession(
                        context,
                        call.argument<String>("supabaseUrl") ?: "",
                        call.argument<String>("anonKey") ?: "",
                        call.argument<String>("accessToken") ?: "",
                        call.argument<String>("refreshToken") ?: "",
                        (call.argument<Number>("expiresAt") ?: 0).toLong(),
                    )
                    result.success(null)
                }
                "registerGeofences" -> {
                    val home = call.argument<Map<String, Any>>("home")
                    val work = call.argument<Map<String, Any>>("work")
                    if (home == null || work == null) {
                        result.error("commute", "Lugares ausentes.", null)
                        return
                    }
                    CommuteStore.savePlaces(
                        context,
                        call.argument<String>("deviceId") ?: "",
                        (home["lat"] as Number).toDouble(),
                        (home["lng"] as Number).toDouble(),
                        (home["radiusM"] as Number).toFloat(),
                        (work["lat"] as Number).toDouble(),
                        (work["lng"] as Number).toDouble(),
                        (work["radiusM"] as Number).toFloat(),
                    )
                    GeofenceHelper.register(context)
                    result.success(null)
                }
                "clear" -> {
                    GeofenceHelper.unregister(context)
                    CommuteLocationService.stop(context)
                    CommuteStore.clear(context)
                    result.success(null)
                }
                "isTripActive" -> result.success(CommuteLocationService.isRunning(context))
                "stopTrip" -> {
                    val session = CommuteStore.sessionId(context)
                    Thread {
                        CommuteHttp.end(context, session, "manual_stop")
                        CommuteStore.setSession(context, null, null)
                        CommuteLocationService.stop(context)
                    }.start()
                    result.success(null)
                }
                "manufacturer" -> result.success(Build.MANUFACTURER)
                "requestBackgroundLocation" -> {
                    val granted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        context.checkSelfPermission(Manifest.permission.ACCESS_BACKGROUND_LOCATION) ==
                            PackageManager.PERMISSION_GRANTED
                    } else {
                        true
                    }
                    result.success(if (granted) "always" else "denied")
                }
                "flutterForeground" -> {
                    CommuteStore.flutterForeground(
                        context,
                        call.argument<Boolean>("active") == true,
                    )
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        } catch (e: Exception) {
            result.error("commute", e.message ?: "Falha no trajeto automático.", null)
        }
    }

    companion object {
        const val NAME = "br.com.radarfamiliar/commute"
    }
}
