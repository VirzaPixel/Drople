package com.drople.drople

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import androidx.core.app.NotificationCompat

/**
 * Foreground service khusus saat tunnel Wireless Debugging dari desktop
 * sedang aktif. Tujuannya memberi tahu Android (lewat status foreground,
 * wake lock, dan Wi-Fi lock) agar proses tidak dibekukan dan radio Wi-Fi
 * tidak dimatikan saat layar mati, sehingga koneksi ADB tidak terputus.
 */
class WirelessDebuggingKeepAliveService : Service() {
    companion object {
        const val ACTION_START = "com.drople.drople.WIRELESS_ADB_START"
        private const val CHANNEL_ID = "drople_wireless_adb"
        private const val NOTIFICATION_ID = 7102
        private const val LOCK_TAG = "drople:wireless-adb"

        @Volatile
        var isRunning: Boolean = false
            private set
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        isRunning = true
        createChannel()
        acquireLocks()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        try {
            startForeground(NOTIFICATION_ID, buildNotification())
        } catch (t: Throwable) {
            android.util.Log.w("DropleWirelessAdb", "startForeground gagal", t)
        }
        acquireLocks()
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        endSession()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        releaseLocks()
        isRunning = false
        super.onDestroy()
    }

    private fun endSession() {
        releaseLocks()
        try {
            stopForeground(true)
        } catch (t: Throwable) {
            android.util.Log.w("DropleWirelessAdb", "stopForeground gagal", t)
        }
        stopSelf()
    }

    private fun acquireLocks() {
        acquireWakeLock()
        acquireWifiLock()
    }

    private fun acquireWakeLock() {
        val lock = wakeLock ?: try {
            val powerManager = getSystemService(Context.POWER_SERVICE) as PowerManager
            powerManager.newWakeLock(
                PowerManager.PARTIAL_WAKE_LOCK,
                LOCK_TAG,
            ).apply {
                setReferenceCounted(false)
            }.also { wakeLock = it }
        } catch (t: Throwable) {
            android.util.Log.w("DropleWirelessAdb", "WakeLock tidak tersedia", t)
            return
        }
        try {
            if (!lock.isHeld) lock.acquire()
        } catch (t: Throwable) {
            android.util.Log.w("DropleWirelessAdb", "acquire WakeLock gagal", t)
        }
    }

    @Suppress("DEPRECATION")
    private fun acquireWifiLock() {
        val lock = wifiLock ?: try {
            val wifiManager =
                applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            wifiManager.createWifiLock(
                WifiManager.WIFI_MODE_FULL_HIGH_PERF,
                LOCK_TAG,
            ).apply {
                setReferenceCounted(false)
            }.also { wifiLock = it }
        } catch (t: Throwable) {
            android.util.Log.w("DropleWirelessAdb", "WifiLock tidak tersedia", t)
            return
        }
        try {
            if (!lock.isHeld) lock.acquire()
        } catch (t: Throwable) {
            android.util.Log.w("DropleWirelessAdb", "acquire WifiLock gagal", t)
        }
    }

    private fun releaseLocks() {
        try {
            wifiLock?.let { if (it.isHeld) it.release() }
        } catch (t: Throwable) {
            android.util.Log.w("DropleWirelessAdb", "release WifiLock gagal", t)
        } finally {
            wifiLock = null
        }
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (t: Throwable) {
            android.util.Log.w("DropleWirelessAdb", "release WakeLock gagal", t)
        } finally {
            wakeLock = null
        }
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(
            CHANNEL_ID,
            getString(R.string.wireless_adb_channel_name),
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = getString(R.string.wireless_adb_channel_description)
            setShowBadge(false)
            setSound(null, null)
        }
        manager.createNotificationChannel(channel)
    }

    private fun buildNotification(): Notification {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName)
        val pendingIntent = launchIntent?.let {
            PendingIntent.getActivity(
                this,
                0,
                it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
        return NotificationCompat.Builder(this, CHANNEL_ID)
            .setContentTitle(getString(R.string.wireless_adb_notification_title))
            .setContentText(getString(R.string.wireless_adb_notification_text))
            .setSmallIcon(android.R.drawable.stat_sys_data_bluetooth)
            .setOngoing(true)
            .setAutoCancel(false)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setContentIntent(pendingIntent)
            .build()
    }
}
