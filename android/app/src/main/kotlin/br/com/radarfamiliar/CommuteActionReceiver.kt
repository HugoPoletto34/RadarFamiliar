package br.com.radarfamiliar

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class CommuteActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_STOP) return
        Thread {
            val app = context.applicationContext
            val destId = CommuteStore.destTripId(app)
            if (destId != null) {
                CommuteHttp.endDest(app, destId, "manual_stop")
                CommuteStore.clearDestTrip(app)
                GeofenceHelper.unregisterDest(app)
            }
            val session = CommuteStore.sessionId(app)
            if (session != null) {
                CommuteHttp.end(app, session, "manual_stop")
                CommuteStore.setSession(app, null, null)
            }
            CommuteLocationService.stop(app)
        }.start()
    }

    companion object {
        const val ACTION_STOP = "br.com.radarfamiliar.STOP_COMMUTE"
    }
}
