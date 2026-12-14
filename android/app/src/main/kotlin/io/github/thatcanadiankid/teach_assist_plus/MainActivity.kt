package io.github.thatcanadiankid.teach_assist_plus

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private var channel: MethodChannel? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val ch = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "teachassistplus/updater")
        channel = ch
        ch.setMethodCallHandler { call, result ->
            when (call.method) {
                "canInstall" -> result.success(SelfUpdater.canInstall(this))
                "openInstallSettings" -> {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                        startActivity(
                            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName"))
                        )
                    }
                    result.success(null)
                }
                "install" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("bad_args", "Missing APK path", null)
                        return@setMethodCallHandler
                    }
                    // Copying ~50 MB into the installer session: keep it off the UI thread.
                    Thread {
                        val error = try {
                            SelfUpdater.install(this, File(path))
                            null
                        } catch (e: Exception) {
                            e.message ?: e.toString()
                        }
                        Handler(Looper.getMainLooper()).post {
                            if (error == null) result.success(null) else result.error("install_failed", error, null)
                        }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "teachassistplus/system")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isIgnoringBatteryOptimizations" -> {
                        val pm = getSystemService(POWER_SERVICE) as PowerManager
                        result.success(pm.isIgnoringBatteryOptimizations(packageName))
                    }
                    "deviceInfo" -> {
                        // For the on-device AI check: memory, free space, Android version, CPU.
                        val am = getSystemService(ACTIVITY_SERVICE) as android.app.ActivityManager
                        val mem = android.app.ActivityManager.MemoryInfo()
                        am.getMemoryInfo(mem)
                        val stat = android.os.StatFs(filesDir.absolutePath)
                        result.success(
                            mapOf(
                                "totalRam" to mem.totalMem,
                                "freeStorage" to stat.availableBytes,
                                "sdk" to Build.VERSION.SDK_INT,
                                "abis" to Build.SUPPORTED_ABIS.toList(),
                                "model" to "${Build.MANUFACTURER} ${Build.MODEL}",
                            )
                        )
                    }
                    "requestIgnoreBatteryOptimizations" -> {
                        // Android's own "Let app always run in background?" dialog.
                        try {
                            startActivity(
                                Intent(
                                    Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                    Uri.parse("package:$packageName"),
                                )
                            )
                        } catch (e: Exception) {
                            startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS))
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // Results of an install (failed, cancelled...) are forwarded to Dart.
        InstallResultReceiver.listener = { status, message ->
            Handler(Looper.getMainLooper()).post {
                channel?.invokeMethod("onInstallStatus", mapOf("status" to status, "message" to message))
            }
        }
    }

    override fun onDestroy() {
        InstallResultReceiver.listener = null
        channel = null
        super.onDestroy()
    }
}
