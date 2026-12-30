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
                    CommuteStore.clear(context)
                    if (CommuteStore.destTripId(context) == null) {
                        CommuteLocationService.stop(context)
                    }
                    result.success(null)
                }
                "isTripActive" -> result.success(CommuteLocationService.isRunning(context))
                "isDestTripActive" -> result.success(CommuteStore.destTripId(context) != null)
                "startDestTrip" -> {
                    val tripId = call.argument<String>("tripId") ?: ""
                    if (tripId.isBlank()) {
                        result.error("dest", "Viagem ausente.", null)
                        return
                    }
                    CommuteStore.saveDestTrip(
                        context,
                        tripId,
                        (call.argument<Number>("lat") ?: 0).toDouble(),
                        (call.argument<Number>("lng") ?: 0).toDouble(),
                        (call.argument<Number>("radiusM") ?: 200).toFloat(),
                        call.argument<String>("label") ?: "",
                        call.argument<String>("expiresAt") ?: "",
                    )
                    GeofenceHelper.registerDest(context)
                    CommuteLocationService.start(context)
                    result.success(null)
                }
                "stopDestTrip" -> {
                    val endServer = call.argument<Boolean>("endOnServer") != false
                    Thread {
                        val destId = CommuteStore.destTripId(context)
                        if (endServer && destId != null) {
                            CommuteHttp.endDest(context, destId, "manual_stop")
                        }
                        CommuteStore.clearDestTrip(context)
                        GeofenceHelper.unregisterDest(context)
                        if (CommuteStore.sessionId(context) == null) {
                            CommuteLocationService.stop(context)
                        }
                    }.start()
                    result.success(null)
                }
                "stopTrip" -> {
                    Thread {
                        val destId = CommuteStore.destTripId(context)
                        if (destId != null) {
                            CommuteHttp.endDest(context, destId, "manual_stop")
                            CommuteStore.clearDestTrip(context)
                            GeofenceHelper.unregisterDest(context)
                        }
                        val session = CommuteStore.sessionId(context)
                        if (session != null) {
                            CommuteHttp.end(context, session, "manual_stop")
                            CommuteStore.setSession(context, null, null)
                        }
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
