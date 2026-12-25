package com.videodownloader.video_downloader

import android.content.ContentValues
import android.content.Intent
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Environment
import android.provider.MediaStore
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream

class MainActivity : FlutterActivity() {
    private val channelName = "com.videodownloader/native"
    private var methodChannel: MethodChannel? = null
    private var pendingSharedText: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        extractSharedText(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val text = extractSharedText(intent)
        if (!text.isNullOrBlank()) {
            methodChannel?.invokeMethod("onSharedText", text)
            pendingSharedText = null
        }
    }

    private fun extractSharedText(intent: Intent?): String? {
        if (intent?.action == Intent.ACTION_SEND && intent.type?.startsWith("text/") == true) {
            val shared = intent.getStringExtra(Intent.EXTRA_TEXT)?.trim()
            if (!shared.isNullOrBlank()) {
                pendingSharedText = shared
                return shared
            }
        }
        return null
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        methodChannel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        methodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialSharedText" -> {
                    val value = pendingSharedText
                    pendingSharedText = null
                    result.success(value)
                }

                "saveToPublicStorage" -> {
                    val tempPath = call.argument<String>("tempPath")
                    val fileName = call.argument<String>("fileName") ?: "media.mp4"
                    val mimeType = call.argument<String>("mimeType") ?: "video/mp4"
                    val kind = call.argument<String>("kind") ?: "video"
                    if (tempPath.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "tempPath is required", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val saved = saveToPublicStorage(tempPath, fileName, mimeType, kind)
                        result.success(saved)
                    } catch (e: Exception) {
                        result.error("SAVE_FAILED", e.message ?: "Failed to save file", null)
                    }
                }

                "openFile" -> {
                    val uriStr = call.argument<String>("uri")
                    val mimeType = call.argument<String>("mimeType") ?: "*/*"
                    if (uriStr.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "uri is required", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val uri = resolveShareableUri(uriStr)
                        val intent = Intent(Intent.ACTION_VIEW).apply {
                            setDataAndType(uri, mimeType)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        startActivity(Intent.createChooser(intent, "فتح باستخدام"))
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("OPEN_FAILED", e.message ?: "Failed to open file", null)
                    }
                }

                "shareFile" -> {
                    val uriStr = call.argument<String>("uri")
                    val mimeType = call.argument<String>("mimeType") ?: "*/*"
                    val title = call.argument<String>("title") ?: "مشاركة الملف"
                    if (uriStr.isNullOrBlank()) {
                        result.error("INVALID_ARGS", "uri is required", null)
                        return@setMethodCallHandler
                    }
                    try {
                        val uri = resolveShareableUri(uriStr)
                        val intent = Intent(Intent.ACTION_SEND).apply {
                            type = mimeType
                            putExtra(Intent.EXTRA_STREAM, uri)
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        startActivity(Intent.createChooser(intent, title))
                        result.success(true)
                    } catch (e: Exception) {
                        result.error("SHARE_FAILED", e.message ?: "Failed to share file", null)
                    }
                }

                "deleteMedia" -> {
                    val uriStr = call.argument<String>("uri")
                    if (uriStr.isNullOrBlank()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    try {
                        if (uriStr.startsWith("content://")) {
                            contentResolver.delete(Uri.parse(uriStr), null, null)
                        } else {
                            val file = File(uriStr)
                            if (file.exists()) file.delete()
                        }
                        result.success(true)
                    } catch (_: Exception) {
                        result.success(false)
                    }
                }

                else -> result.notImplemented()
            }
        }
    }

    private fun resolveShareableUri(uriStr: String): Uri {
        return if (uriStr.startsWith("content://")) {
            Uri.parse(uriStr)
        } else {
            val file = File(uriStr)
            FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        }
    }

    private fun saveToPublicStorage(
        tempPath: String,
        fileName: String,
        mimeType: String,
        kind: String,
    ): Map<String, String> {
        val srcFile = File(tempPath)
        if (!srcFile.exists()) {
            throw IllegalStateException("Temporary file not found")
        }

        val subFolder = "VideoDownloader"
        val (baseDirName, collection) = when (kind) {
            "audio" -> Pair(
                Environment.DIRECTORY_MUSIC,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    MediaStore.Audio.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                } else {
                    MediaStore.Audio.Media.EXTERNAL_CONTENT_URI
                }
            )
            "image" -> Pair(
                Environment.DIRECTORY_PICTURES,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                } else {
                    MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                }
            )
            else -> Pair(
                Environment.DIRECTORY_MOVIES,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
                } else {
                    MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                }
            )
        }

        val safeName = fileName.replace(Regex("[\\\\/:*?\"<>|]"), "_").trim().ifBlank { "media.mp4" }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val relativePath = "$baseDirName/$subFolder"
            val values = ContentValues().apply {
                put(MediaStore.MediaColumns.DISPLAY_NAME, safeName)
                put(MediaStore.MediaColumns.MIME_TYPE, mimeType)
                put(MediaStore.MediaColumns.RELATIVE_PATH, relativePath)
                put(MediaStore.MediaColumns.IS_PENDING, 1)
            }
            val itemUri = contentResolver.insert(collection, values)
                ?: throw IllegalStateException("Could not create MediaStore entry")

            try {
                contentResolver.openOutputStream(itemUri)?.use { out ->
                    FileInputStream(srcFile).use { input ->
                        input.copyTo(out)
                    }
                } ?: throw IllegalStateException("Could not open output stream")

                val doneValues = ContentValues().apply {
                    put(MediaStore.MediaColumns.IS_PENDING, 0)
                }
                contentResolver.update(itemUri, doneValues, null, null)
            } catch (e: Exception) {
                contentResolver.delete(itemUri, null, null)
                throw e
            } finally {
                srcFile.delete()
            }

            return mapOf(
                "uri" to itemUri.toString(),
                "displayPath" to "$relativePath/$safeName",
            )
        } else {
            @Suppress("DEPRECATION")
            val dir = File(Environment.getExternalStoragePublicDirectory(baseDirName), subFolder)
            if (!dir.exists()) dir.mkdirs()
            var dest = File(dir, safeName)
            var counter = 1
            val dot = safeName.lastIndexOf('.')
            val stem = if (dot > 0) safeName.substring(0, dot) else safeName
            val ext = if (dot > 0) safeName.substring(dot) else ""
            while (dest.exists()) {
                dest = File(dir, "${stem}_$counter$ext")
                counter++
            }
            FileInputStream(srcFile).use { input ->
                FileOutputStream(dest).use { out ->
                    input.copyTo(out)
                }
            }
            srcFile.delete()
            MediaScannerConnection.scanFile(this, arrayOf(dest.absolutePath), arrayOf(mimeType), null)
            return mapOf(
                "uri" to dest.absolutePath,
                "displayPath" to "$baseDirName/$subFolder/${dest.name}",
            )
        }
    }
}
