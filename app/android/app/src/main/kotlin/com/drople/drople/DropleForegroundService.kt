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
 * Foreground service ringan yang menjaga proses Drople tetap hidup saat
 * aplikasi berada di latar belakang, sehingga thread P2P di Rust tetap
 * berjalan dan transfer file tidak terputus.
 *
 * Service ini memegang:
 * - PARTIAL_WAKE_LOCK: CPU tetap bangun saat layar mati.
 * - Wi-Fi lock (WIFI_MODE_FULL_HIGH_PERF): radio Wi-Fi tetap aktif.
 * - MulticastLock: mDNS/service discovery tetap menerima paket multicast.
 *
 * Catatan/limitasi: service TIDAK menginisialisasi ulang engine jaringan.
 * Setelah proses di-kill oleh sistem, START_STICKY hanya memulihkan
 * service + lock + notifikasi; engine Rust harus dihidupkan lagi oleh
 * lapisan aplikasi (lihat DropleNetwork).
 */
class DropleForegroundService : Service() {
    companion object {
        const val ACTION_START = "com.drople.drople.BACKGROUND_START"
        const val ACTION_STOP = "com.drople.drople.BACKGROUND_STOP"
        private const val CHANNEL_ID = "drople_p2p"
        private const val NOTIFICATION_ID = 7101
        private const val LOCK_TAG = "drople:background"

        /** True selama service aktif; dibaca lewat MethodChannel `isRunning`. */
        @Volatile
        var isRunning: Boolean = false
            private set
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        isRunning = true
        createChannel()
        acquireLocks()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            releaseLocks()
            stopForeground(true)
            stopSelf()
            return START_NOT_STICKY
        }

        // Jaga service tetap di foreground. Dipanggil juga saat restart
        // START_STICKY (intent == null) agar notifikasi kembali muncul.
        try {
            startForeground(NOTIFICATION_ID, buildNotification())
        } catch (t: Throwable) {
            // Mis. POST_NOTIFICATIONS ditolak / FGS dibatasi sistem. Jangan
            // sampai service crash; lock tetap dipegang selama proses hidup.
            android.util.Log.w("DropleFgs", "startForeground gagal", t)
        }

        // Idempoten: acquireLocks() tidak menambah referensi bila sudah dipegang.
        acquireLocks()
        return START_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Jangan hentikan transfer saat kartu aplikasi dihapus dari recent apps.
        // Pastikan notifikasi tetap tampil agar service tidak dianggap yatim.
        try {
            startForeground(NOTIFICATION_ID, buildNotification())
        } catch (t: Throwable) {
            android.util.Log.w("DropleFgs", "re-post notifikasi gagal", t)
        }
        acquireLocks()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        releaseLocks()
        isRunning = false
        super.onDestroy()
    }

    private fun acquireLocks() {
        acquireWakeLock()
        acquireWifiLock()
        acquireMulticastLock()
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
            android.util.Log.w("DropleFgs", "WakeLock tidak tersedia", t)
            return
        }
        try {
            if (!lock.isHeld) lock.acquire()
        } catch (t: Throwable) {
            android.util.Log.w("DropleFgs", "acquire WakeLock gagal", t)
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
            android.util.Log.w("DropleFgs", "WifiLock tidak tersedia", t)
            return
        }
        try {
            if (!lock.isHeld) lock.acquire()
        } catch (t: Throwable) {
            android.util.Log.w("DropleFgs", "acquire WifiLock gagal", t)
        }
    }

    private fun acquireMulticastLock() {
        val lock = multicastLock ?: try {
            val wifiManager =
                applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            wifiManager.createMulticastLock(LOCK_TAG).apply {
                setReferenceCounted(false)
            }.also { multicastLock = it }
        } catch (t: Throwable) {
            android.util.Log.w("DropleFgs", "MulticastLock tidak tersedia", t)
            return
        }
        try {
            if (!lock.isHeld) lock.acquire()
        } catch (t: Throwable) {
            android.util.Log.w("DropleFgs", "acquire MulticastLock gagal", t)
        }
    }

    private fun releaseLocks() {
        try {
            multicastLock?.let { if (it.isHeld) it.release() }
        } catch (t: Throwable) {
            android.util.Log.w("DropleFgs", "release MulticastLock gagal", t)
        } finally {
            multicastLock = null
        }
        try {
            wifiLock?.let { if (it.isHeld) it.release() }
        } catch (t: Throwable) {
            android.util.Log.w("DropleFgs", "release WifiLock gagal", t)
        } finally {
            wifiLock = null
        }
        try {
            wakeLock?.let { if (it.isHeld) it.release() }
        } catch (t: Throwable) {
            android.util.Log.w("DropleFgs", "release WakeLock gagal", t)
        } finally {
            wakeLock = null
        }
    }

    private fun createChannel() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channel = NotificationChannel(
            CHANNEL_ID,
            getString(R.string.background_channel_name),
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = getString(R.string.background_channel_description)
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
            .setContentTitle("Drople transfer aktif")
            .setContentText("Transfer file tetap berjalan di latar belakang")
            .setSmallIcon(android.R.drawable.stat_sys_download)
            .setOngoing(true)
            .setAutoCancel(false)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setContentIntent(pendingIntent)
            .build()
    }
}
