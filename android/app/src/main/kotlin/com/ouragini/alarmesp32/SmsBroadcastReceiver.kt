package com.ouragini.alarmesp32

import android.Manifest
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.provider.Telephony
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import org.json.JSONArray
import org.json.JSONObject

class SmsBroadcastReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
        val messages = Telephony.Sms.Intents.getMessagesFromIntent(intent)
        if (messages.isNullOrEmpty()) return

        val address = messages.firstOrNull()?.originatingAddress.orEmpty()
        val body = messages.joinToString(separator = "") { it.messageBody.orEmpty() }
        val prefs = context.getSharedPreferences("alarm_sms", Context.MODE_PRIVATE)
        val trusted = prefs.getString("trusted_number", "").orEmpty()
        if (!samePhoneNumber(address, trusted)) return

        val timestamp = messages.firstOrNull()?.timestampMillis ?: System.currentTimeMillis()
        val event = mapOf("address" to address, "body" to body, "timestamp" to timestamp)
        val sink = MainActivity.smsEventSink
        if (sink != null) {
            sink.success(event)
        } else {
            val queue = try {
                JSONArray(prefs.getString("pending_sms", "[]"))
            } catch (_: Exception) {
                JSONArray()
            }
            queue.put(JSONObject(event))
            prefs.edit().putString("pending_sms", queue.toString()).apply()
        }
        if (isAlert(body) && prefs.getBoolean("notifications_enabled", true)) {
            postAlert(context, body, prefs.getBoolean("vibrate", true), prefs.getBoolean("sound", true))
        }
    }

    private fun samePhoneNumber(received: String, trusted: String): Boolean {
        val actual = received.filter(Char::isDigit)
        val expected = trusted.filter(Char::isDigit)
        return actual.isNotEmpty() && expected.isNotEmpty() &&
            (actual.endsWith(expected) || expected.endsWith(actual))
    }

    private fun isAlert(body: String): Boolean {
        val text = body.trim().uppercase()
        return text.startsWith("SYSTEME ALARME") || text.startsWith("ALERTE SOLDE CRITIQUE")
    }

    private fun postAlert(context: Context, body: String, vibrate: Boolean, sound: Boolean) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
            ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
        ) return
        val manager = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val channelId = "$CHANNEL_ID-${if (sound) "sound" else "silent"}-${if (vibrate) "vibrate" else "quiet"}"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                channelId,
                "Alertes Alarme ESP32",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                enableVibration(vibrate)
                setSound(if (sound) android.provider.Settings.System.DEFAULT_NOTIFICATION_URI else null, null)
            }
            manager.createNotificationChannel(channel)
        }
        val launchIntent = context.packageManager.getLaunchIntentForPackage(context.packageName)
        val pendingIntent = launchIntent?.let {
            PendingIntent.getActivity(
                context,
                0,
                it,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        }
        val notification = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setContentTitle("Alerte Alarme ESP32")
            .setContentText(body)
            .setStyle(NotificationCompat.BigTextStyle().bigText(body))
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .setContentIntent(pendingIntent)
            .setVibrate(if (vibrate) longArrayOf(0, 400, 200, 400) else null)
            .setSilent(!sound)
            .build()
        try {
            NotificationManagerCompat.from(context).notify(body.hashCode(), notification)
        } catch (_: SecurityException) {
            // Permission may be revoked between checking and posting.
        }
    }

    companion object {
        private const val CHANNEL_ID = "alarm_esp32_alerts"
    }
}
