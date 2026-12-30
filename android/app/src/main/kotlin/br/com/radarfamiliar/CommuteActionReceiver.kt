package br.com.radarfamiliar

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

class CommuteActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != ACTION_STOP) return
        Thread {
            val app = context.applicationContext
            CommuteHttp.end(app, CommuteStore.sessionId(app), "manual_stop")
            CommuteStore.setSession(app, null, null)
            CommuteLocationService.stop(app)
        }.start()
    }

    companion object {
        const val ACTION_STOP = "br.com.radarfamiliar.STOP_COMMUTE"
    }
}
