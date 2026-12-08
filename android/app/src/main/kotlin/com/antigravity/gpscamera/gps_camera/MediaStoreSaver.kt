package com.antigravity.gpscamera.gps_camera

import android.content.ContentValues
import android.content.Context
import android.content.pm.PackageManager
import android.media.MediaScannerConnection
import android.net.Uri
import android.os.Build
import android.os.Environment
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Saves finished photos into the device's shared gallery under
 * `DCIM/<album>/`, rather than `Pictures/<album>/`.
 *
 * `Pictures` is where the now-removed `gal` package hardcoded its writes,
 * and most gallery apps file that away under "other albums" instead of
 * surfacing it as part of the camera roll. `DCIM` is the conventional
 * location gallery apps treat as the camera roll, so photos need to land
 * there directly - there is no way to redirect `gal` to a different
 * directory, hence this direct MediaStore/legacy-file implementation.
 *
 * All file I/O runs on a background executor; only the final
 * `result.success`/`result.error` call is posted back to the main thread,
 * since [MethodChannel.Result] must only be touched from the platform
 * thread Flutter invoked us on.
 */
class MediaStoreSaver(private val context: Context) : MethodCallHandler {

    companion object {
        const val CHANNEL_NAME = "com.antigravity.gpscamera.gps_camera/media_store"
        private const val METHOD_SAVE_IMAGE = "saveImageToGallery"
    }

    private val executor: ExecutorService = Executors.newSingleThreadExecutor()
    private val mainHandler = android.os.Handler(android.os.Looper.getMainLooper())

    private var channel: MethodChannel? = null

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, CHANNEL_NAME).also {
            it.setMethodCallHandler(this)
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        if (call.method != METHOD_SAVE_IMAGE) {
            result.notImplemented()
            return
        }

        val path = call.argument<String>("path")
        val album = call.argument<String>("album")
        if (path.isNullOrEmpty() || album.isNullOrEmpty()) {
            result.error("INVALID_ARGUMENT", "path and album are required", null)
            return
        }

        executor.execute {
            try {
                val sourceFile = File(path)
                if (!sourceFile.exists()) {
                    postError(result, "FILE_NOT_FOUND", "Source file does not exist: $path")
                    return@execute
                }

                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    saveViaMediaStore(sourceFile, album)
                } else {
                    saveViaLegacyFile(sourceFile, album)
                }
                postSuccess(result, true)
            } catch (e: SaveFailure) {
                postError(result, e.code, e.message ?: "Unknown error")
            } catch (e: Exception) {
                postError(result, "UNKNOWN_ERROR", e.message ?: e.toString())
            }
        }
    }

    private class SaveFailure(val code: String, message: String) : Exception(message)

    private fun mimeTypeFor(fileName: String): String {
        val lower = fileName.lowercase()
        return when {
            lower.endsWith(".png") -> "image/png"
            else -> "image/jpeg"
        }
    }

    /** API 29+: insert a pending MediaStore row, stream bytes in, then unhide it. */
    private fun saveViaMediaStore(sourceFile: File, album: String) {
        val resolver = context.contentResolver
        val collection = android.provider.MediaStore.Images.Media
            .getContentUri(android.provider.MediaStore.VOLUME_EXTERNAL_PRIMARY)

        val values = ContentValues().apply {
            put(android.provider.MediaStore.Images.Media.DISPLAY_NAME, sourceFile.name)
            put(android.provider.MediaStore.Images.Media.MIME_TYPE, mimeTypeFor(sourceFile.name))
            put(
                android.provider.MediaStore.Images.Media.RELATIVE_PATH,
                Environment.DIRECTORY_DCIM + File.separator + album
            )
            put(android.provider.MediaStore.Images.Media.IS_PENDING, 1)
        }

        val itemUri: Uri = resolver.insert(collection, values)
            ?: throw SaveFailure("INSERT_FAILED", "MediaStore insert returned null Uri")

        try {
            resolver.openOutputStream(itemUri)?.use { out ->
                FileInputStream(sourceFile).use { input ->
                    input.copyTo(out)
                }
            } ?: throw SaveFailure("OPEN_STREAM_FAILED", "Could not open output stream for $itemUri")

            val clearPending = ContentValues().apply {
                put(android.provider.MediaStore.Images.Media.IS_PENDING, 0)
            }
            resolver.update(itemUri, clearPending, null, null)
        } catch (e: Exception) {
            // The insert succeeded but the copy or the pending-clear update
            // failed. Delete the orphaned pending row rather than leaving an
            // invisible, zero-byte junk entry behind in the user's gallery.
            resolver.delete(itemUri, null, null)
            if (e is SaveFailure) throw e
            throw SaveFailure("COPY_FAILED", e.message ?: "Failed to write image bytes")
        }
    }

    /** API 24-28: write directly into the public DCIM directory, then scan it. */
    private fun saveViaLegacyFile(sourceFile: File, album: String) {
        val granted = ContextCompat.checkSelfPermission(
            context,
            android.Manifest.permission.WRITE_EXTERNAL_STORAGE
        ) == PackageManager.PERMISSION_GRANTED
        if (!granted) {
            throw SaveFailure("PERMISSION_DENIED", "WRITE_EXTERNAL_STORAGE not granted")
        }

        val dcimDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DCIM)
        val albumDir = File(dcimDir, album)
        if (!albumDir.exists() && !albumDir.mkdirs()) {
            throw SaveFailure("MKDIRS_FAILED", "Could not create directory: ${albumDir.path}")
        }

        val destFile = File(albumDir, sourceFile.name)
        try {
            FileInputStream(sourceFile).use { input ->
                FileOutputStream(destFile).use { output ->
                    input.copyTo(output)
                }
            }
        } catch (e: Exception) {
            destFile.delete()
            throw SaveFailure("COPY_FAILED", e.message ?: "Failed to write image bytes")
        }

        // Without this, the file won't show up in the gallery until the
        // next media scan / device reboot.
        MediaScannerConnection.scanFile(
            context,
            arrayOf(destFile.absolutePath),
            arrayOf(mimeTypeFor(destFile.name)),
            null
        )
    }

    private fun postSuccess(result: Result, value: Any?) {
        mainHandler.post { result.success(value) }
    }

    private fun postError(result: Result, code: String, message: String) {
        mainHandler.post { result.error(code, message, null) }
    }
}
