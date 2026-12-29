package br.com.radarfamiliar

import android.Manifest
import android.content.pm.PackageManager
import android.os.Build
import com.google.firebase.messaging.RemoteMessage
import io.flutter.plugins.firebase.messaging.FlutterFirebaseMessagingService

/// Push de alta prioridade do assistente: inicia o serviço da viagem no Android.
class PinoFirebaseMessagingService : FlutterFirebaseMessagingService() {
    override fun onMessageReceived(message: RemoteMessage) {
        val data = message.data
        if (data["type"] == "destination_trip_device") {
            startDestFromPush(data)
        }
        super.onMessageReceived(message)
    }

    private fun startDestFromPush(data: Map<String, String>) {
        if (!hasBackgroundLocation()) return
        val tripId = data["trip_id"].orEmpty()
        if (tripId.isBlank()) return
        val lat = data["dest_lat"]?.toDoubleOrNull() ?: return
        val lng = data["dest_lng"]?.toDoubleOrNull() ?: return
        val radius = data["dest_radius_m"]?.toFloatOrNull() ?: 200f
        CommuteStore.saveDestTrip(
            this,
            tripId,
            lat,
            lng,
            radius,
            data["dest_label"].orEmpty(),
            data["expires_at"].orEmpty(),
        )
        GeofenceHelper.registerDest(this)
        CommuteLocationService.start(this)
    }

    private fun hasBackgroundLocation(): Boolean {
        val fine = checkSelfPermission(Manifest.permission.ACCESS_FINE_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
        if (!fine) return false
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return true
        return checkSelfPermission(Manifest.permission.ACCESS_BACKGROUND_LOCATION) ==
            PackageManager.PERMISSION_GRANTED
    }
}
