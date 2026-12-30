package br.com.radarfamiliar

import android.annotation.SuppressLint
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import android.os.Looper
import com.google.android.gms.location.FusedLocationProviderClient
import com.google.android.gms.location.LocationCallback
import com.google.android.gms.location.LocationRequest
import com.google.android.gms.location.LocationResult
import com.google.android.gms.location.LocationServices
import com.google.android.gms.location.Priority

/// Serviço do trajeto: independente da tela, GPS adaptativo, notificação com Parar.
class CommuteLocationService : Service() {
    private lateinit var fused: FusedLocationProviderClient
    private var lastSentAt = 0L
    private var lastHeartbeat = 0L

    private val callback = object : LocationCallback() {
        override fun onLocationResult(result: LocationResult) {
            val loc = result.lastLocation ?: return
            val destId = CommuteStore.destTripId(this@CommuteLocationService)
            val sessionId = CommuteStore.sessionId(this@CommuteLocationService)
            if (destId == null && sessionId == null) {
                stopSelf()
                return
            }
            val now = System.currentTimeMillis()
            val speed = loc.speed
            val minInterval = when {
                destId != null -> 20_000L
                speed < 0.8f -> 90_000L
                speed < 3f -> 45_000L
                else -> 30_000L
            }
            val moved = lastSentAt == 0L || now - lastSentAt >= minInterval
            val heartbeat = now - lastHeartbeat >= 240_000L
            if (!moved && !heartbeat) return
            lastSentAt = now
            lastHeartbeat = now
            Thread {
                val json = if (destId != null) {
                    CommuteHttp.sendDestLocation(
                        this@CommuteLocationService,
                        destId,
                        loc.latitude,
                        loc.longitude,
                        loc.accuracy,
                        loc.speed,
                    )
                } else {
                    CommuteHttp.sendLocation(
                        this@CommuteLocationService,
                        sessionId!!,
                        loc.latitude,
                        loc.longitude,
                        loc.accuracy,
                        loc.speed,
                    )
                }
                if (json?.optBoolean("stop") == true) {
                    if (destId != null) {
                        CommuteStore.clearDestTrip(this@CommuteLocationService)
                        GeofenceHelper.unregisterDest(this@CommuteLocationService)
                    } else {
                        CommuteStore.setSession(this@CommuteLocationService, null, null)
                    }
                    if (CommuteStore.destTripId(this@CommuteLocationService) == null &&
                        CommuteStore.sessionId(this@CommuteLocationService) == null
                    ) {
                        stopSelf()
                    }
                }
            }.start()
        }
    }

    override fun onCreate() {
        super.onCreate()
        fused = LocationServices.getFusedLocationProviderClient(this)
        createChannel()
        promote()
        startUpdates()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        promote()
        return START_STICKY
    }

    override fun onDestroy() {
        fused.removeLocationUpdates(callback)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(Service.STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        super.onDestroy()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun promote() {
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIF_ID, notification, ServiceInfo.FOREGROUND_SERVICE_TYPE_LOCATION)
        } else {
            startForeground(NOTIF_ID, notification)
        }
    }

    @SuppressLint("MissingPermission")
    private fun startUpdates() {
        val request = LocationRequest.Builder(Priority.PRIORITY_BALANCED_POWER_ACCURACY, 30_000L)
            .setMinUpdateIntervalMillis(20_000L)
            .setMinUpdateDistanceMeters(150f)
            .build()
        fused.requestLocationUpdates(request, callback, Looper.getMainLooper())
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(NotificationManager::class.java) ?: return
        val commute = NotificationChannel(
            CHANNEL,
            "Trajeto automático",
            NotificationManager.IMPORTANCE_LOW,
        )
        commute.description = "Aparece enquanto o Pino compartilha o trajeto para o trabalho."
        manager.createNotificationChannel(commute)
        val dest = NotificationChannel(
            DEST_CHANNEL,
            "Compartilhar até chegar",
            NotificationManager.IMPORTANCE_DEFAULT,
        )
        dest.description = "Aparece enquanto o Pino compartilha a viagem até o destino."
        manager.createNotificationChannel(dest)
    }

    private fun buildNotification(): Notification {
        val dest = CommuteStore.destTripId(this) != null
        val channel = if (dest) DEST_CHANNEL else CHANNEL
        val open = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stop = PendingIntent.getBroadcast(
            this,
            1,
            Intent(this, CommuteActionReceiver::class.java).setAction(CommuteActionReceiver.ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, channel)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        val destLabel = CommuteStore.destLabel(this)
        val title = when {
            dest && CommuteStore.destFromAssistant(this) ->
                "Viagem iniciada pelo assistente"
            dest -> "Compartilhar até chegar"
            else -> "Trajeto automático"
        }
        val text = if (dest) {
            if (destLabel.isNullOrBlank()) {
                "Sua posição está sendo compartilhada até o destino."
            } else {
                "Indo para $destLabel"
            }
        } else {
            "Sua posição está sendo compartilhada no trajeto."
        }
        return builder
            .setSmallIcon(R.drawable.ic_stat_radar)
            .setContentTitle(title)
            .setContentText(text)
            .setOngoing(true)
            .setColor(0xFF0F4C5C.toInt())
            .setContentIntent(open)
            .addAction(0, "Parar", stop)
            .build()
    }

    companion object {
        const val CHANNEL = "pino_commute"
        const val DEST_CHANNEL = "pino_dest_trip"
        const val NOTIF_ID = 41416

        fun start(context: Context) {
            val intent = Intent(context, CommuteLocationService::class.java)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, CommuteLocationService::class.java))
        }

        fun isRunning(context: Context): Boolean {
            return CommuteStore.sessionId(context) != null ||
                CommuteStore.destTripId(context) != null
        }
    }
}
