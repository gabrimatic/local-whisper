// SPDX-License-Identifier: LicenseRef-PolyForm-Strict-1.0.0
// Copyright (c) 2025-2026 Soroush Yousefpour. All rights reserved.

package info.gabrimatic.localwhisper

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder
import androidx.core.app.NotificationCompat
import androidx.core.app.ServiceCompat
import androidx.core.content.ContextCompat

/// Keeps the app process in the foreground while a stopped recording is
/// transcribed, so Android does not kill the work once the app is in the
/// background. It runs only for the length of one transcription, with an
/// ongoing notification. Without notification permission the notification
/// is hidden, but the service still protects the work.
class TranscriptionService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(
        intent: Intent?,
        flags: Int,
        startId: Int,
    ): Int {
        try {
            // Called directly: ServiceCompat drops types newer than the
            // androidx version knows, which Android then refuses as "none".
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION_ID, notification(), serviceType())
            } else {
                startForeground(NOTIFICATION_ID, notification())
            }
        } catch (_: Exception) {
            // The system refused the foreground start; the transcription
            // carries on as an ordinary background task.
            stopSelf()
            return START_NOT_STICKY
        }
        running = this
        // A transcription can finish before the service has started; the
        // service then ends right after entering the foreground, because
        // stopping one that has not called startForeground crashes the app.
        if (activeToken == 0) finish()
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        if (running === this) running = null
        super.onDestroy()
    }

    private fun finish() {
        if (running === this) running = null
        ServiceCompat.stopForeground(this, ServiceCompat.STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    // Android 15 and later end long foreground work after their time limit.
    override fun onTimeout(
        startId: Int,
        fgsType: Int,
    ) {
        finish()
    }

    // Swiping the app away ends the Flutter engine that does the work, so
    // there is nothing left to keep alive.
    override fun onTaskRemoved(rootIntent: Intent?) {
        finish()
    }

    private fun serviceType(): Int =
        when {
            Build.VERSION.SDK_INT >= 35 -> ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROCESSING
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q -> ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            else -> 0
        }

    private fun notification(): android.app.Notification {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, "Transcription", NotificationManager.IMPORTANCE_LOW).apply {
                    description = "Shows while a recording is turned into text."
                    setShowBadge(false)
                },
            )
        }
        val open =
            PendingIntent.getActivity(
                this,
                0,
                Intent(this, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
        return NotificationCompat
            .Builder(this, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_transcription)
            .setContentTitle("Transcribing your recording")
            .setContentText("The text is saved in Local Whisper when it is ready.")
            .setContentIntent(open)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
            .build()
    }

    companion object {
        private const val CHANNEL_ID = "transcription"
        private const val NOTIFICATION_ID = 4418
        private var lastToken = 0
        private var activeToken = 0
        private var running: TranscriptionService? = null

        /// Starts the service and returns a token for [stop], or null when
        /// Android does not allow it right now (for example a start from the
        /// background); the work then runs as it did before.
        fun start(context: Context): Int? =
            try {
                ContextCompat.startForegroundService(
                    context,
                    Intent(context, TranscriptionService::class.java),
                )
                lastToken += 1
                activeToken = lastToken
                activeToken
            } catch (_: Exception) {
                null
            }

        /// Ends the service when [token] is the latest start; an older
        /// transcription that ends late leaves a newer one protected.
        fun stop(token: Int?) {
            if (token == null || token != activeToken) return
            stopAll()
        }

        fun stopAll() {
            activeToken = 0
            running?.finish()
        }
    }
}
