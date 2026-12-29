package br.com.radarfamiliar

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent

/// Cercas somem ao reiniciar ou atualizar o app.
class CommuteBootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action ?: return
        if (action != Intent.ACTION_BOOT_COMPLETED &&
            action != Intent.ACTION_MY_PACKAGE_REPLACED &&
            action != Intent.ACTION_LOCKED_BOOT_COMPLETED
        ) {
            return
        }
        if (!CommuteStore.enabled(context)) return
        GeofenceHelper.register(context.applicationContext)
        if (CommuteStore.sessionId(context) != null) {
            CommuteLocationService.start(context.applicationContext)
        }
    }
}
