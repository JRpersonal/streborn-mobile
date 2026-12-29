package de.streborn.app

import android.app.ActivityManager
import android.app.ApplicationExitInfo
import android.content.Context
import android.os.Build
import android.os.SystemClock
import androidx.annotation.RequiresApi
import java.io.File
import java.io.InputStream

/**
 * Keeps what is known about the app's last crash until the user has decided
 * about it. A crash in Kotlin or Java is written down as it happens. For one
 * in native code (Flutter's engine) and for "app is not responding" Android
 * keeps the record itself, from Android 11 on; it is read at the next start.
 * The record of a native crash has a stack only from Android 12 on. Without one
 * the report names the signal and how visible the app was.
 * Nothing leaves the device.
 */
class CrashReports(private val context: Context) {
    private val file = File(File(context.filesDir, "crash").apply { mkdirs() }, "pending.txt")
    private val prefs = context.getSharedPreferences("crash", Context.MODE_PRIVATE)

    fun start() {
        val current = version()
        val began = SystemClock.elapsedRealtime()
        val previous = Thread.getDefaultUncaughtExceptionHandler()
        if (previous !is Handler) {
            Thread.setDefaultUncaughtExceptionHandler(Handler(previous) { thread, error ->
                file.writeText(
                    header(current) + "time: ${System.currentTimeMillis() / 1000}\n" +
                        "ran for: ${(SystemClock.elapsedRealtime() - began) / 1000} s\n" +
                        "thread: ${thread.name}\nstack:\n" + error.stackTraceToString().take(MAX_TEXT)
                )
            })
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            // A device whose activity manager is missing or odd still starts.
            runCatching { readExits(current) }
        }
    }

    private class Handler(
        private val next: Thread.UncaughtExceptionHandler?,
        private val write: (Thread, Throwable) -> Unit,
    ) : Thread.UncaughtExceptionHandler {
        override fun uncaughtException(thread: Thread, error: Throwable) {
            runCatching { write(thread, error) }
            next?.uncaughtException(thread, error)
        }
    }

    @RequiresApi(Build.VERSION_CODES.R)
    private fun readExits(current: String) {
        val manager = context.getSystemService(ActivityManager::class.java) ?: return
        val seen = prefs.getLong(SEEN, -1)
        val exits = manager.getHistoricalProcessExitReasons(null, 0, 10)
            .filter { it.processName == context.packageName && it.timestamp > seen }
        // This run's version, handed back with the record of how it ended.
        manager.setProcessStateSummary(current.toByteArray())
        prefs.edit().putLong(SEEN, exits.maxOfOrNull { it.timestamp } ?: maxOf(seen, 0)).apply()
        // The first start with this code does not dig up old crashes.
        if (seen < 0) return
        val exit = exits.firstOrNull {
            it.reason == ApplicationExitInfo.REASON_CRASH_NATIVE || it.reason == ApplicationExitInfo.REASON_ANR
        } ?: return
        val hung = exit.reason == ApplicationExitInfo.REASON_ANR
        val app = exit.processStateSummary?.let { String(it) } ?: "?"
        val trace = runCatching {
            exit.traceInputStream?.use { if (hung) mainThread(it) else Tombstone.read(it.readBytes()) }
        }.getOrNull()
        file.writeText(
            header(app) + "time: ${exit.timestamp / 1000}\n" +
                (if (hung) "not responding: " else "native crash: ") + (exit.description ?: "") + "\n" +
                (trace ?: (if (hung) "" else withoutTrace(exit)) + "stack: none\n").take(MAX_TEXT)
        )
    }

    /**
     * What the record says about a native crash that has no trace: the signal's
     * number (11 is SIGSEGV) and the app's importance (100 is the foreground).
     */
    @RequiresApi(Build.VERSION_CODES.R)
    private fun withoutTrace(exit: ApplicationExitInfo) =
        "status: ${exit.status}\nimportance: ${exit.importance}\n"

    /** The main thread's part of an ANR trace, which lists every thread. */
    private fun mainThread(input: InputStream): String {
        val lines = input.bufferedReader().lineSequence()
            .dropWhile { !it.startsWith("\"main\"") }
            .takeWhile { it.isNotBlank() }
            .filter { it.startsWith("\"") || it.trimStart().startsWith("at ") || "native: " in it }
        return "stack:\n" + lines.take(80).joinToString("\n") + "\n"
    }

    fun pending(): String? = runCatching { file.takeIf { it.length() > 0 }?.readText() }.getOrNull()

    fun clear() {
        file.delete()
    }

    private fun header(app: String) =
        "app: $app\nsystem: Android ${Build.VERSION.RELEASE} (API ${Build.VERSION.SDK_INT})\n" +
            "device: ${Build.MANUFACTURER} ${Build.MODEL}\n"

    @Suppress("DEPRECATION")
    private fun version(): String {
        val p = context.packageManager.getPackageInfo(context.packageName, 0)
        return "${p.versionName} (${p.versionCode})"
    }

    private companion object {
        const val SEEN = "exitSeen"
        const val MAX_TEXT = 16 * 1024
    }
}

/**
 * Reads the few fields the report needs out of Android's record of a native
 * crash, a protocol buffer (system/core/debuggerd/proto/tombstone.proto).
 */
internal object Tombstone {
    fun read(data: ByteArray): String {
        val root = fields(data, 0, data.size)
        val crashedThread = root.firstOrNull { it.number == 6 }?.value
        val out = StringBuilder()
        root.firstOrNull { it.number == 10 }?.let { s ->
            val signal = fields(data, s.start, s.end)
            fun text(n: Int) = signal.firstOrNull { it.number == n }?.text(data).orEmpty()
            out.append("signal: ${text(2)} ${text(4)}")
            signal.firstOrNull { it.number == 9 }?.let { out.append(" address 0x${it.value.toString(16)}") }
            out.append("\n")
        }
        root.firstOrNull { it.number == 14 }?.text(data)?.takeIf { it.isNotEmpty() }
            ?.let { out.append("message: ${it.take(500)}\n") }
        out.append("stack:\n")
        val ids = LinkedHashSet<String>()
        // threads is a map: field 1 the thread id, field 2 the thread.
        val thread = root.filter { it.number == 16 }.map { fields(data, it.start, it.end) }
            .firstOrNull { e -> e.firstOrNull { it.number == 1 }?.value == crashedThread }
            ?.firstOrNull { it.number == 2 }
        if (thread != null) {
            for (f in fields(data, thread.start, thread.end).filter { it.number == 4 }.take(64)) {
                val frame = fields(data, f.start, f.end)
                fun text(n: Int) = frame.firstOrNull { it.number == n }?.text(data).orEmpty()
                val library = text(6).substringAfterLast('/')
                out.append("$library +0x${(frame.firstOrNull { it.number == 1 }?.value ?: 0).toString(16)}")
                if (text(4).isNotEmpty()) out.append(" ${text(4)}")
                out.append("\n")
                if (text(8).isNotEmpty()) ids.add("$library ${text(8)}")
            }
        }
        return out.append("images:\n").append(ids.joinToString("\n")).append("\n").toString()
    }

    private class Field(val number: Int, val value: Long, val start: Int, val end: Int) {
        fun text(data: ByteArray) = String(data, start, end - start)
    }

    private fun fields(data: ByteArray, from: Int, to: Int): List<Field> {
        val out = ArrayList<Field>()
        var at = from
        fun number(): Long {
            var n = 0L
            var shift = 0
            while (at < to) {
                val b = data[at++].toInt()
                n = n or ((b and 0x7f).toLong() shl shift)
                if (b and 0x80 == 0) break
                shift += 7
            }
            return n
        }
        while (at < to) {
            val key = number().toInt()
            when (key and 7) {
                0 -> out.add(Field(key ushr 3, number(), 0, 0))
                1 -> at += 8
                2 -> {
                    val size = number()
                    if (size < 0 || size > to - at) return out
                    out.add(Field(key ushr 3, 0, at, at + size.toInt()))
                    at += size.toInt()
                }
                5 -> at += 4
                else -> return out
            }
        }
        return out
    }
}
