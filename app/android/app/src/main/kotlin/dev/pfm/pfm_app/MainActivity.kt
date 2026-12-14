package dev.pfm.pfm_app

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.view.WindowManager
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * The app screen's native side: SMS permissions, the file picker for backups (no storage
 * permission), the share sheet for message shapes and the screen-capture setting. The inbox, the database hold and notifications are
 * in [Bridge], shared with the background [SmsJob]. Nothing here logs message text or amounts.
 */
class MainActivity : FlutterFragmentActivity() {
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private var pending: MethodChannel.Result? = null
    private var pendingPath: String? = null
    private var bridge: Bridge? = null

    // RECEIVE_SMS is in the SMS group: asked with READ_SMS, it adds no second dialog.
    private val askSms = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { reply(smsAllowed()) }

    private val askNotify = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { reply(notifyAllowed()) }

    private val saveDoc = registerForActivityResult(ActivityResultContracts.CreateDocument("application/octet-stream")) { uri ->
        copy(uri) { u, path -> contentResolver.openOutputStream(u)!!.use { out -> File(path).inputStream().use { it.copyTo(out) } } }
    }

    private val saveCsv = registerForActivityResult(ActivityResultContracts.CreateDocument("text/csv")) { uri ->
        copy(uri) { u, path -> contentResolver.openOutputStream(u)!!.use { out -> File(path).inputStream().use { it.copyTo(out) } } }
    }

    private val openDoc = registerForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        copy(uri) { u, path -> contentResolver.openInputStream(u)!!.use { inp -> File(path).outputStream().use { inp.copyTo(it) } } }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val b = Bridge(applicationContext).also { bridge = it }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pfm/platform").setMethodCallHandler { call, result ->
            if (b.handle(call, result)) return@setMethodCallHandler
            when (call.method) {
                "smsAllowed" -> result.success(smsAllowed())
                "askSms" ->
                    if (smsAllowed() && granted(Manifest.permission.RECEIVE_SMS)) result.success(true)
                    else start(result, null) { askSms.launch(arrayOf(Manifest.permission.READ_SMS, Manifest.permission.RECEIVE_SMS)) }
                "askNotify" ->
                    if (notifyAllowed()) result.success(true)
                    else start(result, null) {
                        askNotify.launch(
                            if (Build.VERSION.SDK_INT >= 33) arrayOf(Manifest.permission.RECEIVE_SMS, Manifest.permission.POST_NOTIFICATIONS)
                            else arrayOf(Manifest.permission.RECEIVE_SMS),
                        )
                    }
                "saveFile" -> start(result, call.argument<String>("path")) {
                    val name = call.argument<String>("name")
                    if (name?.endsWith(".csv", ignoreCase = true) == true) saveCsv.launch(name)
                    else saveDoc.launch(name)
                }
                "openFile" -> start(result, call.argument<String>("path")) { openDoc.launch(arrayOf("*/*")) }
                // "Share message shapes": text the user has just seen, digits and names removed.
                "share" -> {
                    val send = Intent(Intent.ACTION_SEND).setType("text/plain").putExtra(Intent.EXTRA_TEXT, call.argument<String>("text"))
                    startActivity(Intent.createChooser(send, null))
                    result.success(null)
                }
                "openSettings" -> {
                    startActivity(
                        if (call.argument<String>("what") == "security") Intent(Settings.ACTION_SECURITY_SETTINGS)
                        else Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, Uri.fromParts("package", packageName, null)),
                    )
                    result.success(null)
                }
                // The owner's "Allow screenshots and screen sharing" setting (on by default).
                "secureScreen" -> {
                    if (call.argument<Boolean>("on") == false) window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
                    else window.setFlags(WindowManager.LayoutParams.FLAG_SECURE, WindowManager.LayoutParams.FLAG_SECURE)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        bridge?.close()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    private fun granted(permission: String) =
        ContextCompat.checkSelfPermission(this, permission) == PackageManager.PERMISSION_GRANTED

    private fun smsAllowed() = granted(Manifest.permission.READ_SMS)

    private fun notifyAllowed() =
        granted(Manifest.permission.RECEIVE_SMS) && NotificationManagerCompat.from(this).areNotificationsEnabled()

    private fun start(result: MethodChannel.Result, path: String?, launch: () -> Unit) {
        if (pending != null) return result.error("busy", "Another request is open", null)
        pending = result
        pendingPath = path
        launch()
    }

    private fun reply(value: Any?) {
        val r = pending
        pending = null
        pendingPath = null
        r?.success(value)
    }

    /** Copies between the picked file and an app-private file off the UI thread; true when done. */
    private fun copy(uri: Uri?, move: (Uri, String) -> Unit) {
        val path = pendingPath
        if (uri == null || path == null) return reply(false)
        io.execute {
            val ok = try {
                move(uri, path)
                true
            } catch (e: Exception) {
                false
            }
            main.post { reply(ok) }
        }
    }
}
