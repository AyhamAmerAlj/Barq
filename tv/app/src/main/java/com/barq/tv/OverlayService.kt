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
    private lateinit var label: TextView
    private lateinit var params: WindowManager.LayoutParams
    private var server: WebSocketServer? = null
    private val hide = Runnable { label.visibility = View.GONE }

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
        label = TextView(this).apply {
            typeface = resources.getFont(R.font.cairo)
            textSize = 32f
            gravity = Gravity.CENTER
            textDirection = View.TEXT_DIRECTION_RTL
            setTextColor(Color.WHITE)
            setBackgroundColor(Color.argb(153, 0, 0, 0))
            setPadding(24, 8, 24, 8)
            maxWidth = (resources.displayMetrics.widthPixels * 0.85).toInt()
            visibility = View.GONE
        }
        params = WindowManager.LayoutParams(
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.WRAP_CONTENT,
            WindowManager.LayoutParams.TYPE_APPLICATION_OVERLAY,
            WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or
                WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE,
            PixelFormat.TRANSLUCENT
        ).apply {
            gravity = Gravity.BOTTOM or Gravity.CENTER_HORIZONTAL
            y = (resources.displayMetrics.heightPixels * 0.08).toInt()
        }
        windows.addView(label, params)
        startServer()
    }

    private fun startServer() {
        val expected = "/" + token(this)
        server = object : WebSocketServer(InetSocketAddress(PORT)) {
            override fun onStart() {}
            override fun onOpen(conn: WebSocket, handshake: ClientHandshake) {
                if (handshake.resourceDescriptor != expected) conn.close(1008, "bad token")
            }
            override fun onClose(conn: WebSocket, code: Int, reason: String, remote: Boolean) {}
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
                val text = json.optString("text")
                main.removeCallbacks(hide)
                label.text = text
                label.visibility = if (text.isEmpty()) View.GONE else View.VISIBLE
                main.postDelayed(hide, 8000)
            }
            "style" -> {
                label.textSize = json.optDouble("size", 32.0).toFloat()
                try { label.setTextColor(Color.parseColor(json.optString("color", "#FFFFFF"))) }
                catch (e: IllegalArgumentException) { label.setTextColor(Color.WHITE) }
                val alpha = (json.optDouble("background", 0.6) * 255).toInt().coerceIn(0, 255)
                label.setBackgroundColor(Color.argb(alpha, 0, 0, 0))
                params.y = (json.optDouble("position", 0.08) * resources.displayMetrics.heightPixels).toInt()
                windows.updateViewLayout(label, params)
            }
        }
    }

    override fun onDestroy() {
        server?.stop(500)
        windows.removeView(label)
        super.onDestroy()
    }
}
