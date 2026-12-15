package inoov.app.yallanews

import android.content.ComponentName
import android.content.Context
import android.content.pm.PackageManager
import android.os.Bundle
import android.util.Log
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugins.googlemobileads.GoogleMobileAdsPlugin

class MainActivity : FlutterActivity() {

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        YallaNewsApp.engine = flutterEngine

        // Native prayer alarm channel: Dart schedules exact alarms via this channel.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "inoov.app.yallanews/prayer_alarm")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "schedulePrayerAlarm" -> {
                        val args = call.arguments as? Map<*, *> ?: run {
                            result.error("INVALID_ARGS", "Expected map arguments", null)
                            return@setMethodCallHandler
                        }
                        val prayerTimeMillis = args["prayerTimeMillis"] as? Long ?: 0L
                        val prayerName = args["prayerName"] as? String ?: "Prayer"
                        val muezzin = args["muezzin"] as? String ?: "makkah"
                        val requestCode = args["requestCode"] as? Int ?: 1000
                        try {
                            PrayerAlarmManager.schedulePrayerAlarm(
                                this@MainActivity,
                                prayerTimeMillis,
                                prayerName,
                                muezzin,
                                requestCode
                            )
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("ALARM_ERROR", e.message, null)
                        }
                    }
                    "cancelAllPrayerAlarms" -> {
                        try {
                            PrayerAlarmManager.cancelAllPrayerAlarms(this@MainActivity)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("CANCEL_ERROR", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // Localized application identity channel: Dart requests the launcher
        // label be switched between the Arabic and Latin activity aliases so
        // exactly one launcher entry remains visible.
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "inoov.app.yallanews/app_identity")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "setLauncherName" -> {
                        val args = call.arguments as? Map<*, *> ?: run {
                            result.error("INVALID_ARGS", "Expected map arguments", null)
                            return@setMethodCallHandler
                        }
                        val languageCode = args["languageCode"] as? String ?: ""
                        val appName = args["appName"] as? String ?: "YallaNews"
                        try {
                            setLauncherIdentity(this@MainActivity, languageCode, appName)
                            result.success(null)
                        } catch (e: Exception) {
                            result.error("LAUNCHER_ERROR", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // Register the factory so Dart can show native ads through the
        // "yallanewsNativeAd" factory id (see NativeAdService in Dart).
        GoogleMobileAdsPlugin.registerNativeAdFactory(
            flutterEngine,
            "yallanewsNativeAd",
            YallaNewsNativeAdFactory(this),
        )
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        YallaNewsApp.engine = null
        GoogleMobileAdsPlugin.unregisterNativeAdFactory(flutterEngine, "yallanewsNativeAd")
        super.cleanUpFlutterEngine(flutterEngine)
    }

    /// Switches the visible launcher alias so exactly one launcher entry
    /// shows the localized application name. Supported on all API levels
    /// targeted by this app (minSdk 24) via PackageManager.
    private fun setLauncherIdentity(context: Context, languageCode: String, appName: String) {
        val pm = context.packageManager
        val pkg = context.packageName
        val isArabic = languageCode.lowercase() == "ar"
        val enableComponent = if (isArabic) ".MainActivityArabicAlias" else ".MainActivityLatinAlias"
        val disableComponent = if (isArabic) ".MainActivityLatinAlias" else ".MainActivityArabicAlias"

        pm.setComponentEnabledSetting(
            ComponentName(pkg, enableComponent),
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
            PackageManager.DONT_KILL_APP,
        )
        pm.setComponentEnabledSetting(
            ComponentName(pkg, disableComponent),
            PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
            PackageManager.DONT_KILL_APP,
        )

        Log.d(
            "AppIdentity",
            "Launcher identity set to '$appName' ($languageCode); " +
            "enabled=$enableComponent disabled=$disableComponent",
        )
    }
}