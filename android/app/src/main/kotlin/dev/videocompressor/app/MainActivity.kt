package dev.videocompressor.app

import android.Manifest
import android.app.Activity
import android.content.ClipData
import android.content.ClipboardManager
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import androidx.core.app.ActivityCompat
import androidx.core.content.FileProvider
import com.yausername.ffmpeg.FFmpeg
import com.yausername.youtubedl_android.YoutubeDL
import com.yausername.youtubedl_android.YoutubeDLRequest
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val channelName = "videocompressor/native"
    private val requestPickVideo = 4101
    private val requestStoragePermission = 4102
    private var pendingPickResult: MethodChannel.Result? = null
    private var pendingStorageResult: MethodChannel.Result? = null
    private var storageRequestPending = false

    private lateinit var channel: MethodChannel
    private val ytExecutor = Executors.newCachedThreadPool()
    private val mainHandler = Handler(Looper.getMainLooper())
    private val ytInitLock = Any()
    @Volatile
    private var ytReady = false

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel.setMethodCallHandler { call, result ->
                try {
                    when (call.method) {
                        "getNativeLibraryDir" -> result.success(applicationInfo.nativeLibraryDir)
                        "pickVideo" -> pickVideo(result)
                        "hasAllFilesAccess" -> result.success(hasStorageAccess())
                        "isEmulator" -> result.success(isEmulator())
                        "requestAllFilesAccess" -> requestStorageAccess(result)
                        "ytdlpInit" -> ytDlpInitAsync(result)
                        "ytdlpExecute" -> {
                            val args = call.argument<List<String>>("args")
                            val taskId = call.argument<String>("taskId")
                            if (args == null) {
                                result.error("bad_args", "args is missing", null)
                            } else {
                                ytDlpExecuteAsync(args, taskId, result)
                            }
                        }
                        "ytdlpCancel" -> {
                            val taskId = call.argument<String>("taskId") ?: ""
                            val cancelled = try {
                                YoutubeDL.getInstance().destroyProcessById(taskId)
                            } catch (_: Exception) {
                                false
                            }
                            result.success(cancelled)
                        }
                        "copyFileToClipboard" -> {
                            val path = call.argument<String>("path")
                            val name = call.argument<String>("name") ?: "Video"
                            if (path == null) {
                                result.success(false)
                            } else {
                                result.success(copyFileToClipboard(path, name))
                            }
                        }
                        "saveVideoToPictures" -> {
                            val path = call.argument<String>("path")
                            val name = call.argument<String>("name") ?: "video.mp4"
                            if (path == null) {
                                result.error("bad_args", "path is missing", null)
                            } else {
                                saveVideoToPicturesAsync(path, name, result)
                            }
                        }
                        "shareFile" -> {
                            val path = call.argument<String>("path")
                            if (path == null) {
                                result.success(false)
                            } else {
                                result.success(shareFile(path))
                            }
                        }
                        "openFile" -> {
                            val path = call.argument<String>("path")
                            if (path == null) {
                                result.success(false)
                            } else {
                                result.success(openFile(path))
                            }
                        }
                        else -> result.notImplemented()
                    }
                } catch (error: Exception) {
                    result.error("android_error", error.message, null)
                }
            }
    }

    private fun isEmulator(): Boolean {
        val fingerprint = Build.FINGERPRINT.lowercase()
        val model = Build.MODEL.lowercase()
        val product = Build.PRODUCT.lowercase()
        val hardware = Build.HARDWARE.lowercase()
        return fingerprint.startsWith("generic") ||
            fingerprint.contains("emulator") ||
            model.contains("emulator") ||
            model.contains("sdk_gphone") ||
            product.contains("sdk") ||
            product.contains("emulator") ||
            hardware.contains("goldfish") ||
            hardware.contains("ranchu")
    }

    private fun hasStorageAccess(): Boolean {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            return Environment.isExternalStorageManager()
        }
        return checkSelfPermission(Manifest.permission.READ_EXTERNAL_STORAGE) == PackageManager.PERMISSION_GRANTED
    }

    private fun requestStorageAccess(result: MethodChannel.Result) {
        if (hasStorageAccess()) {
            result.success(true)
            return
        }
        if (pendingStorageResult != null) {
            result.error("busy", "A storage permission request is already open", null)
            return
        }
        pendingStorageResult = result
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            try {
                storageRequestPending = true
                val intent = Intent(
                    Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                    Uri.parse("package:$packageName")
                )
                startActivity(intent)
            } catch (error: Exception) {
                try {
                    startActivity(Intent(Settings.ACTION_MANAGE_ALL_FILES_ACCESS_PERMISSION))
                } catch (fallbackError: Exception) {
                    storageRequestPending = false
                    pendingStorageResult = null
                    result.success(false)
                }
            }
        } else {
            ActivityCompat.requestPermissions(
                this,
                arrayOf(
                    Manifest.permission.READ_EXTERNAL_STORAGE,
                    Manifest.permission.WRITE_EXTERNAL_STORAGE
                ),
                requestStoragePermission
            )
        }
    }

    override fun onResume() {
        super.onResume()
        if (storageRequestPending) {
            storageRequestPending = false
            val result = pendingStorageResult
            pendingStorageResult = null
            mainHandler.postDelayed({ result?.success(hasStorageAccess()) }, 200)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != requestStoragePermission) return
        val result = pendingStorageResult
        pendingStorageResult = null
        result?.success(hasStorageAccess())
    }

    private fun ensureYtReady() {
        synchronized(ytInitLock) {
            if (ytReady) return
            YoutubeDL.getInstance().init(applicationContext)
            FFmpeg.getInstance().init(applicationContext)
            ytReady = true
        }
    }

    private fun ytDlpInitAsync(result: MethodChannel.Result) {
        ytExecutor.execute {
            try {
                ensureYtReady()
                var update = "not-attempted"
                try {
                    update = YoutubeDL.getInstance()
                        .updateYoutubeDL(applicationContext, YoutubeDL.UpdateChannel.STABLE)
                        ?.name ?: "unknown"
                } catch (error: Exception) {
                    update = "failed: ${error.message}"
                }
                val version = try {
                    YoutubeDL.getInstance().version(applicationContext) ?: "unknown"
                } catch (_: Exception) {
                    "unknown"
                }
                mainHandler.post {
                    result.success(mapOf("version" to version, "update" to update))
                }
            } catch (error: Exception) {
                mainHandler.post {
                    result.error("ytdlp_init_failed", error.message ?: error.javaClass.simpleName, null)
                }
            }
        }
    }

    private fun parseYoutubeDlRequest(args: List<String>): YoutubeDLRequest {
        val urlIndex = args.indexOfLast { it.startsWith("http://") || it.startsWith("https://") }
        if (urlIndex < 0) throw IllegalArgumentException("YouTube URL is missing")
        val request = YoutubeDLRequest(args[urlIndex])
        var i = 0
        while (i < urlIndex) {
            val token = args[i]
            if (!token.startsWith("-")) {
                i++
                continue
            }
            val next = if (i + 1 < urlIndex) args[i + 1] else null
            if (next != null && !next.startsWith("-")) {
                request.addOption(token, next)
                i += 2
            } else {
                request.addOption(token)
                i++
            }
        }
        return request
    }

    private fun ytDlpExecuteAsync(args: List<String>, taskId: String?, result: MethodChannel.Result) {
        ytExecutor.execute {
            try {
                ensureYtReady()
                val request = parseYoutubeDlRequest(args)
                val response = if (taskId != null) {
                    YoutubeDL.getInstance().execute(request, taskId) { progress, eta, line ->
                        mainHandler.post {
                            if (::channel.isInitialized) {
                                try {
                                    channel.invokeMethod(
                                        "ytdlpEvent",
                                        mapOf(
                                            "taskId" to taskId,
                                            "progress" to progress.toDouble(),
                                            "eta" to eta,
                                            "line" to line
                                        )
                                    )
                                } catch (_: Exception) {
                                }
                            }
                        }
                    }
                } else {
                    YoutubeDL.getInstance().execute(request)
                }
                mainHandler.post {
                    result.success(
                        mapOf(
                            "exitCode" to response.exitCode,
                            "stdout" to response.out,
                            "stderr" to response.err
                        )
                    )
                }
            } catch (error: YoutubeDL.CanceledException) {
                mainHandler.post {
                    result.success(mapOf("exitCode" to 130, "stdout" to "", "stderr" to "cancelled"))
                }
            } catch (error: Exception) {
                mainHandler.post {
                    result.error("ytdlp_error", error.message ?: error.javaClass.simpleName, null)
                }
            }
        }
    }

    private fun pickVideo(result: MethodChannel.Result) {
        if (pendingPickResult != null) {
            result.error("busy", "A picker is already open", null)
            return
        }
        pendingPickResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
            addCategory(Intent.CATEGORY_OPENABLE)
            type = "video/*"
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        try {
            startActivityForResult(intent, requestPickVideo)
        } catch (error: Exception) {
            pendingPickResult = null
            result.error("pick_failed", error.message, null)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != requestPickVideo) return
        val result = pendingPickResult ?: return
        pendingPickResult = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        Thread {
            try {
                val file = copyPickedUriToCache(uri)
                runOnUiThread { result.success(file.absolutePath) }
            } catch (error: Exception) {
                runOnUiThread { result.error("pick_failed", error.message, null) }
            }
        }.start()
    }

    private fun displayNameFor(uri: Uri): String {
        try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val index = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (index >= 0) {
                            val value = cursor.getString(index)
                            if (!value.isNullOrBlank()) return value
                        }
                    }
                }
        } catch (_: Exception) {}
        return "video.mp4"
    }

    private fun copyPickedUriToCache(uri: Uri): File {
        val name = sanitizeFileName(displayNameFor(uri))
        val dir = File(cacheDir, "picked/${System.currentTimeMillis()}")
        if (!dir.exists() && !dir.mkdirs()) {
            throw IllegalStateException("Cannot create cache folder")
        }
        val target = File(dir, name)
        contentResolver.openInputStream(uri)?.use { input ->
            FileOutputStream(target).use { output -> input.copyTo(output) }
        } ?: throw IllegalStateException("Cannot open the selected video")
        return target
    }

    private fun contentUriFor(path: String): Uri {
        val file = File(path)
        return FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
    }

    private fun mimeFor(path: String): String {
        return when (path.substringAfterLast('.', "").lowercase()) {
            "mp4", "m4v" -> "video/mp4"
            "webm" -> "video/webm"
            "mkv" -> "video/x-matroska"
            "mov" -> "video/quicktime"
            else -> "video/*"
        }
    }

    private fun copyFileToClipboard(path: String, name: String): Boolean {
        val file = File(path)
        if (!file.exists()) return false
        val uri = contentUriFor(path)
        val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = ClipData.newUri(contentResolver, name, uri)
        clipboard.setPrimaryClip(clip)
        return true
    }

    private fun saveVideoToPicturesAsync(path: String, name: String, result: MethodChannel.Result) {
        Thread {
            try {
                val saved = saveVideoToPictures(path, name)
                runOnUiThread { result.success(saved) }
            } catch (error: Exception) {
                runOnUiThread { result.error("save_failed", error.message, null) }
            }
        }.start()
    }

    private fun sanitizeFileName(name: String): String {
        val cleaned = name.replace(Regex("[\\\\/:*?\"<>|\\x00-\\x1F]"), "_").trim()
        return if (cleaned.isEmpty()) "video.mp4" else cleaned
    }

    private fun saveVideoToPictures(path: String, rawName: String): String {
        val source = File(path)
        if (!source.exists()) throw IllegalStateException("Source file is missing")
        val name = sanitizeFileName(rawName)
        val relativeFolder = "${Environment.DIRECTORY_PICTURES}/VideoCompressor"
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val values = ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME, name)
                put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                put(MediaStore.Video.Media.RELATIVE_PATH, relativeFolder)
                put(MediaStore.Video.Media.IS_PENDING, 1)
            }
            val collection = MediaStore.Video.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY)
            val uri = contentResolver.insert(collection, values)
                ?: throw IllegalStateException("MediaStore insert failed")
            try {
                contentResolver.openOutputStream(uri)?.use { out ->
                    FileInputStream(source).use { input -> input.copyTo(out) }
                } ?: throw IllegalStateException("Cannot open MediaStore output")
                val done = ContentValues().apply {
                    put(MediaStore.Video.Media.IS_PENDING, 0)
                }
                contentResolver.update(uri, done, null, null)
            } catch (error: Exception) {
                try {
                    contentResolver.delete(uri, null, null)
                } catch (_: Exception) {}
                throw error
            }
            return "$relativeFolder/$name"
        } else {
            val dir = File(Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_PICTURES), "VideoCompressor")
            if (!dir.exists() && !dir.mkdirs()) {
                throw IllegalStateException("Cannot create Pictures/VideoCompressor")
            }
            val target = File(dir, name)
            FileInputStream(source).use { input ->
                FileOutputStream(target).use { output -> input.copyTo(output) }
            }
            return target.absolutePath
        }
    }

    private fun shareFile(path: String): Boolean {
        val file = File(path)
        if (!file.exists()) return false
        val uri = contentUriFor(path)
        val intent = Intent(Intent.ACTION_SEND).apply {
            type = mimeFor(path)
            putExtra(Intent.EXTRA_STREAM, uri)
            clipData = ClipData.newUri(contentResolver, file.name, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(Intent.createChooser(intent, file.name))
        return true
    }

    private fun openFile(path: String): Boolean {
        val file = File(path)
        if (!file.exists()) return false
        val uri = contentUriFor(path)
        val intent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, mimeFor(path))
            clipData = ClipData.newUri(contentResolver, file.name, uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(Intent.createChooser(intent, file.name))
        return true
    }
}
