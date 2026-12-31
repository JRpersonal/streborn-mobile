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

    /** From the question until the file is written: both use [pending]. */
    private var busy = false

    /** Answers "saved", "cancelled", "failed" or "unavailable" (no dialog). */
    fun start(name: String?, mime: String?, bytes: ByteArray?, result: MethodChannel.Result) {
        if (name == null || bytes == null || busy) {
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
            busy = true
            this.result = result
        } catch (e: Exception) {
            pending.delete()
            val noDialog = e is ActivityNotFoundException || e is SecurityException
            result.success(if (noDialog) "unavailable" else "failed")
        }
    }

    fun onResult(resultCode: Int, data: Intent?) {
        val target = data?.data
        if (resultCode != Activity.RESULT_OK || target == null) {
            finish("cancelled")
            return
        }
        // Also set here: Android may have started the app again for this answer.
        busy = true
        // The chosen folder may be a cloud drive, so not on the main thread.
        thread {
            val saved = write(target)
            activity.runOnUiThread { finish(if (saved) "saved" else "failed") }
        }
    }

    private fun finish(outcome: String) {
        val answer = result
        result = null
        pending.delete()
        busy = false
        answer?.success(outcome)
    }

    private fun write(target: Uri): Boolean {
        val resolver = activity.contentResolver
        var opened = false
        return try {
            // The content first: opening the target empties it, and it may be
            // a file the user chose to replace.
            pending.inputStream().use { content ->
                // "wt": such a file must not keep its old end.
                val out = resolver.openOutputStream(target, "wt") ?: throw IOException("no stream")
                opened = true
                out.use { content.copyTo(it) }
            }
            true
        } catch (_: Exception) {
            // Half a file is of no use. One that never opened is untouched.
            if (opened) runCatching { DocumentsContract.deleteDocument(resolver, target) }
            false
        }
    }

    companion object {
        const val REQUEST = 4711
    }
}
