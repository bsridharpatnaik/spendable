package dev.pfm.pfm_app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Telephony
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.concurrent.Executors
import java.util.concurrent.Semaphore

/**
 * Channel calls both Flutter engines answer: the app screen (MainActivity) and the SMS job
 * (SmsJob). Rows and notification text pass through; nothing here logs message text or amounts.
 */
class Bridge(private val ctx: Context) {
    private var holding = false
    private var closed = false

    /** True if [call] was one of these. */
    fun handle(call: MethodCall, result: MethodChannel.Result): Boolean {
        when (call.method) {
            "paths" -> result.success(mapOf("files" to ctx.filesDir.path, "cache" to ctx.cacheDir.path))
            "readInbox" -> {
                val after = (call.argument<Number>("after") ?: 0).toLong()
                val limit = call.argument<Int>("limit") ?: 1000
                io.execute {
                    try {
                        val rows = readInbox(after, limit)
                        main.post { result.success(rows) }
                    } catch (e: Exception) {
                        main.post { result.error("read", e.javaClass.simpleName, null) }
                    }
                }
            }
            // One engine at a time uses the database; Dart's Store holds it for a whole job.
            "holdDb" -> Thread {
                db.acquire()
                main.post {
                    if (closed) db.release() else holding = true
                    result.success(null)
                }
            }.start()
            "releaseDb" -> {
                release()
                result.success(null)
            }
            "watchSms" -> {
                ctx.packageManager.setComponentEnabledSetting(
                    ComponentName(ctx, SmsReceiver::class.java),
                    if (call.argument<Boolean>("on") == true) PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                    else PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                    PackageManager.DONT_KILL_APP,
                )
                result.success(null)
            }
            "notify" -> {
                notify(call.argument<String>("title")!!, call.argument<String>("text")!!, call.argument<String>("lines"))
                result.success(null)
            }
            else -> return false
        }
        return true
    }

    /** The engine is going away: give the database back if it still holds it. */
    fun close() {
        closed = true
        release()
    }

    private fun release() {
        if (holding) {
            holding = false
            db.release()
        }
    }

    /** Inbox only (sent and drafts are skipped), oldest id first, after [after]. */
    private fun readInbox(after: Long, limit: Int): List<Map<String, Any?>> {
        val rows = ArrayList<Map<String, Any?>>()
        ctx.contentResolver.query(
            Telephony.Sms.Inbox.CONTENT_URI,
            arrayOf(Telephony.Sms._ID, Telephony.Sms.ADDRESS, Telephony.Sms.DATE, Telephony.Sms.BODY),
            "${Telephony.Sms._ID} > ?",
            arrayOf(after.toString()),
            "${Telephony.Sms._ID} ASC",
        )?.use { c ->
            while (rows.size < limit && c.moveToNext()) {
                rows.add(mapOf("id" to c.getLong(0), "address" to c.getString(1), "date" to c.getLong(2), "body" to c.getString(3)))
            }
        }
        return rows
    }

    /**
     * One notification, replacing the previous one. Amounts show only with the phone unlocked:
     * the lock screen gets a public version without them.
     */
    private fun notify(title: String, text: String, lines: String?) {
        val nm = NotificationManagerCompat.from(ctx)
        if (!nm.areNotificationsEnabled()) return
        if (Build.VERSION.SDK_INT >= 26) {
            ctx.getSystemService(NotificationManager::class.java).createNotificationChannel(
                NotificationChannel(CHANNEL, "New bank SMS", NotificationManager.IMPORTANCE_DEFAULT).apply {
                    lockscreenVisibility = NotificationCompat.VISIBILITY_PRIVATE
                },
            )
        }
        val open = PendingIntent.getActivity(
            ctx,
            0,
            Intent(ctx, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val public = NotificationCompat.Builder(ctx, CHANNEL)
            .setSmallIcon(R.drawable.ic_notify)
            .setContentTitle("Spendable")
            .setContentText("A new bank SMS was counted")
            .build()
        val n = NotificationCompat.Builder(ctx, CHANNEL)
            .setSmallIcon(R.drawable.ic_notify)
            .setContentTitle(title)
            .setContentText(text)
            .setStyle(NotificationCompat.BigTextStyle().bigText(if (lines == null) text else "$lines\n$text"))
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(public)
            .setContentIntent(open)
            .setAutoCancel(true)
            .build()
        try {
            nm.notify(1, n)
        } catch (e: SecurityException) {
            // Notifications were turned off in the phone's settings meanwhile.
        }
    }

    companion object {
        private const val CHANNEL = "spends"
        private val db = Semaphore(1)
        private val io = Executors.newSingleThreadExecutor()
        private val main = Handler(Looper.getMainLooper())
    }
}
