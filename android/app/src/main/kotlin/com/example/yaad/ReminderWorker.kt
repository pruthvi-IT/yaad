package com.example.yaad

import android.annotation.SuppressLint
import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Context
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.work.CoroutineWorker
import androidx.work.WorkerParameters

class ReminderWorker(
    context: Context,
    params: WorkerParameters,
) : CoroutineWorker(context, params) {

    @SuppressLint("MissingPermission")
    override suspend fun doWork(): Result {
        val manager = NotificationManagerCompat.from(applicationContext)
        val systemManager =
            applicationContext.getSystemService(NotificationManager::class.java)
        systemManager.createNotificationChannel(
            NotificationChannel(
                "reminders",
                "Reminders",
                NotificationManager.IMPORTANCE_HIGH,
            )
        )

        if (manager.areNotificationsEnabled()) {
            val notification = NotificationCompat.Builder(applicationContext, "reminders")
                .setSmallIcon(android.R.drawable.ic_popup_reminder)
                .setContentTitle("Yaad")
                .setContentText(inputData.getString("message") ?: "Reminder")
                .setAutoCancel(true)
                .build()
            manager.notify(id.hashCode(), notification)
        }
        return Result.success()
    }
}
