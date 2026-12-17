package com.drople.drople

import android.Manifest
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.nsd.NsdManager
import android.net.nsd.NsdServiceInfo
import android.os.Build
import android.os.Bundle
import android.os.SystemClock
import android.provider.Settings
import android.util.Log
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket

class MainActivity : FlutterActivity() {
    private val backgroundChannel = "com.drople.drople/background"
    private val adbChannel = "com.drople.drople/adb"

    @Volatile private var nsdPort = 0
    @Volatile private var propPort = 0
    @Volatile private var propCheckedAt = 0L
    @Volatile private var propChecking = false
    private var discoveryListener: NsdManager.DiscoveryListener? = null
    private val resolvedPorts = java.util.concurrent.ConcurrentHashMap<String, Int>()
    private val resolvingServices =
        java.util.Collections.synchronizedSet(mutableSetOf<String>())

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Aplikasi dibuka lagi (mis. setelah di-swipe dari recent apps): izinkan
        // foreground service dimulai kembali. Penutupan task sendiri ditangani
        // DropleForegroundService.onTaskRemoved().
        DropleForegroundService.notifyAppLaunched()
        // Mulai discovery mDNS lebih awal (bukan saat halaman Wireless
        // dibuka) supaya port sudah ter-cache begitu pengguna membukanya.
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            ensureAdbDiscovery()
        }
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
                    "setWirelessKeepAlive" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        result.success(setWirelessKeepAlive(enabled))
                    }
                    else -> result.notImplemented()
                }
            }
    }

    /**
     * Membaca port Wireless Debugging. Sumber utama Settings.Global
     * (`adb_wifi_port`), lalu fallback ke mDNS `_adb-tls-connect._tcp` yang
     * dipakai adbd untuk mengiklankan port Wireless Debugging. mDNS penting
     * karena sebagian perangkat/OEM tidak mengekspos kunci Settings tersebut.
     * Tidak memakai adb shell/root.
     */
    @Suppress("DEPRECATION")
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
            val settingPort = readSettingPort()
            // Port mDNS sudah diverifikasi lewat koneksi loopback, jadi
            // prioritaskan di atas nilai Settings yang bisa saja basi.
            val mdnsPort = detectPortFromNsd()
            val adbPropPort = if (mdnsPort == 0 && settingPort == 0) {
                detectPortFromProp()
            } else {
                0
            }
            port = when {
                mdnsPort > 0 -> mdnsPort
                settingPort > 0 -> settingPort
                else -> adbPropPort
            }
            var source = when {
                mdnsPort > 0 -> "mdns"
                settingPort > 0 -> "wireless"
                adbPropPort > 0 -> "prop"
                else -> "none"
            }
            val enabled = port > 0
            if (!enabled) {
                source = when {
                    adbEnabled == 1 -> "usb"
                    wifiEnabled == 1 -> "wireless-disabled"
                    else -> "none"
                }
            }
            mapOf("enabled" to enabled, "port" to port, "source" to source)
        } catch (t: Throwable) {
            Log.w(TAG, "detectWifiPort gagal", t)
            mapOf("enabled" to false, "port" to 0, "source" to "error")
        }
    }

    private fun readSettingPort(): Int {
        var port = 0
        try {
            port = Settings.Global.getInt(contentResolver, "adb_wifi_port", 0)
        } catch (_: Throwable) {
            try {
                port = Settings.Global.getString(contentResolver, "adb_wifi_port")
                    ?.trim()?.toIntOrNull() ?: 0
            } catch (_: Throwable) {}
        }
        return if (port in 1..65535) port else 0
    }

    /**
     * Discovery mDNS berjalan terus selama activity hidup; hasil resolve
     * di-cache. Pemanggilan berikutnya cukup membaca cache sehingga channel
     * Flutter tetap cepat (tidak menunggu timeout mDNS).
     */
    @Suppress("DEPRECATION")
    private fun detectPortFromNsd(): Int {
        ensureAdbDiscovery()
        return nsdPort
    }

    @Suppress("DEPRECATION")
    private fun ensureAdbDiscovery() {
        if (discoveryListener != null) return
        val manager = getSystemService(Context.NSD_SERVICE) as? NsdManager ?: return
        val listener = object : NsdManager.DiscoveryListener {
            override fun onDiscoveryStarted(serviceType: String) {}

            override fun onServiceFound(serviceInfo: NsdServiceInfo) {
                resolveAdbService(manager, serviceInfo)
            }

            override fun onServiceLost(serviceInfo: NsdServiceInfo) {
                val lost = resolvedPorts.remove(serviceInfo.serviceName)
                if (lost != null && lost == nsdPort) {
                    nsdPort = resolvedPorts.values.maxOrNull() ?: 0
                }
            }

            override fun onDiscoveryStopped(serviceType: String) {
                discoveryListener = null
            }

            override fun onStartDiscoveryFailed(serviceType: String, errorCode: Int) {
                Log.w(TAG, "mDNS discovery gagal: $errorCode")
                discoveryListener = null
                try {
                    manager.stopServiceDiscovery(this)
                } catch (_: Throwable) {}
            }

            override fun onStopDiscoveryFailed(serviceType: String, errorCode: Int) {
                discoveryListener = null
            }
        }
        discoveryListener = listener
        try {
            manager.discoverServices(
                "_adb-tls-connect._tcp",
                NsdManager.PROTOCOL_DNS_SD,
                listener,
            )
        } catch (t: Throwable) {
            discoveryListener = null
            Log.w(TAG, "tidak bisa memulai mDNS discovery", t)
        }
    }

    @Suppress("DEPRECATION")
    private fun resolveAdbService(manager: NsdManager, serviceInfo: NsdServiceInfo) {
        val key = serviceInfo.serviceName ?: return
        if (!resolvingServices.add(key)) return
        try {
            manager.resolveService(serviceInfo, object : NsdManager.ResolveListener {
                override fun onResolveFailed(info: NsdServiceInfo, errorCode: Int) {
                    resolvingServices.remove(key)
                }

                override fun onServiceResolved(info: NsdServiceInfo) {
                    resolvingServices.remove(key)
                    val port = info.port
                    if (port !in 1..65535) return
                    // Utamakan layanan yang alamat host-nya memang alamat
                    // perangkat ini: tidak perlu verifikasi tambahan dan
                    // tidak membuang port sah hanya karena OEM membatasi
                    // koneksi loopback ke adbd.
                    if (isLocalHost(info.host)) {
                        acceptPort(key, port)
                        return
                    }
                    // Fallback: bila host tidak dikenali, cek apakah port
                    // benar-benar listen di loopback perangkat ini.
                    Thread {
                        if (canConnectLoopback(port)) acceptPort(key, port)
                    }.start()
                }
            })
        } catch (t: Throwable) {
            resolvingServices.remove(key)
            Log.w(TAG, "resolve mDNS gagal", t)
        }
    }

    /**
     * Fallback terakhir: sebagian perangkat menyimpan port adbd di properti
     * sistem. getprop dijalankan di thread terpisah dan port hanya diterima
     * bila benar-benar listen di loopback, supaya nilai basi tidak dipakai.
     */
    private fun detectPortFromProp(): Int {
        val now = SystemClock.elapsedRealtime()
        if (now - propCheckedAt > 3_000L && !propChecking) {
            propChecking = true
            Thread {
                val found = readPropPort()
                if (found > 0) propPort = found
                propCheckedAt = SystemClock.elapsedRealtime()
                propChecking = false
            }.start()
        }
        return propPort
    }

    private fun readPropPort(): Int {
        val keys = listOf(
            "service.adb.tcp.port",
            "persist.adb.tcp.port",
            "vendor.adb.tcp.port",
        )
        for (key in keys) {
            val process = try {
                ProcessBuilder("getprop", key).redirectErrorStream(true).start()
            } catch (_: Throwable) {
                continue
            }
            try {
                val output = process.inputStream.bufferedReader().readText().trim()
                process.waitFor()
                val port = output.toIntOrNull() ?: 0
                if (port in 1..65535 && canConnectLoopback(port)) return port
            } catch (_: Throwable) {
            } finally {
                try {
                    process.destroy()
                } catch (_: Throwable) {}
            }
        }
        return 0
    }

    private fun canConnectLoopback(port: Int): Boolean {
        return try {
            Socket().use { socket ->
                socket.connect(InetSocketAddress("127.0.0.1", port), 600)
            }
            true
        } catch (_: Throwable) {
            false
        }
    }

    private fun acceptPort(key: String, port: Int) {
        resolvedPorts[key] = port
        nsdPort = port
    }

    private fun isLocalHost(host: InetAddress?): Boolean {
        if (host == null) return false
        if (host.isLoopbackAddress || host.isAnyLocalAddress) return true
        return try {
            val interfaces = NetworkInterface.getNetworkInterfaces() ?: return false
            val hostText = host.hostAddress ?: return false
            while (interfaces.hasMoreElements()) {
                val iface = interfaces.nextElement()
                if (!iface.isUp) continue
                val addresses = iface.inetAddresses
                while (addresses.hasMoreElements()) {
                    val addr = addresses.nextElement()
                    if (addr == host || addr.hostAddress == hostText) return true
                }
            }
            false
        } catch (_: Throwable) {
            false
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

    override fun onResume() {
        super.onResume()
        applyKeepScreenOn(wirelessKeepAliveRequested)
    }

    private fun setWirelessKeepAlive(enabled: Boolean): Boolean {
        wirelessKeepAliveRequested = enabled
        runOnUiThread { applyKeepScreenOn(enabled) }
        return try {
            val intent = Intent(this, WirelessDebuggingKeepAliveService::class.java).apply {
                action = WirelessDebuggingKeepAliveService.ACTION_START
            }
            if (enabled) {
                requestNotificationPermission()
                ContextCompat.startForegroundService(this, intent)
            } else if (WirelessDebuggingKeepAliveService.isRunning) {
                stopService(Intent(this, WirelessDebuggingKeepAliveService::class.java))
            }
            true
        } catch (t: Throwable) {
            Log.w(TAG, "Gagal mengatur keep-alive Wireless Debugging", t)
            false
        }
    }

    private fun applyKeepScreenOn(enabled: Boolean) {
        if (enabled) {
            window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        } else {
            window.clearFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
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
        if (!DropleForegroundService.isRunning) return
        try {
            stopService(Intent(this, DropleForegroundService::class.java))
        } catch (t: Throwable) {
            Log.w(TAG, "stopService gagal", t)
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

    @Suppress("DEPRECATION")
    override fun onDestroy() {
        val manager = getSystemService(Context.NSD_SERVICE) as? NsdManager
        val listener = discoveryListener
        discoveryListener = null
        if (manager != null && listener != null) {
            try {
                manager.stopServiceDiscovery(listener)
            } catch (_: Throwable) {}
        }
        super.onDestroy()
    }

    companion object {
        private const val TAG = "DropleBackground"
        @Volatile private var wirelessKeepAliveRequested = false
        private const val NOTIFICATION_PERMISSION_REQUEST = 7102
    }
}
