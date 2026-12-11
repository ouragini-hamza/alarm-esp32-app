package com.ouragini.alarmesp32

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.telephony.SmsManager
import android.telephony.SubscriptionInfo
import android.telephony.SubscriptionManager
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterFragmentActivity() {
    companion object {
        private const val NATIVE_CHANNEL = "com.alarmesp32/native_sms"
        private const val PLUS_CHANNEL = "plugins.babariviere.com/sendSMS"
        private const val EVENTS_CHANNEL = "com.alarmesp32/sms_events"
        @Volatile
        var smsEventSink: EventChannel.EventSink? = null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        EventChannel(messenger, EVENTS_CHANNEL).setStreamHandler(object : EventChannel.StreamHandler {
            override fun onListen(arguments: Any?, events: EventChannel.EventSink?) {
                smsEventSink = events
            }

            override fun onCancel(arguments: Any?) {
                smsEventSink = null
            }
        })
        MethodChannel(messenger, NATIVE_CHANNEL).setMethodCallHandler { call, result ->
            when (call.method) {
                "getSimCards" -> withResult(result) {
                    activeSubscriptions().map { it.toMap() }
                }
                "sendSms" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args == null) {
                        result.error("invalid_arguments", "SMS arguments are missing.", null)
                    } else {
                        sendSms(
                            args["number"] as? String,
                            args["body"] as? String,
                            (args["subscriptionId"] as? Number)?.toInt(),
                            result,
                        )
                    }
                }
                "setTrustedNumber" -> {
                    val number = call.arguments as? String
                    getSharedPreferences("alarm_sms", Context.MODE_PRIVATE)
                        .edit().putString("trusted_number", number.orEmpty()).apply()
                    result.success(null)
                }
                "takePendingSms" -> {
                    val prefs = getSharedPreferences("alarm_sms", Context.MODE_PRIVATE)
                    val pending = prefs.getString("pending_sms", "[]") ?: "[]"
                    prefs.edit().remove("pending_sms").apply()
                    result.success(pendingSmsMaps(pending))
                }
                "clearPendingSms" -> {
                    getSharedPreferences("alarm_sms", Context.MODE_PRIVATE)
                        .edit().remove("pending_sms").apply()
                    result.success(null)
                }
                "resetLocalData" -> {
                    getSharedPreferences("alarm_sms", Context.MODE_PRIVATE)
                        .edit().clear().apply()
                    result.success(null)
                }
                "setNotificationOptions" -> {
                    val args = call.arguments as? Map<*, *>
                    if (args == null) {
                        result.error("invalid_arguments", "Notification options are missing.", null)
                    } else {
                        getSharedPreferences("alarm_sms", Context.MODE_PRIVATE).edit()
                            .putBoolean("notifications_enabled", args["enabled"] as? Boolean ?: true)
                            .putBoolean("vibrate", args["vibrate"] as? Boolean ?: true)
                            .putBoolean("sound", args["sound"] as? Boolean ?: true)
                            .apply()
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(messenger, PLUS_CHANNEL).setMethodCallHandler { call, result ->
            if (call.method != "sendSMS") {
                result.notImplemented()
            } else {
                val args = call.arguments as? Map<*, *>
                if (args == null) {
                    result.error("invalid_arguments", "SMS arguments are missing.", null)
                } else {
                    sendSms(
                        args["address"] as? String,
                        args["body"] as? String,
                        (args["subId"] as? Number)?.toInt(),
                        result,
                    )
                }
            }
        }
    }

    private fun withResult(result: MethodChannel.Result, block: () -> Any?) {
        try {
            result.success(block())
        } catch (error: SecurityException) {
            result.error("permission_denied", error.message ?: "Phone permission denied.", null)
        } catch (error: IllegalStateException) {
            result.error("sim_unavailable", error.message ?: "No active SIM subscription.", null)
        } catch (error: Exception) {
            result.error("sms_platform_error", error.message ?: "Unable to access SIM subscriptions.", null)
        }
    }

    private fun activeSubscriptions(): List<SubscriptionInfo> {
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.READ_PHONE_STATE) != PackageManager.PERMISSION_GRANTED) {
            throw SecurityException("Authorize the Phone permission to read the SIM subscriptions.")
        }
        val manager = getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE) as SubscriptionManager
        return manager.activeSubscriptionInfoList.orEmpty()
    }

    private fun SubscriptionInfo.toMap(): Map<String, Any> = mapOf(
        "subscriptionId" to subscriptionId,
        "slot" to (simSlotIndex + 1),
        "operatorName" to (carrierName?.toString()?.takeIf { it.isNotBlank() } ?: "Opérateur inconnu"),
        "displayName" to (displayName?.toString()?.takeIf { it.isNotBlank() } ?: "SIM ${simSlotIndex + 1}"),
        "ready" to (simSlotIndex >= 0),
    )

    private fun sendSms(
        number: String?,
        body: String?,
        subscriptionId: Int?,
        result: MethodChannel.Result,
    ) {
        if (number.isNullOrBlank() || body.isNullOrBlank() || subscriptionId == null || subscriptionId < 0) {
            result.error("invalid_arguments", "A phone number, message, and selected SIM are required.", null)
            return
        }
        if (ContextCompat.checkSelfPermission(this, Manifest.permission.SEND_SMS) != PackageManager.PERMISSION_GRANTED) {
            result.error("permission_denied", "Authorize SMS sending in Android settings.", null)
            return
        }
        try {
            val active = activeSubscriptions().any { it.subscriptionId == subscriptionId }
            if (!active) {
                result.error("sim_unavailable", "The selected SIM subscription is not active.", null)
                return
            }
            @Suppress("DEPRECATION")
            val manager = SmsManager.getSmsManagerForSubscriptionId(subscriptionId)
            val parts = manager.divideMessage(body)
            if (parts.size == 1) {
                manager.sendTextMessage(number, null, body, null, null)
            } else {
                manager.sendMultipartTextMessage(number, null, parts, null, null)
            }
            result.success(null)
        } catch (error: SecurityException) {
            result.error("permission_denied", error.message ?: "SMS permission denied.", null)
        } catch (error: Exception) {
            result.error("sms_send_failed", error.message ?: "Android could not send the SMS.", null)
        }
    }

    private fun pendingSmsMaps(json: String): List<Map<String, Any>> {
        return try {
            val array = org.json.JSONArray(json)
            (0 until array.length()).mapNotNull { index ->
                val item = array.optJSONObject(index) ?: return@mapNotNull null
                mapOf(
                    "address" to item.optString("address"),
                    "body" to item.optString("body"),
                    "timestamp" to item.optLong("timestamp"),
                )
            }
        } catch (_: org.json.JSONException) {
            emptyList()
        }
    }
}
