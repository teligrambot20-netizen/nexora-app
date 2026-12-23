package online.nexorabdshop.nexora_app

import android.app.*
import android.content.*
import android.content.pm.ServiceInfo
import android.os.*
import androidx.core.app.NotificationCompat
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL

class OrderService : Service() {
    private val handler = Handler(Looper.getMainLooper())
    private var running = false
    private val task = object : Runnable {
        override fun run() {
            Thread { check() }.start()
            handler.postDelayed(this, 60_000)
        }
    }
    override fun onBind(i: Intent?) = null
    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        createChannels()
        val open = PendingIntent.getActivity(this, 0,
            Intent(this, MainActivity::class.java), PendingIntent.FLAG_IMMUTABLE)
        val n = NotificationCompat.Builder(this, "nexora_bg")
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Nexora Admin চালু আছে")
            .setContentText("নতুন অর্ডার এলেই জানানো হবে")
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setOngoing(true).setContentIntent(open).build()
        if (Build.VERSION.SDK_INT >= 34)
            startForeground(9001, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC)
        else startForeground(9001, n)
        if (!running) { running = true; handler.post(task) }
        return START_STICKY
    }
    override fun onDestroy() { handler.removeCallbacks(task); running = false; super.onDestroy() }

    private fun createChannels() {
        val nm = getSystemService(NotificationManager::class.java)
        nm.createNotificationChannel(NotificationChannel("nexora_bg", "Nexora Admin",
            NotificationManager.IMPORTANCE_LOW))
        nm.createNotificationChannel(NotificationChannel("nexora_admin", "Nexora Admin",
            NotificationManager.IMPORTANCE_HIGH).apply { description = "নতুন অর্ডারের নোটিফিকেশন" })
    }

    private fun check() {
        try {
            val prefs = getSharedPreferences("FlutterSharedPreferences", MODE_PRIVATE)
            val cookie = prefs.getString("flutter.adminCookie", "") ?: ""
            if (cookie.isEmpty()) return
            val conn = URL("https://nexorabdshop.online/api/admin/notifications")
                .openConnection() as HttpURLConnection
            conn.setRequestProperty("Cookie", cookie)
            conn.connectTimeout = 15000; conn.readTimeout = 15000
            if (conn.responseCode != 200) return
            val body = conn.inputStream.bufferedReader().readText()
            val order = JSONObject(body).optJSONObject("latest_order") ?: return
            val id = order.optLong("id", 0); if (id == 0L) return
            val seen = prefs.getLong("flutter.lastOrderId", 0)
            if (seen > 0 && id > seen) {
                val open = PendingIntent.getActivity(this, id.toInt(),
                    Intent(this, MainActivity::class.java),
                    PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
                val n = NotificationCompat.Builder(this, "nexora_admin")
                    .setSmallIcon(R.mipmap.ic_launcher)
                    .setContentTitle("নতুন অর্ডার এসেছে! 🛒")
                    .setContentText("${order.optString("customer_name")} — ৳${order.opt("total")} (${order.optString("code")})")
                    .setPriority(NotificationCompat.PRIORITY_HIGH)
                    .setAutoCancel(true).setContentIntent(open).build()
                getSystemService(NotificationManager::class.java).notify(5000 + id.toInt(), n)
            }
            prefs.edit().putLong("flutter.lastOrderId", id).apply()
        } catch (_: Exception) {}
    }
}

class BootReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
        if ((prefs.getString("flutter.adminCookie", "") ?: "").isEmpty()) return
        val svc = Intent(context, OrderService::class.java)
        if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(svc)
        else context.startService(svc)
    }
}
