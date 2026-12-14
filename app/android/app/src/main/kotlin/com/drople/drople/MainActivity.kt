package com.drople.drople

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val backgroundChannel = "com.drople.drople/background"
    private val adbChannel = "com.drople.drople/adb"

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Aplikasi dibuka lagi (mis. setelah di-swipe dari recent apps): izinkan
        // foreground service dimulai kembali. Penutupan task sendiri ditangani
        // DropleForegroundService.onTaskRemoved().
        DropleForegroundService.notifyAppLaunched()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, backgroundChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> result.success(startBackgroundService())
                    "stop" -> {
                        stopBackgroundService()
                        result.success(true)
                    }
                    "isRunning" -> result.success(DropleForegroundService.isRunning)
                    else -> result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, adbChannel)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "detectWifiPort" -> result.success(detectWifiPort())
                    "openWirelessDebuggingSettings" ->
                        result.success(openWirelessDebuggingSettings())
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Membaca port Wireless Debugging (Android 11+) dari Settings.Global.
     * Tidak memakai adb shell/root. Bila kunci tidak tersedia, port = 0.
     */
    private fun detectWifiPort(): Map<String, Any> {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            return mapOf("enabled" to false, "port" to 0, "source" to "unsupported")
        }
        return try {
            var wifiEnabled = 0
            var adbEnabled = 0
            var port = 0
            try {
                wifiEnabled =
                    Settings.Global.getInt(contentResolver, "adb_wifi_enabled", 0)
            } catch (_: Throwable) {}
            try {
                adbEnabled = Settings.Global.getInt(contentResolver, "adb_enabled", 0)
            } catch (_: Throwable) {}
            try {
                port = Settings.Global.getInt(contentResolver, "adb_wifi_port", 0)
            } catch (_: Throwable) {}
            if (port < 1 || port > 65535) port = 0
            val source = when {
                port > 0 -> "wireless"
                adbEnabled == 1 -> "usb"
                wifiEnabled == 1 -> "wireless-disabled"
                else -> "none"
            }
            mapOf("enabled" to (port > 0), "port" to port, "source" to source)
        } catch (t: Throwable) {
            Log.w(TAG, "detectWifiPort gagal", t)
            mapOf("enabled" to false, "port" to 0, "source" to "error")
        }
    }

    /**
     * Membuka pengaturan Wireless Debugging. Beberapa OEM punya action khusus;
     * bila tidak tersedia, jatuh ke halaman Developer options.
     */
    private fun openWirelessDebuggingSettings(): Boolean {
        val actions = listOf(
            "android.settings.WIRELESS_DEBUGGING_SETTINGS",
            Settings.ACTION_APPLICATION_DEVELOPMENT_SETTINGS,
        )
        for (action in actions) {
            try {
                val intent = Intent(action).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(intent)
                return true
            } catch (_: Throwable) {}
        }
        return false
    }

    private fun startBackgroundService(): Boolean {
        requestNotificationPermission()
        return try {
            val intent = Intent(this, DropleForegroundService::class.java).apply {
                action = DropleForegroundService.ACTION_START
            }
            ContextCompat.startForegroundService(this, intent)
            true
        } catch (t: Throwable) {
            // Mis. ForegroundServiceStartNotAllowedException saat app di
            // background, atau izin FGS tidak tersedia.
            Log.w(TAG, "Gagal memulai foreground service", t)
            false
        }
    }

    private fun stopBackgroundService() {
        try {
            val intent = Intent(this, DropleForegroundService::class.java).apply {
                action = DropleForegroundService.ACTION_STOP
            }
            ContextCompat.startForegroundService(this, intent)
        } catch (t: Throwable) {
            Log.w(TAG, "ACTION_STOP gagal, fallback stopService", t)
            try {
                stopService(Intent(this, DropleForegroundService::class.java))
            } catch (inner: Throwable) {
                Log.w(TAG, "stopService gagal", inner)
            }
        }
    }

    private fun requestNotificationPermission() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) return
        if (ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS,
            ) != PackageManager.PERMISSION_GRANTED
        ) {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                NOTIFICATION_PERMISSION_REQUEST,
            )
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == NOTIFICATION_PERMISSION_REQUEST) {
            val granted = grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED
            // Service tetap berjalan tanpa izin; hanya notifikasinya yang
            // disembunyikan sistem (Android 13+).
            Log.i(TAG, "Izin POST_NOTIFICATIONS granted=$granted")
        }
    }

    companion object {
        private const val TAG = "DropleBackground"
        private const val NOTIFICATION_PERMISSION_REQUEST = 7102
    }
}
