package io.github.pcvoice.pc_voice

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// Turns the Tailscale VPN on/off by sending a broadcast to the Tailscale app's IPNReceiver.
class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pcvoice/vpn").setMethodCallHandler { call, result ->
            val action = when (call.method) {
                "on" -> "com.tailscale.ipn.CONNECT_VPN"
                "off" -> "com.tailscale.ipn.DISCONNECT_VPN"
                else -> null
            }
            if (action == null) {
                result.notImplemented()
            } else {
                try {
                    sendBroadcast(Intent(action).setClassName("com.tailscale.ipn", "com.tailscale.ipn.IPNReceiver"))
                    result.success(true)
                } catch (e: Exception) {
                    result.error("vpn", e.message, null)
                }
            }
        }
    }
}
