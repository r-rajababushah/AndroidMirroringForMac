package com.androidmirroring.companion

import android.app.Activity
import android.content.ComponentName
import android.content.Intent
import android.graphics.Typeface
import android.os.Bundle
import android.provider.Settings
import android.view.Gravity
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Switch
import android.widget.TextView
import android.widget.Toast

/**
 * Native Android Companion UI for explicit permission setup, pairing token management, and privacy toggles.
 */
class MainActivity : Activity() {
    private lateinit var statusLabel: TextView
    private lateinit var tokenPreviewLabel: TextView
    private var tokenRevealed = false
    private var localFallbackServer: CompanionSocketServer? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        val root = ScrollView(this)
        val container = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setPadding(48, 56, 48, 56)
        }

        val title = TextView(this).apply {
            text = "Android Mirroring Companion"
            textSize = 22f
            setTypeface(null, Typeface.BOLD)
        }
        val subtitle = TextView(this).apply {
            text = "Optional companion for native macOS notification forwarding, app icons, and live telemetry over authenticated local ADB sockets."
            textSize = 14f
            setPadding(0, 12, 0, 28)
        }

        statusLabel = TextView(this).apply {
            textSize = 15f
            setTypeface(null, Typeface.BOLD)
            setPadding(0, 0, 0, 16)
        }

        val grantAccessBtn = Button(this).apply {
            text = "Open Notification Access Settings"
            setOnClickListener {
                startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
            }
        }

        val forwardingSwitch = Switch(this).apply {
            text = "Enable Notification Forwarding"
            isChecked = CompanionStore.isForwardingEnabled(this@MainActivity)
            setPadding(0, 24, 0, 12)
            setOnCheckedChangeListener { _, checked ->
                CompanionStore.setForwardingEnabled(this@MainActivity, checked)
            }
        }

        val sensitiveSwitch = Switch(this).apply {
            text = "Hide Sensitive & OTP Verification Codes"
            isChecked = CompanionStore.isHideSensitiveEnabled(this@MainActivity)
            setPadding(0, 12, 0, 24)
            setOnCheckedChangeListener { _, checked ->
                CompanionStore.setHideSensitiveEnabled(this@MainActivity, checked)
            }
        }

        val tokenTitle = TextView(this).apply {
            text = "Mac Pairing Authentication Token (256-bit HMAC)"
            textSize = 15f
            setTypeface(null, Typeface.BOLD)
            setPadding(0, 16, 0, 8)
        }

        tokenPreviewLabel = TextView(this).apply {
            textSize = 13f
            typeface = Typeface.MONOSPACE
            setPadding(0, 0, 0, 12)
        }

        val toggleRevealBtn = Button(this).apply {
            text = "Show / Hide Token"
            setOnClickListener {
                tokenRevealed = !tokenRevealed
                refreshStatus()
            }
        }

        val rotateTokenBtn = Button(this).apply {
            text = "Generate New Pairing Token"
            setOnClickListener {
                CompanionStore.rotateTokenHex(this@MainActivity)
                tokenRevealed = true
                refreshStatus()
                Toast.makeText(this@MainActivity, "Rotated Companion pairing token", Toast.LENGTH_SHORT).show()
            }
        }

        val manualTokenInput = EditText(this).apply {
            hint = "Paste 64-hex pairing token from Mac (optional)"
            setSingleLine(true)
        }

        val applyTokenBtn = Button(this).apply {
            text = "Pair with Mac Token"
            setOnClickListener {
                val ok = CompanionStore.setPairingTokenHex(this@MainActivity, manualTokenInput.text.toString())
                if (ok) {
                    manualTokenInput.setText("")
                    refreshStatus()
                    Toast.makeText(this@MainActivity, "Companion paired with Mac token", Toast.LENGTH_SHORT).show()
                } else {
                    Toast.makeText(this@MainActivity, "Token must be 64 hex characters", Toast.LENGTH_SHORT).show()
                }
            }
        }

        val buttonRow = LinearLayout(this).apply {
            orientation = LinearLayout.HORIZONTAL
            gravity = Gravity.START
            addView(toggleRevealBtn)
            addView(rotateTokenBtn)
        }

        container.addView(title)
        container.addView(subtitle)
        container.addView(statusLabel)
        container.addView(grantAccessBtn)
        container.addView(forwardingSwitch)
        container.addView(sensitiveSwitch)
        container.addView(tokenTitle)
        container.addView(tokenPreviewLabel)
        container.addView(buttonRow)
        container.addView(manualTokenInput)
        container.addView(applyTokenBtn)

        root.addView(container)
        setContentView(root)
    }

    override fun onResume() {
        super.onResume()
        refreshStatus()
        // If notification listener isn't granted yet, keep lightweight telemetry/apps socket available while UI open
        if (!isNotificationAccessGranted()) {
            if (localFallbackServer == null) {
                localFallbackServer = CompanionSocketServer(applicationContext) {}.apply { start() }
            }
        } else {
            localFallbackServer?.stop()
            localFallbackServer = null
        }
    }

    override fun onDestroy() {
        localFallbackServer?.stop()
        localFallbackServer = null
        super.onDestroy()
    }

    private fun refreshStatus() {
        val granted = isNotificationAccessGranted()
        statusLabel.text = if (granted) {
            "Status: Notification Access Granted (Ready)"
        } else {
            "Status: Notification Access Not Granted (Tap below to enable)"
        }

        val token = CompanionStore.getOrCreateTokenHex(this)
        tokenPreviewLabel.text = if (tokenRevealed) {
            token
        } else {
            "${token.take(6)}••••••••••••••••••••••••••••••••••••••••••••••••••••${token.takeLast(4)}"
        }
    }

    private fun isNotificationAccessGranted(): Boolean {
        val flat = Settings.Secure.getString(contentResolver, "enabled_notification_listeners") ?: return false
        val expected = ComponentName(this, MirroringNotificationListener::class.java).flattenToString()
        return flat.split(":").any { it.equals(expected, ignoreCase = true) }
    }
}
