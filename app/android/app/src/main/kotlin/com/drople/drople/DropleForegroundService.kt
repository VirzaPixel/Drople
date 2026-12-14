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
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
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
 * Siklus hidup:
 * - Tombol Home / aplikasi ke latar belakang: service tetap hidup dan
 *   menghormati batas sesi 30 menit.
 * - Kartu aplikasi di-swipe dari recent apps (task removed): sesi langsung
 *   berakhir (notifikasi dihapus, lock dilepas, service berhenti). Service
 *   memakai START_NOT_STICKY sehingga tidak dihidupkan lagi oleh sistem
 *   setelah penutupan ini.
 *
 * Catatan/limitasi: service TIDAK menginisialisasi ulang engine jaringan.
 * Engine Rust harus dihidupkan lagi oleh lapisan aplikasi (lihat
 * DropleNetwork) bila proses dimulai ulang.
 */
class DropleForegroundService : Service() {
    companion object {
        const val ACTION_START = "com.drople.drople.BACKGROUND_START"
        const val ACTION_STOP = "com.drople.drople.BACKGROUND_STOP"
        private const val CHANNEL_ID = "drople_p2p"
        private const val NOTIFICATION_ID = 7101
        private const val LOCK_TAG = "drople:background"
        private const val PREFS_NAME = "drople_background"
        private const val KEY_DEADLINE = "deadline_elapsed_ms"
        private const val SESSION_TIMEOUT_MS = 30 * 60 * 1000L

        /** True selama service aktif; dibaca lewat MethodChannel `isRunning`. */
        @Volatile
        var isRunning: Boolean = false
            private set

        /**
         * True setelah task dihapus dari recent apps. Menjadi guard agar sisa
         * callback Dart/lifecycle yang masih berjalan tidak menghidupkan lagi
         * service (dan notifikasinya) setelah penutupan.
         */
        @Volatile
        var taskRemovedByUser: Boolean = false
            private set

        /** Dipanggil MainActivity saat aplikasi dibuka lagi (proses baru). */
        fun notifyAppLaunched() {
            taskRemovedByUser = false
        }
    }

    private var wakeLock: PowerManager.WakeLock? = null
    private var wifiLock: WifiManager.WifiLock? = null
    private var multicastLock: WifiManager.MulticastLock? = null

    private val handler = Handler(Looper.getMainLooper())
    private val deadlineRunnable = Runnable { endSession() }
    private val deadlinePrefs by lazy {
        getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        isRunning = true
        createChannel()
        acquireLocks()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            endSession()
            return START_NOT_STICKY
        }

        // Task sudah dihapus dari recent apps: jangan pernah munculkan lagi
        // notifikasi/service, walau ada start sisa dari lapisan Dart.
        if (taskRemovedByUser) {
            android.util.Log.i("DropleFgs", "start diabaikan: task sudah dihapus")
            stopSelf()
            return START_NOT_STICKY
        }

        // Jaga service tetap di foreground. Intent bisa null bila sistem
        // mengirim ulang start command; tetap aman karena service berjalan.
        try {
            startForeground(NOTIFICATION_ID, buildNotification())
        } catch (t: Throwable) {
            // Mis. POST_NOTIFICATIONS ditolak / FGS dibatasi sistem. Jangan
            // sampai service crash; lock tetap dipegang selama proses hidup.
            android.util.Log.w("DropleFgs", "startForeground gagal", t)
        }

        // acquireLocks() idempoten dan scheduleDeadline() menghormati sisa
        // deadline tersimpan, sehingga panggilan start berulang tidak
        // memperpanjang sesi 30 menit.
        acquireLocks()
        scheduleDeadline()
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // Aplikasi di-swipe dari recent apps = tutup penuh: hapus notifikasi,
        // lepas lock, batalkan deadline, dan hentikan service seketika. Ini
        // berbeda dari tombol Home, yang tetap memakai sesi 30 menit.
        taskRemovedByUser = true
        endSession()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        handler.removeCallbacks(deadlineRunnable)
        releaseLocks()
        isRunning = false
        super.onDestroy()
    }

    /**
     * Menjadwalkan berhenti otomatis. Deadline disimpan dalam elapsedRealtime
     * sehingga start ulang dalam proses yang sama tetap menghormati sisa waktu
     * sesi, bukan memulai ulang 30 menit. Deadline baru hanya dibuat bila
     * belum ada (mis. sesi lama sudah berakhir), sehingga pemanggilan start
     * berulang tidak memperpanjang sesi.
     */
    private fun scheduleDeadline() {
        val now = SystemClock.elapsedRealtime()
        val stored = deadlinePrefs.getLong(KEY_DEADLINE, 0L)
        val deadline = if (stored == 0L) now + SESSION_TIMEOUT_MS else stored
        val remaining = deadline - now
        if (remaining <= 0L) {
            endSession()
            return
        }
        deadlinePrefs.edit().putLong(KEY_DEADLINE, deadline).apply()
        handler.removeCallbacks(deadlineRunnable)
        handler.postDelayed(deadlineRunnable, remaining)
    }

    private fun endSession() {
        handler.removeCallbacks(deadlineRunnable)
        try {
            deadlinePrefs.edit().remove(KEY_DEADLINE).apply()
        } catch (t: Throwable) {
            android.util.Log.w("DropleFgs", "hapus deadline gagal", t)
        }
        releaseLocks()
        try {
            stopForeground(true)
        } catch (t: Throwable) {
            android.util.Log.w("DropleFgs", "stopForeground gagal", t)
        }
        stopSelf()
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
            .setContentTitle(getString(R.string.background_notification_title))
            .setContentText(getString(R.string.background_notification_text))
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
