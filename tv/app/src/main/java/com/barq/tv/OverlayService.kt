package com.barq.tv

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.text.SpannableString
import android.text.Spanned
import android.text.style.RelativeSizeSpan
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.TextView
import org.java_websocket.WebSocket
import org.java_websocket.handshake.ClientHandshake
import org.java_websocket.server.WebSocketServer
import org.json.JSONObject
import java.net.InetSocketAddress
import java.util.UUID

class OverlayService : Service() {
    companion object {
        const val PORT = 8765
        fun token(context: Context): String {
            val prefs = context.getSharedPreferences("barq", MODE_PRIVATE)
            return prefs.getString("token", null) ?: UUID.randomUUID().toString().take(8)
                .also { prefs.edit().putString("token", it).apply() }
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private lateinit var windows: WindowManager
    // 0 الحوار (أسفل)، 1 المهمة (أعلى اليمين)، 2 إضافي (أعلى اليسار)
    private val labels = mutableListOf<TextView>()
    private val params = mutableListOf<WindowManager.LayoutParams>()
    private var server: WebSocketServer? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        val channel = NotificationChannel("barq", "BARQ", NotificationManager.IMPORTANCE_LOW)
        getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        startForeground(1, Notification.Builder(this, "barq")
            .setContentTitle("بَرق يعمل")
            .setSmallIcon(R.mipmap.ic_launcher)
            .build())

        windows = getSystemService(WINDOW_SERVICE) as WindowManager
        for (slot in 0..2) addLabel(slot)
        startServer()
    }

    private fun addLabel(slot: Int) {
        val screen = resources.displayMetrics
        val label = TextView(this).apply {
            typeface = resources.getFont(R.font.cairo)
            textSize = if (slot == 0) 32f else 22f
            gravity = Gravity.CENTER
            textDirection = View.TEXT_DIRECTION_RTL
            setTextColor(Color.WHITE)
            setBackgroundColor(Color.argb(153, 0, 0, 0))
            setPadding(24, 8, 24, 8)
            maxWidth = (screen.widthPixels * if (slot == 0) 0.85 else 0.4).toInt()
            visibility = View.GONE
        }
        val layout = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = when (slot) {
                0 -> Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
                1 -> Gravity.TOP or Gravity.RIGHT
                else -> Gravity.TOP or Gravity.LEFT
            }
            x = if (slot == 0) 0 else (screen.widthPixels * 0.03).toInt()
            y = (screen.heightPixels * if (slot == 0) 0.08 else 0.12).toInt()
        }
        labels.add(label)
        params.add(layout)
        windows.addView(label, layout)
    }

    private fun startServer() {
        val expected = "/" + token(this)
        server = object : WebSocketServer(InetSocketAddress(PORT)) {
            override fun onStart() {}
            override fun onOpen(conn: WebSocket, handshake: ClientHandshake) {
                if (handshake.resourceDescriptor != expected) conn.close(1008, "bad token")
            }
            override fun onClose(conn: WebSocket, code: Int, reason: String, remote: Boolean) {
                main.post { labels.forEach { it.visibility = View.GONE } }
            }
            override fun onError(conn: WebSocket?, ex: Exception) {
                android.util.Log.e("BARQ", "server", ex)
            }
            override fun onMessage(conn: WebSocket, message: String) {
                if (conn.resourceDescriptor != expected) return
                val json = try { JSONObject(message) } catch (e: Exception) { return }
                main.post {
                    handle(json)
                    if (json.optString("type") == "sub" && conn.isOpen) {
                        conn.send(JSONObject().put("ack", json.optInt("id")).toString())
                    }
                }
            }
        }.apply {
            isReuseAddr = true
            start()
        }
    }

    private fun handle(json: JSONObject) {
        when (json.optString("type")) {
            "sub" -> {
                val label = labels.getOrNull(json.optInt("slot", 0)) ?: return
                val text = json.optString("text")
                val original = json.optString("original")
                val shown = SpannableString(if (original.isEmpty()) text else "$text\n$original")
                if (original.isNotEmpty()) {
                    shown.setSpan(RelativeSizeSpan(0.6f), text.length, shown.length,
                        Spanned.SPAN_EXCLUSIVE_EXCLUSIVE)
                }
                label.text = shown
                label.visibility = if (text.isEmpty()) View.GONE else View.VISIBLE
            }
            "style" -> {
                val size = json.optDouble("size", 32.0).toFloat()
                val color = try { Color.parseColor(json.optString("color", "#FFFFFF")) }
                    catch (e: IllegalArgumentException) { Color.WHITE }
                val alpha = (json.optDouble("background", 0.6) * 255).toInt().coerceIn(0, 255)
                labels.forEachIndexed { slot, label ->
                    label.textSize = if (slot == 0) size else size * 0.7f
                    label.setTextColor(color)
                    label.setBackgroundColor(Color.argb(alpha, 0, 0, 0))
                }
                params[0].y = (json.optDouble("position", 0.08) * resources.displayMetrics.heightPixels).toInt()
                windows.updateViewLayout(labels[0], params[0])
            }
        }
    }

    override fun onDestroy() {
        server?.stop(500)
        labels.forEach { windows.removeView(it) }
        super.onDestroy()
    }
}
