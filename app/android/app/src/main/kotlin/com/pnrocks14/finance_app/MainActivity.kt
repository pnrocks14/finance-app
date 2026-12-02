package com.pnrocks14.finance_app

import android.Manifest
import android.content.pm.PackageManager
import android.os.Bundle
import android.provider.Telephony
import android.view.WindowManager
import androidx.core.app.ActivityCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

// FlutterFragmentActivity is required by local_auth for the biometric prompt.
class MainActivity : FlutterFragmentActivity() {
    private var pendingPermission: MethodChannel.Result? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Financial data: block screenshots and screen recording, and hide
        // the app's content in the recent-apps switcher.
        window.setFlags(
            WindowManager.LayoutParams.FLAG_SECURE,
            WindowManager.LayoutParams.FLAG_SECURE,
        )
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "finance/sms")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "hasPermission" -> result.success(hasSmsPermission())
                    "requestPermission" -> requestSmsPermission(result)
                    "readBankMessages" -> {
                        if (!hasSmsPermission()) {
                            result.error("no_permission", "SMS permission not granted", null)
                            return@setMethodCallHandler
                        }
                        val since = (call.argument<Number>("sinceMillis") ?: 0).toLong()
                        val senders = call.argument<List<String>>("senders") ?: emptyList()
                        // Read off the main thread; an inbox can be large.
                        Thread {
                            val messages = try {
                                readBankMessages(since, senders.toSet())
                            } catch (e: Exception) {
                                null
                            }
                            runOnUiThread {
                                if (messages == null) {
                                    result.error("read_failed", "Couldn't read messages", null)
                                } else {
                                    result.success(messages)
                                }
                            }
                        }.start()
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun hasSmsPermission() = ContextCompat.checkSelfPermission(
        this, Manifest.permission.READ_SMS,
    ) == PackageManager.PERMISSION_GRANTED

    private fun requestSmsPermission(result: MethodChannel.Result) {
        if (hasSmsPermission()) {
            result.success(true)
            return
        }
        pendingPermission?.success(false)
        pendingPermission = result
        ActivityCompat.requestPermissions(
            this, arrayOf(Manifest.permission.READ_SMS), SMS_REQUEST,
        )
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != SMS_REQUEST) return
        pendingPermission?.success(
            grantResults.isNotEmpty() &&
                grantResults[0] == PackageManager.PERMISSION_GRANTED,
        )
        pendingPermission = null
    }

    /// Messages since [since] whose sender id contains a known bank code.
    /// Everything else stays on the phone's SMS app and never reaches Dart.
    /// Promotional senders (ending -P) are skipped.
    private fun readBankMessages(since: Long, senders: Set<String>): List<Map<String, Any>> {
        val out = mutableListOf<Map<String, Any>>()
        val split = Regex("[^A-Z0-9]")
        contentResolver.query(
            Telephony.Sms.Inbox.CONTENT_URI,
            arrayOf(Telephony.Sms.ADDRESS, Telephony.Sms.BODY, Telephony.Sms.DATE),
            "${Telephony.Sms.DATE} > ?",
            arrayOf(since.toString()),
            "${Telephony.Sms.DATE} ASC",
        )?.use { c ->
            val addr = c.getColumnIndexOrThrow(Telephony.Sms.ADDRESS)
            val body = c.getColumnIndexOrThrow(Telephony.Sms.BODY)
            val date = c.getColumnIndexOrThrow(Telephony.Sms.DATE)
            while (c.moveToNext()) {
                val address = c.getString(addr) ?: continue
                val upper = address.uppercase()
                if (upper.endsWith("-P")) continue
                if (upper.split(split).none { it in senders }) continue
                out.add(
                    mapOf(
                        "sender" to address,
                        "body" to (c.getString(body) ?: ""),
                        "date" to c.getLong(date),
                    ),
                )
            }
        }
        return out
    }

    companion object {
        private const val SMS_REQUEST = 4826
    }
}
