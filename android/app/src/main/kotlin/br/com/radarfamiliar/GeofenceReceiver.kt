package br.com.radarfamiliar

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import com.google.android.gms.location.Geofence
import com.google.android.gms.location.GeofencingEvent

/// Eventos de Casa/Trabalho. Fora da janela o servidor recusa e nada é enviado.
class GeofenceReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val event = GeofencingEvent.fromIntent(intent) ?: return
        if (event.hasError()) return
        val ids = event.triggeringGeofences?.map { it.requestId }.orEmpty()
        val transition = event.geofenceTransition
        Thread {
            handle(context.applicationContext, ids, transition)
        }.start()
    }

    private fun handle(context: Context, ids: List<String>, transition: Int) {
        if (ids.contains(GeofenceHelper.DEST) &&
            transition == Geofence.GEOFENCE_TRANSITION_ENTER
        ) {
            val tripId = CommuteStore.destTripId(context) ?: return
            CommuteHttp.endDest(context, tripId, "arrived")
            CommuteStore.clearDestTrip(context)
            GeofenceHelper.unregisterDest(context)
            if (CommuteStore.sessionId(context) == null) {
                CommuteLocationService.stop(context)
            }
            return
        }
        if (!CommuteStore.enabled(context)) return
        val home = ids.contains(GeofenceHelper.HOME)
        val work = ids.contains(GeofenceHelper.WORK)
        when (transition) {
            Geofence.GEOFENCE_TRANSITION_EXIT -> {
                val direction = when {
                    home -> "to_work"
                    work -> "to_home"
                    else -> return
                }
                val result = CommuteHttp.start(context, direction) ?: return
                if (result.optBoolean("started")) {
                    val sessionId = result.optString("session_id")
                    val expires = result.optString("expires_at")
                    CommuteStore.setSession(context, sessionId, expires)
                    CommuteLocationService.start(context)
                }
            }
            Geofence.GEOFENCE_TRANSITION_ENTER -> {
                val sessionId = CommuteStore.sessionId(context) ?: return
                val goingHome = home && !work
                val arrivingWork = work && !home
                val reason = when {
                    goingHome -> "returned"
                    arrivingWork -> "arrived"
                    else -> "arrived"
                }
                CommuteHttp.end(context, sessionId, reason)
                CommuteStore.setSession(context, null, null)
                CommuteLocationService.stop(context)
            }
        }
    }
}
