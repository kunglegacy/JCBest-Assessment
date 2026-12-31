package com.example.jc_appraisal_app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import androidx.core.app.NotificationCompat

/**
 * Automatically triggered by Android immediately after an in-place APK update
 * completes (`android.intent.action.MY_PACKAGE_REPLACED`).
 *
 * Attempts to relaunch the app directly, and always posts a high-priority
 * fallback notification because Android 10+ may restrict background activity
 * starts.
 */
class AppUpdateReceiver : BroadcastReceiver() {
    companion object {
        const val CHANNEL_ID = "jc_appraisal_app_updates"
        const val CHANNEL_NAME = "App Updates"
        private const val UPDATE_NOTIFICATION_ID = 9401

        fun ensureChannel(context: Context) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val mgr = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                if (mgr.getNotificationChannel(CHANNEL_ID) == null) {
                    val channel = NotificationChannel(
                        CHANNEL_ID,
                        CHANNEL_NAME,
                        NotificationManager.IMPORTANCE_HIGH,
                    ).apply {
                        description = "Notifications when an app update finishes installing"
                        enableVibration(true)
                        setShowBadge(true)
                    }
                    mgr.createNotificationChannel(channel)
                }
            }
        }
    }

    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Intent.ACTION_MY_PACKAGE_REPLACED) return

        val launchIntent = context.packageManager
            .getLaunchIntentForPackage(context.packageName)
            ?.apply {
                addFlags(
                    Intent.FLAG_ACTIVITY_NEW_TASK or
                        Intent.FLAG_ACTIVITY_CLEAR_TASK or
                        Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED
                )
            } ?: return

        // Always post a high-priority fallback notification for Android 10+ background restrictions
        try {
            ensureChannel(context)
            val pendingFlags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            val pendingIntent = PendingIntent.getActivity(
                context,
                UPDATE_NOTIFICATION_ID,
                launchIntent,
                pendingFlags,
            )

            val notification = NotificationCompat.Builder(context, CHANNEL_ID)
                .setSmallIcon(context.applicationInfo.icon)
                .setContentTitle("Update Complete — Tap to Open")
                .setContentText("JC-BEST Appraisal has been updated to the latest version.")
                .setPriority(NotificationCompat.PRIORITY_HIGH)
                .setCategory(NotificationCompat.CATEGORY_STATUS)
                .setAutoCancel(true)
                .setContentIntent(pendingIntent)
                .build()

            val mgr = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            mgr.notify(UPDATE_NOTIFICATION_ID, notification)
        } catch (_: Exception) {
            // Notification permission may be disabled; still attempt relaunch below.
        }

        // Attempt direct foreground relaunch
        try {
            context.startActivity(launchIntent)
        } catch (_: Exception) {
            // Android 10+ blocked background activity start; user can tap the notification.
        }
    }
}
