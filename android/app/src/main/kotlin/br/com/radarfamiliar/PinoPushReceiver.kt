package br.com.radarfamiliar

import android.Manifest
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build

/// Push de alta prioridade do assistente: inicia o serviço da viagem no Android.
/// Não estende o FirebaseMessagingService do plugin (o classpath do app não
/// expõe essa superclasse); usa o mesmo broadcast C2DM que o FlutterFire.
class PinoPushReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.getStringExtra("type") != "destination_trip_device") return
        val app = context.applicationContext
        if (!hasBackgroundLocation(app)) return
        val tripId = extra(intent, "trip_id")
        if (tripId.isBlank()) return
        val lat = extra(intent, "dest_lat").toDoubleOrNull() ?: return
        val lng = extra(intent, "dest_lng").toDoubleOrNull() ?: return
        val radius = extra(intent, "dest_radius_m").toFloatOrNull() ?: 200f
        CommuteStore.saveDestTrip(
            app,
            tripId,
            lat,
            lng,
            radius,
            extra(intent, "dest_label"),
            extra(intent, "expires_at"),
            fromAssistant = true,
        )
        GeofenceHelper.registerDest(app)
        CommuteLocationService.start(app)
    }

    private fun extra(intent: Intent, key: String): String {
        val value = intent.getStringExtra(key) ?: return ""
        return value.trim().trim('"')
    }

    private fun hasBackgroundLocation(context: Context): Boolean {
        val fine = context.checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
        if (!fine) return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return true
        return context.checkSelfPermission(Manifest.permission.ACCESS_BACKGROUND_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
    }
}
