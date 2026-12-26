package top.k4le.nio_radio

import android.Manifest
import android.content.ClipData
import android.content.Intent
import androidx.core.content.FileProvider
import java.io.File
import kotlin.concurrent.thread
import android.provider.CalendarContract
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import android.os.Build
import android.os.Bundle
import com.ryanheise.audioservice.AudioServiceActivity

class MainActivity : AudioServiceActivity() {
    private lateinit var actions: MethodChannel
    private var pendingLink: String? = null
    private var listening = false
    private var pendingSave: Pair<ByteArray, MethodChannel.Result>? = null
    private val saveReportRequest = 4101

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.action != Intent.ACTION_VIEW) return
        if (listening) actions.invokeMethod("link", intent.dataString)
        else pendingLink = intent.dataString
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        actions = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "top.k4le.nio_radio/actions")
        actions.setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "initialLink" -> {
                            listening = true
                            result.success(pendingLink)
                            pendingLink = null
                            return@setMethodCallHandler
                        }
                        "share" -> {
                            val send = Intent(Intent.ACTION_SEND).apply {
                                type = "text/plain"
                                putExtra(Intent.EXTRA_TEXT, call.argument<String>("text"))
                            }
                            startActivity(Intent.createChooser(send, "分享节目"))
                        }
                        "saveReport", "shareReport" -> {
                            val name = "NIO-Radio-${call.argument<Int>("year")!!}.png"
                            val bytes = call.argument<ByteArray>("png")!!
                            if (call.method == "saveReport") {
                                check(pendingSave == null)
                                val create = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                                    addCategory(Intent.CATEGORY_OPENABLE)
                                    type = "image/png"
                                    putExtra(Intent.EXTRA_TITLE, name)
                                }
                                startActivityForResult(create, saveReportRequest)
                                pendingSave = bytes to result
                                return@setMethodCallHandler
                            }
                            val folder = File(cacheDir, "reports").apply { mkdirs() }
                            val file = File(folder, name)
                            file.writeBytes(bytes)
                            val uri = FileProvider.getUriForFile(this, "$packageName.reports", file)
                            val send = Intent(Intent.ACTION_SEND).apply {
                                type = "image/png"
                                putExtra(Intent.EXTRA_STREAM, uri)
                                clipData = ClipData.newRawUri(name, uri)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivity(Intent.createChooser(send, "分享年度报告"))
                        }
                        "calendar" -> {
                            val intent = Intent(Intent.ACTION_INSERT, CalendarContract.Events.CONTENT_URI).apply {
                                putExtra(CalendarContract.Events.TITLE, call.argument<String>("title"))
                                putExtra(CalendarContract.Events.HAS_ALARM, true)
                                putExtra(CalendarContract.EXTRA_EVENT_BEGIN_TIME, call.argument<Number>("start")!!.toLong())
                                call.argument<Number>("end")?.let { putExtra(CalendarContract.EXTRA_EVENT_END_TIME, it.toLong()) }
                            }
                            startActivity(intent)
                        }
                        else -> return@setMethodCallHandler result.notImplemented()
                    }
                    result.success(null)
                } catch (error: Exception) {
                    result.error("action_failed", error.message, null)
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != saveReportRequest) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val (bytes, result) = pendingSave ?: return
        pendingSave = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) {
            result.success(false)
            return
        }
        thread {
            try {
                checkNotNull(contentResolver.openOutputStream(uri)).use { it.write(bytes) }
                result.success(true)
            } catch (error: Exception) {
                result.error("save_failed", error.message, null)
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        if (savedInstanceState == null && intent.action == Intent.ACTION_VIEW) pendingLink = intent.dataString
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= 33 &&
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), 1)
        }
    }
}
