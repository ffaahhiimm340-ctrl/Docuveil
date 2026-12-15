package com.docuveil.docuveil

import android.app.AppOpsManager
import android.app.usage.UsageEvents
import android.app.usage.UsageStatsManager
import android.content.Context
import android.content.Intent
import android.os.Process
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // "All files access", so the app can check new files in Download and
        // Documents. Only the owner can switch it on, in system settings.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "docuveil/storage")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "granted" -> result.success(
                        Build.VERSION.SDK_INT < Build.VERSION_CODES.R ||
                            Environment.isExternalStorageManager()
                    )
                    "request" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                            try {
                                startActivity(
                                    Intent(
                                        Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                                        Uri.parse("package:$packageName")
                                    )
                                )
                            } catch (e: Exception) {
                                startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
                            }
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // Failsafe: is a debugger attached; block other apps from capturing
        // or recording Docuveil's screen.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "docuveil/guard")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "debugger" -> result.success(android.os.Debug.isDebuggerConnected())
                    "secureScreen" -> {
                        val on = call.argument<Boolean>("on") ?: true
                        runOnUiThread {
                            if (on) {
                                window.addFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
                            } else {
                                window.clearFlags(android.view.WindowManager.LayoutParams.FLAG_SECURE)
                            }
                        }
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
        // "Usage access": which app was on screen when, so Folder activity
        // can name the likely app behind a file change. Android never tells
        // an app which other app opened a file.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "docuveil/usage")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "granted" -> result.success(usageGranted())
                    "request" -> {
                        try {
                            startActivity(
                                Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS, Uri.parse("package:$packageName"))
                            )
                        } catch (e: Exception) {
                            startActivity(Intent(Settings.ACTION_USAGE_ACCESS_SETTINGS))
                        }
                        result.success(null)
                    }
                    "spans" -> {
                        if (!usageGranted()) {
                            result.success(emptyList<Map<String, Any>>())
                        } else {
                            val from = (call.argument<Number>("from") ?: 0).toLong()
                            val to = (call.argument<Number>("to") ?: System.currentTimeMillis()).toLong()
                            result.success(foregroundSpans(from, to))
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun usageGranted(): Boolean {
        val ops = getSystemService(Context.APP_OPS_SERVICE) as AppOpsManager
        val mode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            ops.unsafeCheckOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), packageName)
        } else {
            @Suppress("DEPRECATION")
            ops.checkOpNoThrow(AppOpsManager.OPSTR_GET_USAGE_STATS, Process.myUid(), packageName)
        }
        return mode == AppOpsManager.MODE_ALLOWED
    }

    /** Periods each app was on screen between [from] and [to]. */
    private fun foregroundSpans(from: Long, to: Long): List<Map<String, Any>> {
        val usm = getSystemService(Context.USAGE_STATS_SERVICE) as UsageStatsManager
        val events = usm.queryEvents(from, to)
        val started = HashMap<String, Long>()
        val spans = ArrayList<Map<String, Any>>()
        val e = UsageEvents.Event()
        while (events.hasNextEvent()) {
            events.getNextEvent(e)
            when (e.eventType) {
                UsageEvents.Event.ACTIVITY_RESUMED -> started[e.packageName] = e.timeStamp
                UsageEvents.Event.ACTIVITY_PAUSED, UsageEvents.Event.ACTIVITY_STOPPED -> {
                    val s = started.remove(e.packageName)
                    if (s != null) spans.add(mapOf("pkg" to e.packageName, "start" to s, "end" to e.timeStamp))
                }
            }
        }
        val now = System.currentTimeMillis()
        for ((pkg, s) in started) spans.add(mapOf("pkg" to pkg, "start" to s, "end" to now))
        return spans
    }
}
