package de.streborn.app

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Intent
import android.net.Uri
import android.provider.DocumentsContract
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.IOException
import kotlin.concurrent.thread

/**
 * Saves a file where the user says, with Android's own save dialog. It needs no
 * permission on any Android version, and the user picks the folder.
 *
 * The content waits in the app's cache, not in memory: a phone with little
 * memory may close the app while the dialog is open. Android then starts the
 * app again to deliver the answer, and the file is still written.
 */
class SaveFile(private val activity: Activity) {
    private val pending get() = File(activity.cacheDir, "save-pending")
    private var result: MethodChannel.Result? = null

    /** Answers "saved", "cancelled", "failed" or "unavailable" (no dialog). */
    fun start(name: String?, mime: String?, bytes: ByteArray?, result: MethodChannel.Result) {
        if (name == null || bytes == null || this.result != null) {
            result.success("failed")
            return
        }
        try {
            pending.writeBytes(bytes)
            activity.startActivityForResult(
                Intent(Intent.ACTION_CREATE_DOCUMENT)
                    .addCategory(Intent.CATEGORY_OPENABLE)
                    .setType(mime ?: "application/octet-stream")
                    .putExtra(Intent.EXTRA_TITLE, name),
                REQUEST,
            )
            this.result = result
        } catch (_: ActivityNotFoundException) {
            result.success("unavailable")
        } catch (_: SecurityException) {
            result.success("unavailable")
        } catch (_: IOException) {
            result.success("failed")
        }
    }

    fun onResult(resultCode: Int, data: Intent?) {
        val answer = result
        result = null
        val target = data?.data
        if (resultCode != Activity.RESULT_OK || target == null) {
            pending.delete()
            answer?.success("cancelled")
            return
        }
        // The chosen folder may be a cloud drive, so not on the main thread.
        thread {
            val saved = write(target)
            pending.delete()
            activity.runOnUiThread { answer?.success(if (saved) "saved" else "failed") }
        }
    }

    private fun write(target: Uri): Boolean {
        val resolver = activity.contentResolver
        return try {
            // "wt": a file the user chose to replace must not keep its old end.
            val out = resolver.openOutputStream(target, "wt") ?: throw IOException("no stream")
            out.use { o -> pending.inputStream().use { it.copyTo(o) } }
            true
        } catch (_: Exception) {
            // The dialog has created the file already; do not leave it empty.
            runCatching { DocumentsContract.deleteDocument(resolver, target) }
            false
        }
    }

    companion object {
        const val REQUEST = 4711
    }
}
