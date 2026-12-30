package br.com.radarfamiliar

import android.annotation.SuppressLint
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import com.google.android.gms.location.Geofence
import com.google.android.gms.location.GeofencingClient
import com.google.android.gms.location.GeofencingRequest
import com.google.android.gms.location.LocationServices

object GeofenceHelper {
    const val HOME = "pino.home"
    const val WORK = "pino.work"
    const val DEST = "pino.dest"
    const val ACTION = "br.com.radarfamiliar.ACTION_GEOFENCE"
    const val DEST_ACTION = "br.com.radarfamiliar.ACTION_DEST_GEOFENCE"

    fun pending(context: Context): PendingIntent {
        val intent = Intent(context, GeofenceReceiver::class.java).setAction(ACTION)
        return PendingIntent.getBroadcast(
            context,
            77,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
        )
    }

    @SuppressLint("MissingPermission")
    fun register(context: Context) {
        val p = CommuteStore.prefs(context)
        if (!CommuteStore.enabled(context)) return
        val home = fence(
            HOME,
            p.getFloat("home_lat", 0f).toDouble(),
            p.getFloat("home_lng", 0f).toDouble(),
            p.getFloat("home_radius", 200f),
        )
        val work = fence(
            WORK,
            p.getFloat("work_lat", 0f).toDouble(),
            p.getFloat("work_lng", 0f).toDouble(),
            p.getFloat("work_radius", 200f),
        )
        val request = GeofencingRequest.Builder()
            .setInitialTrigger(GeofencingRequest.INITIAL_TRIGGER_ENTER)
            .addGeofences(listOf(home, work))
            .build()
        client(context).addGeofences(request, pending(context))
    }

    fun unregister(context: Context) {
        client(context).removeGeofences(pending(context))
    }

    fun destPending(context: Context): PendingIntent {
        val intent = Intent(context, GeofenceReceiver::class.java).setAction(DEST_ACTION)
        return PendingIntent.getBroadcast(
            context,
            78,
            intent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
        )
    }

    @SuppressLint("MissingPermission")
    fun registerDest(context: Context) {
        val p = CommuteStore.prefs(context)
        val id = CommuteStore.destTripId(context) ?: return
        if (id.isBlank()) return
        val dest = fence(
            DEST,
            p.getFloat("dest_lat", 0f).toDouble(),
            p.getFloat("dest_lng", 0f).toDouble(),
            p.getFloat("dest_radius", 200f),
        )
        val request = GeofencingRequest.Builder()
            .setInitialTrigger(GeofencingRequest.INITIAL_TRIGGER_ENTER)
            .addGeofences(listOf(dest))
            .build()
        client(context).addGeofences(request, destPending(context))
    }

    fun unregisterDest(context: Context) {
        client(context).removeGeofences(destPending(context))
    }

    private fun client(context: Context): GeofencingClient =
        LocationServices.getGeofencingClient(context.applicationContext)

    private fun fence(id: String, lat: Double, lng: Double, radius: Float): Geofence =
        Geofence.Builder()
            .setRequestId(id)
            .setCircularRegion(lat, lng, radius.coerceAtLeast(100f))
            .setExpirationDuration(Geofence.NEVER_EXPIRE)
            .setTransitionTypes(Geofence.GEOFENCE_TRANSITION_ENTER or Geofence.GEOFENCE_TRANSITION_EXIT)
            .build()
}
