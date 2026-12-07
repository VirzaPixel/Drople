package com.drople.drople

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.util.Log
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val backgroundChannel = "com.drople.drople/background"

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
