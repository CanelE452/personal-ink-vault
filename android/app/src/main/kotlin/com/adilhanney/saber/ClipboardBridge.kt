package io.github.canele452.personalinkvault

import android.app.Activity
import android.content.ClipData
import android.content.ClipDescription
import android.content.ClipboardManager
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Handler
import android.os.Looper
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.InputStream
import java.util.concurrent.Executors

/**
 * The system clipboard for the lasso's copy and paste (channel personal_ink_vault/clipboard).
 * - putImage {png, text?, label?}: writes the PNG as the one file of files/photo-imports/clipboard/ and puts it on
 *   the clipboard as an address of the camera's FileProvider (${applicationId}.camera, which already covers
 *   photo-imports/), the text in the same item, under the label.
 * - describe -> {label, time, hasImage, hasText} or null: the clip's description only, which Android 12 and later
 *   do not announce; time in milliseconds since 1970 (0 when unknown).
 * - readContent -> {image, mime, text} or null: the first item; a picture other than PNG or JPEG comes as PNG.
 */
class ClipboardBridge(private val activity: Activity, messenger: BinaryMessenger) : MethodChannel.MethodCallHandler {
    private val channel = MethodChannel(messenger, CHANNEL).also { it.setMethodCallHandler(this) }
    private val files = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())
    private val clipboard: ClipboardManager
        get() = activity.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "putImage" -> put(call, result)
                "describe" -> result.success(describe())
                "readContent" -> read(result)
                else -> result.notImplemented()
            }
        } catch (error: Exception) {
            result.error("clipboard_failed", error.message ?: error.javaClass.simpleName, null)
        }
    }

    private fun put(call: MethodCall, result: MethodChannel.Result) {
        val png = call.argument<ByteArray>("png")
        if (png == null || png.isEmpty() || png.size > MAX_BYTES) {
            result.error("invalid_request", "클립보드에 넣을 그림이 없습니다.", null)
            return
        }
        val text = call.argument<String>("text")
        val label = call.argument<String>("label") ?: ""
        files.execute {
            val directory = File(activity.filesDir, "photo-imports/clipboard")
            var file: File? = null
            try {
                if (!directory.isDirectory && !directory.mkdirs()) throw IOException("Cannot create clipboard directory")
                // only the file of the newest clip stays: the files of older puts (puts run one after another
                // here) go once this clip is on the clipboard, so a failed put leaves the clip before it whole
                val older = directory.listFiles()?.toList().orEmpty()
                val written = File(directory, "clip-${System.currentTimeMillis()}.png")
                file = written
                written.writeBytes(png)
                val uri = FileProvider.getUriForFile(activity, activity.packageName + ".camera", written)
                main.post {
                    try {
                        val types = if (text != null) {
                            arrayOf(PNG, ClipDescription.MIMETYPE_TEXT_PLAIN)
                        } else {
                            arrayOf(PNG)
                        }
                        clipboard.setPrimaryClip(ClipData(label, types, ClipData.Item(text, null, uri)))
                        later { older.forEach { if (it != written) it.delete() } }
                        result.success(null)
                    } catch (error: Exception) {
                        later { written.delete() }
                        result.error("put_failed", error.message ?: "그림을 클립보드에 넣지 못했습니다.", null)
                    }
                }
            } catch (error: Exception) {
                file?.delete()
                main.post { result.error("put_failed", error.message ?: "그림을 클립보드에 넣지 못했습니다.", null) }
            }
        }
    }

    private fun describe(): Map<String, Any?>? {
        val description = clipboard.primaryClipDescription ?: return null
        return mapOf(
            "label" to description.label?.toString(),
            "time" to description.timestamp,
            "hasImage" to description.hasMimeType("image/*"),
            "hasText" to description.hasMimeType("text/*"),
        )
    }

    private fun read(result: MethodChannel.Result) {
        // Android 12 and later tell the user another app's clip was read: only when a paste asks for it
        val clip = clipboard.primaryClip
        if (clip == null || clip.itemCount == 0) {
            result.success(null)
            return
        }
        val item = clip.getItemAt(0)
        val uri = item.uri
        val text = item.text?.toString() ?: if (uri == null) item.coerceToText(activity)?.toString() else null
        files.execute {
            val picture = try {
                if (uri != null) picture(uri) else null
            } catch (_: Throwable) {
                // not a picture this app can read: the text only
                null
            }
            main.post {
                result.success(mapOf("image" to picture?.first, "mime" to picture?.second, "text" to text))
            }
        }
    }

    /** The picture at [uri] as PNG or JPEG bytes with their type; null when it is no picture. */
    private fun picture(uri: Uri): Pair<ByteArray, String>? {
        val resolver = activity.contentResolver
        val type = resolver.getType(uri)
        if (type != null && !type.startsWith("image/")) return null
        val bytes = resolver.openInputStream(uri)?.use { readAtMost(it) } ?: return null
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        if (bounds.outWidth <= 0 || bounds.outHeight <= 0 ||
            bounds.outWidth.toLong() * bounds.outHeight > MAX_PIXELS) return null
        when (bounds.outMimeType) {
            PNG -> return bytes to PNG
            JPEG -> return bytes to JPEG
        }
        val bitmap = BitmapFactory.decodeByteArray(bytes, 0, bytes.size) ?: return null
        try {
            val png = ByteArrayOutputStream()
            if (!bitmap.compress(Bitmap.CompressFormat.PNG, 100, png)) return null
            return png.toByteArray() to PNG
        } finally {
            bitmap.recycle()
        }
    }

    private fun readAtMost(input: InputStream): ByteArray? {
        val out = ByteArrayOutputStream()
        val buffer = ByteArray(64 * 1024)
        while (true) {
            val read = input.read(buffer)
            if (read < 0) break
            out.write(buffer, 0, read)
            if (out.size() > MAX_BYTES) return null
        }
        return out.toByteArray()
    }

    /** Runs [block] on the file thread, unless the bridge was disposed meanwhile. */
    private fun later(block: () -> Unit) {
        try {
            files.execute { block() }
        } catch (_: java.util.concurrent.RejectedExecutionException) {
        }
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        files.shutdownNow()
    }

    companion object {
        const val CHANNEL = "personal_ink_vault/clipboard"
        private const val PNG = "image/png"
        private const val JPEG = "image/jpeg"
        private const val MAX_BYTES = 64 * 1024 * 1024
        private const val MAX_PIXELS = 40000000L
    }
}
