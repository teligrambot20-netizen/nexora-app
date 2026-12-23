package online.nexorabdshop.nexora_app

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "nexora/admin_service")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        val svc = Intent(this, OrderService::class.java)
                        if (Build.VERSION.SDK_INT >= 26) startForegroundService(svc) else startService(svc)
                        result.success(true)
                    }
                    "stop" -> { stopService(Intent(this, OrderService::class.java)); result.success(true) }
                    "battery" -> {
                        val pm = getSystemService(PowerManager::class.java)
                        if (!pm.isIgnoringBatteryOptimizations(packageName)) {
                            startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS,
                                Uri.parse("package:$packageName")))
                        }
                        result.success(pm.isIgnoringBatteryOptimizations(packageName))
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
