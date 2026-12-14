package dev.pfm.pfm_app

import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.BroadcastReceiver
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Telephony
import androidx.core.app.NotificationManagerCompat
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/**
 * A new SMS arrived (RECEIVE_SMS). Only the owner's notification setting turns this receiver on
 * (Bridge "watchSms"). It reads nothing itself: it starts [SmsJob], and the Dart engine reads the
 * inbox as it does when the app opens. SMS arriving while a job runs make it read again once.
 */
class SmsReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (intent.action != Telephony.Sms.Intents.SMS_RECEIVED_ACTION) return
        if (!NotificationManagerCompat.from(context).areNotificationsEnabled()) return
        SmsJob.start(context)
    }
}

/** Runs Dart's `smsArrived` (main.dart) in a Flutter engine of its own, then ends. */
class SmsJob : JobService() {
    /** One job's engine; [end] may be called twice (the job ends and the phone stops it). */
    private class Run(val engine: FlutterEngine, val bridge: Bridge) {
        private var ended = false
        fun end() {
            if (ended) return
            ended = true
            bridge.close()
            engine.destroy()
        }
    }

    private var run: Run? = null

    override fun onStartJob(params: JobParameters): Boolean {
        running = true
        again = false
        val r = Run(FlutterEngine(applicationContext), Bridge(applicationContext))
        MethodChannel(r.engine.dartExecutor.binaryMessenger, "pfm/platform").setMethodCallHandler { call, result ->
            when {
                call.method == "jobMore" -> {
                    val more = again
                    again = false
                    result.success(more)
                    if (!more) {
                        running = false // an SMS from now on starts a new job
                        jobFinished(params, false)
                        Handler(Looper.getMainLooper()).post { r.end() } // not from inside its own call
                    }
                }
                !r.bridge.handle(call, result) -> result.notImplemented()
            }
        }
        r.engine.dartExecutor.executeDartEntrypoint(
            DartExecutor.DartEntrypoint(FlutterInjector.instance().flutterLoader().findAppBundlePath(), "smsArrived"),
        )
        run = r
        return true
    }

    /** The phone stopped the job early. Not retried: the next open reads the same SMS. */
    override fun onStopJob(params: JobParameters): Boolean {
        running = false
        run?.end()
        return false
    }

    companion object {
        private const val ID = 1

        // Main thread only: the receiver, the job's channel and its end all run there.
        private var running = false
        private var again = false

        fun start(context: Context) {
            if (running) {
                again = true
                return
            }
            val scheduler = context.getSystemService(JobScheduler::class.java)
            val job = JobInfo.Builder(ID, ComponentName(context, SmsJob::class.java))
            // Expedited: runs at once, even in Doze, within the system's quota; else as soon as allowed.
            if (Build.VERSION.SDK_INT >= 31 &&
                scheduler.schedule(job.setExpedited(true).build()) == JobScheduler.RESULT_SUCCESS
            ) {
                return
            }
            if (Build.VERSION.SDK_INT >= 31) job.setExpedited(false)
            scheduler.schedule(job.build())
        }
    }
}
