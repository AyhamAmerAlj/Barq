package com.barq.tv

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.PixelFormat
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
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
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.security.SecureRandom

class OverlayService : Service() {
    companion object {
        const val PORT = 8765
        fun token(context: Context): String {
            val prefs = context.getSharedPreferences("barq", MODE_PRIVATE)
            return prefs.getString("code", null) ?: (100000 + SecureRandom().nextInt(900000)).toString()
                .also { prefs.edit().putString("code", it).apply() }
        }
    }

    private val main = Handler(Looper.getMainLooper())
    private lateinit var windows: WindowManager
    // 0 الحوار (أسفل)، 1 المهمة (أعلى اليمين)، 2 إضافي (أعلى اليسار)
    private val labels = mutableListOf<TextView>()
    private val params = mutableListOf<WindowManager.LayoutParams>()
    private var server: WebSocketServer? = null
    // أسفل ترجمة الحوار عندما توضع فوق نص اللعبة، أو سالب للمكان اليدوي
    private var anchor = -1f
    private val places = floatArrayOf(0.5f, 0.86f, 0.8f, 0.15f, 0.2f, 0.15f)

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
        startResponder()
    }

    private var responder: DatagramSocket? = null

    // يرد على بحث الآيفون حتى يظهر التلفزيون في القائمة
    private fun startResponder() {
        Thread {
            try {
                val socket = DatagramSocket(8766)
                responder = socket
                val buffer = ByteArray(64)
                while (!socket.isClosed) {
                    val packet = DatagramPacket(buffer, buffer.size)
                    socket.receive(packet)
                    if (String(packet.data, 0, packet.length) == "BARQ?") {
                        val reply = "BARQ:${android.os.Build.MODEL}".toByteArray()
                        socket.send(DatagramPacket(reply, reply.size, packet.address, packet.port))
                    }
                }
            } catch (e: Exception) {
                android.util.Log.w("BARQ", "discovery", e)
            }
        }.start()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int = START_STICKY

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
            gravity = Gravity.TOP or Gravity.LEFT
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
                if (json.optInt("slot", 0) == 0) anchor = json.optDouble("anchor", -1.0).toFloat()
                label.visibility = if (text.isEmpty()) View.GONE else View.VISIBLE
                if (text.isNotEmpty()) place(json.optInt("slot", 0))
            }
            "style" -> {
                val size = json.optDouble("size", 32.0).toFloat()
                val color = parse(json.optString("color"), Color.WHITE)
                val base = parse(json.optString("backgroundColor"), Color.BLACK)
                val alpha = (json.optDouble("background", 0.6) * 255).toInt().coerceIn(0, 255)
                val density = resources.displayMetrics.density
                val radius = json.optDouble("corner", 16.0).toFloat() * density
                val cairo = resources.getFont(R.font.cairo)
                labels.forEachIndexed { slot, label ->
                    label.textSize = if (slot == 0) size else size * 0.7f
                    label.setTextColor(color)
                    label.background = GradientDrawable().apply {
                        setColor(Color.argb(alpha, Color.red(base), Color.green(base), Color.blue(base)))
                        cornerRadius = radius
                    }
                    label.setTypeface(cairo, if (json.optBoolean("bold")) Typeface.BOLD else Typeface.NORMAL)
                    label.setShadowLayer(if (json.optBoolean("shadow", true)) 6f else 0f, 0f, 2f, Color.BLACK)
                }
                val array = json.optJSONArray("places")
                if (array != null && array.length() == 6) {
                    for (i in 0..5) places[i] = array.optDouble(i, places[i].toDouble()).toFloat()
                }
                for (slot in 0..2) place(slot)
            }
        }
    }

    private fun parse(value: String, fallback: Int): Int =
        try { Color.parseColor(value) } catch (e: IllegalArgumentException) { fallback }

    // يضع مركز الترجمة عند النقطة المختارة دون الخروج من الشاشة
    private fun place(slot: Int) {
        val screen = resources.displayMetrics
        val label = labels[slot]
        label.measure(
            View.MeasureSpec.makeMeasureSpec(screen.widthPixels, View.MeasureSpec.AT_MOST),
            View.MeasureSpec.makeMeasureSpec(screen.heightPixels, View.MeasureSpec.AT_MOST))
        val maxX = (screen.widthPixels - label.measuredWidth).coerceAtLeast(0)
        val maxY = (screen.heightPixels - label.measuredHeight).coerceAtLeast(0)
        params[slot].x = (places[slot * 2] * screen.widthPixels - label.measuredWidth / 2).toInt().coerceIn(0, maxX)
        params[slot].y = (places[slot * 2 + 1] * screen.heightPixels - label.measuredHeight / 2).toInt().coerceIn(0, maxY)
        if (slot == 0 && anchor >= 0f) {
            params[0].x = ((screen.widthPixels - label.measuredWidth) / 2).coerceIn(0, maxX)
            params[0].y = (anchor * screen.heightPixels - label.measuredHeight).toInt().coerceIn(0, maxY)
        }
        windows.updateViewLayout(label, params[slot])
    }

    override fun onDestroy() {
        responder?.close()
        server?.stop(500)
        labels.forEach { windows.removeView(it) }
        super.onDestroy()
    }
}
