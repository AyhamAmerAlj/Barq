package com.barq.tv

import android.app.Activity
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import com.google.zxing.BarcodeFormat
import com.google.zxing.qrcode.QRCodeWriter
import java.net.Inet4Address
import java.net.NetworkInterface

class MainActivity : Activity() {
    private lateinit var info: TextView
    private lateinit var qr: ImageView
    private lateinit var permission: Button

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val cairo = resources.getFont(R.font.cairo)
        info = TextView(this).apply {
            typeface = cairo
            textSize = 20f
            gravity = Gravity.CENTER
            setTextColor(Color.WHITE)
        }
        qr = ImageView(this)
        permission = Button(this).apply {
            typeface = cairo
            text = "السماح بالعرض فوق التطبيقات"
            setOnClickListener {
                try {
                    startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION,
                        Uri.parse("package:$packageName")))
                } catch (e: Exception) {
                    info.text = "تلفزيونك لا يعرض شاشة الإذن. فعّله عبر ADB:\n" +
                        "adb shell appops set com.barq.tv SYSTEM_ALERT_WINDOW allow"
                }
            }
        }
        setContentView(LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            layoutDirection = View.LAYOUT_DIRECTION_RTL
            setBackgroundColor(Color.parseColor("#0B1538"))
            addView(info)
            addView(qr, LinearLayout.LayoutParams(400, 400))
            addView(permission, LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.WRAP_CONTENT, LinearLayout.LayoutParams.WRAP_CONTENT))
        })
    }

    override fun onResume() {
        super.onResume()
        if (!Settings.canDrawOverlays(this)) {
            info.text = "بَرق يحتاج إذن العرض فوق التطبيقات"
            qr.setImageDrawable(null)
            permission.visibility = View.VISIBLE
            permission.requestFocus()
            return
        }
        permission.visibility = View.GONE
        startForegroundService(Intent(this, OverlayService::class.java))
        val ip = localIp()
        if (ip == null) {
            info.text = "وصّل التلفزيون بالشبكة ثم افتح التطبيق من جديد"
            return
        }
        val url = "ws://$ip:${OverlayService.PORT}/${OverlayService.token(this)}"
        qr.setImageBitmap(makeQr(url, 400))
        info.text = "رمز الربط: ${OverlayService.token(this)}\nاكتبه في الآيفون أو امسح الرمز، ثم انتقل إلى مدخل HDMI"
    }

    private fun localIp(): String? =
        NetworkInterface.getNetworkInterfaces().toList()
            .filter { it.isUp && !it.isLoopback }
            .flatMap { it.inetAddresses.toList() }
            .firstOrNull { it is Inet4Address && it.isSiteLocalAddress }
            ?.hostAddress

    private fun makeQr(text: String, size: Int): Bitmap {
        val m = QRCodeWriter().encode(text, BarcodeFormat.QR_CODE, size, size)
        val pixels = IntArray(size * size) { if (m.get(it % size, it / size)) Color.BLACK else Color.WHITE }
        return Bitmap.createBitmap(pixels, size, size, Bitmap.Config.ARGB_8888)
    }
}
