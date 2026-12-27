package com.example.inem_application

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    private val shareChannelName = "com.example.inem_application/share"
    private var shareChannel: MethodChannel? = null
    private var pendingSharedData: Map<String, Any>? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        handleIncomingIntent(intent, deliverImmediately = false)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        shareChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, shareChannelName)
        shareChannel?.setMethodCallHandler { call, result ->
            if (call.method == "getInitialSharedData") {
                val data = pendingSharedData
                pendingSharedData = null
                result.success(data)
            } else {
                result.notImplemented()
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleIncomingIntent(intent, deliverImmediately = true)
    }

    private fun handleIncomingIntent(intent: Intent?, deliverImmediately: Boolean) {
        if (intent == null) return
        val action = intent.action ?: return
        val type = intent.type ?: return

        val payload: Map<String, Any>? = when {
            action == Intent.ACTION_SEND && type.startsWith("text/") -> {
                val text = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()
                if (!text.isNullOrEmpty()) {
                    mapOf("type" to "text", "text" to text)
                } else {
                    null
                }
            }
            action == Intent.ACTION_SEND && type.startsWith("image/") -> {
                val uri = getSingleUri(intent)
                val path = uri?.let { copyUriToCache(it, "img", "jpg") }
                if (path != null) {
                    mapOf("type" to "images", "paths" to listOf(path))
                } else {
                    null
                }
            }
            action == Intent.ACTION_SEND_MULTIPLE && type.startsWith("image/") -> {
                val uris = getMultipleUris(intent)
                val paths = uris.mapNotNull { copyUriToCache(it, "img", "jpg") }
                if (paths.isNotEmpty()) {
                    mapOf("type" to "images", "paths" to paths)
                } else {
                    null
                }
            }
            action == Intent.ACTION_SEND && type.startsWith("video/") -> {
                val uri = getSingleUri(intent)
                val path = uri?.let { copyUriToCache(it, "vid", "mp4") }
                if (path != null) {
                    mapOf("type" to "video", "paths" to listOf(path))
                } else {
                    null
                }
            }
            else -> null
        }

        if (payload != null) {
            if (deliverImmediately && shareChannel != null) {
                pendingSharedData = null
                shareChannel?.invokeMethod("onSharedData", payload)
            } else {
                pendingSharedData = payload
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun getSingleUri(intent: Intent): Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }
    }

    @Suppress("DEPRECATION")
    private fun getMultipleUris(intent: Intent): List<Uri> {
        val list = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM)
        }
        return list?.filterNotNull() ?: emptyList()
    }

    private fun copyUriToCache(uri: Uri, prefix: String, fallbackExt: String): String? {
        return try {
            val mimeType = contentResolver.getType(uri)
            val displayName = resolveDisplayName(uri)
            val extFromName = displayName?.substringAfterLast('.', "")?.lowercase()
            val extFromMime = mimeType?.let { MimeTypeMap.getSingleton().getExtensionFromMimeType(it) }?.lowercase()
            val safeExt = when {
                !extFromName.isNullOrEmpty() && extFromName.length <= 5 -> extFromName
                !extFromMime.isNullOrEmpty() -> extFromMime
                else -> fallbackExt
            }
            val safeBase = (displayName?.substringBeforeLast('.') ?: "${prefix}_${System.currentTimeMillis()}")
                .replace(Regex("[^a-zA-Z0-9._-]"), "_")
                .take(40)
            val dir = File(cacheDir, "shared_media")
            if (!dir.exists()) dir.mkdirs()
            val outFile = File(dir, "${System.currentTimeMillis()}_${safeBase}.$safeExt")

            contentResolver.openInputStream(uri)?.use { input ->
                FileOutputStream(outFile).use { output ->
                    input.copyTo(output)
                }
            } ?: return null

            if (outFile.exists() && outFile.length() > 0) outFile.absolutePath else null
        } catch (_: Exception) {
            null
        }
    }

    private fun resolveDisplayName(uri: Uri): String? {
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) cursor.getString(idx) else null
                } else {
                    null
                }
            }
        } catch (_: Exception) {
            null
        }
    }
}
