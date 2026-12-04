package com.androidmirroring.companion

import android.app.Notification
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Base64
import java.io.ByteArrayOutputStream
import java.util.concurrent.ConcurrentHashMap

/**
 * Listens for Android notifications after explicit user permission in Android Notification Access settings.
 * Respects per-app filters and redacts sensitive/OTP notification bodies when enabled.
 */
class MirroringNotificationListener : NotificationListenerService() {
    private var socketServer: CompanionSocketServer? = null
    private val iconCache = ConcurrentHashMap<String, String>()

    override fun onListenerConnected() {
        super.onListenerConnected()
        val server = CompanionSocketServer(applicationContext) { notificationKey ->
            try {
                cancelNotification(notificationKey)
            } catch (_: Throwable) {}
        }
        server.start()
        socketServer = server
    }

    override fun onListenerDisconnected() {
        socketServer?.stop()
        socketServer = null
        super.onListenerDisconnected()
    }

    override fun onDestroy() {
        socketServer?.stop()
        socketServer = null
        super.onDestroy()
    }

    override fun onNotificationPosted(sbn: StatusBarNotification?) {
        if (sbn == null) return
        if (!CompanionStore.isForwardingEnabled(applicationContext)) return

        val pkg = sbn.packageName ?: return
        if (pkg == packageName) return
        if (CompanionStore.getBlockedPackages(applicationContext).contains(pkg)) return

        val notification = sbn.notification ?: return
        if ((notification.flags and Notification.FLAG_GROUP_SUMMARY) != 0) return

        val extras = notification.extras
        val rawTitle = extras?.getCharSequence(Notification.EXTRA_TITLE)?.toString() ?: ""
        val rawText = extras?.getCharSequence(Notification.EXTRA_TEXT)?.toString()
            ?: extras?.getCharSequence(Notification.EXTRA_BIG_TEXT)?.toString()
            ?: ""

        if (rawTitle.isEmpty() && rawText.isEmpty()) return

        val hideSensitive = CompanionStore.isHideSensitiveEnabled(applicationContext)
        val isVisibilitySecret = notification.visibility == Notification.VISIBILITY_SECRET
        val isOTP = CompanionStore.isLikelySensitiveOTP(rawTitle, rawText)
        val redacted = hideSensitive && (isVisibilitySecret || isOTP)

        val finalTitle = rawTitle.ifEmpty { resolveAppName(pkg) }
        val finalText = if (redacted) "Sensitive content hidden (view on phone)" else rawText

        socketServer?.broadcastNotificationPosted(
            key = sbn.key,
            packageName = pkg,
            appName = resolveAppName(pkg),
            title = finalTitle,
            text = finalText,
            timestampMs = sbn.postTime,
            isSensitiveRedacted = redacted,
            canDismiss = sbn.isClearable,
            iconBase64 = resolveAppIconBase64(pkg)
        )
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification?) {
        if (sbn == null) return
        socketServer?.broadcastNotificationRemoved(sbn.key)
    }

    private fun resolveAppName(packageName: String): String {
        return try {
            val ai = packageManager.getApplicationInfo(packageName, 0)
            packageManager.getApplicationLabel(ai).toString()
        } catch (_: PackageManager.NameNotFoundException) {
            packageName
        }
    }

    private fun resolveAppIconBase64(packageName: String): String? {
        iconCache[packageName]?.let { return it }
        return try {
            val drawable: Drawable = packageManager.getApplicationIcon(packageName)
            val bmp = if (drawable is BitmapDrawable && drawable.bitmap != null) {
                Bitmap.createScaledBitmap(drawable.bitmap, 48, 48, true)
            } else {
                val created = Bitmap.createBitmap(48, 48, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(created)
                drawable.setBounds(0, 0, 48, 48)
                drawable.draw(canvas)
                created
            }
            val baos = ByteArrayOutputStream()
            bmp.compress(Bitmap.CompressFormat.PNG, 85, baos)
            val encoded = Base64.encodeToString(baos.toByteArray(), Base64.NO_WRAP)
            iconCache[packageName] = encoded
            encoded
        } catch (_: Throwable) {
            null
        }
    }
}
