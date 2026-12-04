package com.androidmirroring.companion

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.net.LocalServerSocket
import android.net.LocalSocket
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager
import android.util.Base64
import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.DataInputStream
import java.io.DataOutputStream
import java.security.SecureRandom
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.Executors

/**
 * Authenticated LocalServerSocket ("android_mirroring_companion") over ADB forward transport.
 * Uses mutual HMAC-SHA256 challenge-response authentication before emitting notifications, app lists, or telemetry.
 */
class CompanionSocketServer(
    private val context: Context,
    private val onDismissNotification: (String) -> Unit
) {
    companion object {
        const val SOCKET_NAME = "android_mirroring_companion"
        const val PROTOCOL_VERSION = 1
        private const val MAX_FRAME_BYTES = 1024 * 1024 // 1 MB
    }

    private val executor = Executors.newCachedThreadPool()
    private val authenticatedClients = CopyOnWriteArrayList<ClientSession>()
    @Volatile private var serverSocket: LocalServerSocket? = null
    @Volatile private var running = false

    fun start() {
        if (running) return
        running = true
        executor.execute {
            try {
                val server = LocalServerSocket(SOCKET_NAME)
                serverSocket = server
                while (running) {
                    val client = server.accept()
                    executor.execute { handleClient(client) }
                }
            } catch (_: Throwable) {
                running = false
            }
        }
    }

    fun stop() {
        running = false
        try { serverSocket?.close() } catch (_: Throwable) {}
        serverSocket = null
        authenticatedClients.forEach { it.close() }
        authenticatedClients.clear()
    }

    fun broadcastNotificationPosted(
        key: String,
        packageName: String,
        appName: String,
        title: String,
        text: String,
        timestampMs: Long,
        isSensitiveRedacted: Boolean,
        canDismiss: Boolean,
        iconBase64: String?
    ) {
        val payload = JSONObject().apply {
            put("type", "notification_posted")
            put("id", key)
            put("packageName", packageName)
            put("appName", appName)
            put("title", title)
            put("text", text)
            put("timestampMs", timestampMs)
            put("isSensitiveRedacted", isSensitiveRedacted)
            put("canDismiss", canDismiss)
            if (iconBase64 != null) put("iconBase64", iconBase64)
        }
        broadcast(payload)
    }

    fun broadcastNotificationRemoved(key: String) {
        val payload = JSONObject().apply {
            put("type", "notification_removed")
            put("id", key)
        }
        broadcast(payload)
    }

    private fun broadcast(json: JSONObject) {
        val data = json.toString().toByteArray(Charsets.UTF_8)
        for (client in authenticatedClients) {
            if (!client.sendFrame(data)) {
                authenticatedClients.remove(client)
                client.close()
            }
        }
    }

    private fun handleClient(socket: LocalSocket) {
        val session = ClientSession(socket)
        try {
            val serverNonce = randomNonceHex()
            val hello = JSONObject().apply {
                put("type", "hello")
                put("version", PROTOCOL_VERSION)
                put("nonce", serverNonce)
            }
            if (!session.sendFrame(hello.toString().toByteArray(Charsets.UTF_8))) {
                session.close()
                return
            }

            val authRaw = session.readFrame() ?: run {
                session.close()
                return
            }
            val authJson = JSONObject(String(authRaw, Charsets.UTF_8))
            if (authJson.optString("type") != "auth") {
                session.close()
                return
            }
            val clientHmac = authJson.optString("hmac", "")
            val clientNonce = authJson.optString("clientNonce", "")
            val tokenHex = CompanionStore.getOrCreateTokenHex(context)
            val expectedHmac = CompanionStore.computeHmacSha256Hex(tokenHex, serverNonce)

            if (clientNonce.length < 16 || !CompanionStore.constantTimeEquals(clientHmac, expectedHmac)) {
                val err = JSONObject().put("type", "auth_error").put("reason", "invalid_hmac")
                session.sendFrame(err.toString().toByteArray(Charsets.UTF_8))
                session.close()
                return
            }

            val serverProof = CompanionStore.computeHmacSha256Hex(tokenHex, clientNonce)
            val ok = JSONObject().apply {
                put("type", "auth_ok")
                put("hmac", serverProof)
                put("version", PROTOCOL_VERSION)
            }
            session.sendFrame(ok.toString().toByteArray(Charsets.UTF_8))
            authenticatedClients.add(session)

            while (running) {
                val cmdRaw = session.readFrame() ?: break
                handleCommand(JSONObject(String(cmdRaw, Charsets.UTF_8)), session)
            }
        } catch (_: Throwable) {
        } finally {
            authenticatedClients.remove(session)
            session.close()
        }
    }

    private fun handleCommand(cmd: JSONObject, session: ClientSession) {
        val reqId = cmd.optString("requestId", "")
        when (cmd.optString("type")) {
            "ping" -> {
                val resp = JSONObject().put("type", "pong").put("requestId", reqId)
                session.sendFrame(resp.toString().toByteArray(Charsets.UTF_8))
            }
            "get_telemetry" -> {
                val resp = buildTelemetry().put("type", "telemetry").put("requestId", reqId)
                session.sendFrame(resp.toString().toByteArray(Charsets.UTF_8))
            }
            "list_apps" -> {
                val apps = queryLaunchableApps()
                val resp = JSONObject().put("type", "apps_list").put("requestId", reqId).put("apps", apps)
                session.sendFrame(resp.toString().toByteArray(Charsets.UTF_8))
            }
            "open_app" -> {
                val pkg = cmd.optString("packageName", "")
                if (isValidPackage(pkg)) {
                    val launch = context.packageManager.getLaunchIntentForPackage(pkg)
                    if (launch != null) {
                        launch.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        context.startActivity(launch)
                    }
                }
            }
            "dismiss_notification" -> {
                val key = cmd.optString("id", "")
                if (key.isNotEmpty()) {
                    onDismissNotification(key)
                }
            }
        }
    }

    private fun buildTelemetry(): JSONObject {
        val batIntent = context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
        val level = batIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
        val scale = batIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
        val pct = if (level >= 0 && scale > 0) (level * 100) / scale else -1
        val status = batIntent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
        val charging = status == BatteryManager.BATTERY_STATUS_CHARGING || status == BatteryManager.BATTERY_STATUS_FULL

        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val interactive = pm?.isInteractive ?: true

        return JSONObject().apply {
            put("manufacturer", Build.MANUFACTURER)
            put("model", Build.MODEL)
            put("androidVersion", Build.VERSION.RELEASE)
            put("sdkInt", Build.VERSION.SDK_INT)
            put("batteryPercent", pct)
            put("isCharging", charging)
            put("isScreenInteractive", interactive)
        }
    }

    private fun queryLaunchableApps(): JSONArray {
        val pm = context.packageManager
        val intent = Intent(Intent.ACTION_MAIN, null).apply { addCategory(Intent.CATEGORY_LAUNCHER) }
        val resolveInfos = pm.queryIntentActivities(intent, 0)
        val seen = HashSet<String>()
        val array = JSONArray()

        for (ri in resolveInfos) {
            val ai = ri.activityInfo?.applicationInfo ?: continue
            val pkg = ai.packageName
            if (!seen.add(pkg)) continue
            val label = ri.loadLabel(pm).toString().ifEmpty { pkg }
            val isSystem = (ai.flags and ApplicationInfo.FLAG_SYSTEM) != 0
            val iconB64 = encodeIconBase64(ri.loadIcon(pm))
            val obj = JSONObject().apply {
                put("packageName", pkg)
                put("appName", label)
                put("isSystem", isSystem)
                if (iconB64 != null) put("iconBase64", iconB64)
            }
            array.put(obj)
        }
        return array
    }

    private fun encodeIconBase64(drawable: Drawable?): String? {
        if (drawable == null) return null
        return try {
            val bmp = if (drawable is BitmapDrawable && drawable.bitmap != null) {
                Bitmap.createScaledBitmap(drawable.bitmap, 64, 64, true)
            } else {
                val created = Bitmap.createBitmap(64, 64, Bitmap.Config.ARGB_8888)
                val canvas = Canvas(created)
                drawable.setBounds(0, 0, 64, 64)
                drawable.draw(canvas)
                created
            }
            val baos = ByteArrayOutputStream()
            bmp.compress(Bitmap.CompressFormat.PNG, 90, baos)
            Base64.encodeToString(baos.toByteArray(), Base64.NO_WRAP)
        } catch (_: Throwable) {
            null
        }
    }

    private fun isValidPackage(pkg: String): Boolean =
        Regex("^[A-Za-z][A-Za-z0-9_]*(\\.[A-Za-z0-9_]+)+$").matches(pkg)

    private fun randomNonceHex(): String {
        val bytes = ByteArray(16)
        SecureRandom().nextBytes(bytes)
        return bytes.joinToString("") { "%02x".format(it) }
    }

    private class ClientSession(private val socket: LocalSocket) {
        private val input = DataInputStream(socket.inputStream)
        private val output = DataOutputStream(socket.outputStream)
        private val writeLock = Any()

        fun readFrame(): ByteArray? {
            val len = input.readInt()
            if (len <= 0 || len > MAX_FRAME_BYTES) return null
            val buf = ByteArray(len)
            input.readFully(buf)
            return buf
        }

        fun sendFrame(data: ByteArray): Boolean {
            return synchronized(writeLock) {
                try {
                    output.writeInt(data.size)
                    output.write(data)
                    output.flush()
                    true
                } catch (_: Throwable) {
                    false
                }
            }
        }

        fun close() {
            try { socket.close() } catch (_: Throwable) {}
        }
    }
}
