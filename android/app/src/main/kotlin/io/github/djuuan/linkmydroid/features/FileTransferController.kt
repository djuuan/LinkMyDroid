package io.github.djuuan.linkmydroid.features

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Environment
import android.provider.MediaStore
import android.provider.OpenableColumns
import io.github.djuuan.linkmydroid.protocol.LMDCodec
import io.github.djuuan.linkmydroid.protocol.toHexString
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import org.json.JSONObject
import java.io.File
import java.io.FileInputStream
import java.io.RandomAccessFile
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

data class AndroidTransferItem(
    val id: String,
    val fileName: String,
    val relativePath: String,
    val sending: Boolean,
    val totalBytes: Long,
    val transferredBytes: Long,
    val status: String,
    val error: String? = null
) {
    val progress: Float
        get() = if (totalBytes <= 0L) (if (status == "Completed") 1f else 0f)
        else (transferredBytes.toFloat() / totalBytes.toFloat()).coerceIn(0f, 1f)
}

class FileTransferController(
    private val context: Context,
    private val onSendOffer: (JSONObject) -> Unit,
    private val onSendResume: (JSONObject) -> Unit,
    private val onSendChunk: (String, Long, ByteArray) -> Unit,
    private val onSendAck: (JSONObject) -> Unit,
    private val onSendCancel: (JSONObject) -> Unit
) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val _transfers = MutableStateFlow<List<AndroidTransferItem>>(emptyList())
    val transfers: StateFlow<List<AndroidTransferItem>> = _transfers

    private data class Outgoing(
        val id: String,
        val uri: Uri,
        val fileName: String,
        val totalBytes: Long,
        val chunkSize: Int,
        val batchId: String? = null
    )

    private data class Incoming(
        val id: String,
        val relPath: String,
        val totalBytes: Long,
        val chunkSize: Int,
        val expectedSha256: String,
        val partFile: File,
        val raf: RandomAccessFile,
        var receivedBytes: Long
    )

    private val outgoing = ConcurrentHashMap<String, Outgoing>()
    private val outgoingJobs = ConcurrentHashMap<String, Job>()
    private val incoming = ConcurrentHashMap<String, Incoming>()

    private val stagingDir = File(context.cacheDir, "lmd-incoming").apply { mkdirs() }

    fun sendUri(uri: Uri, batchId: String? = null) {
        scope.launch {
            val (name, size) = queryNameAndSize(uri)
            if (size > MAX_FILE_BYTES) return@launch
            val sha = computeUriSha256(uri)
            val tid = UUID.randomUUID().toString()
            outgoing[tid] = Outgoing(tid, uri, name, size, CHUNK_SIZE, batchId)
            prependTransfer(AndroidTransferItem(tid, name, name, true, size, 0L, "Pending"))

            val offer = JSONObject().apply {
                put("transferId", tid)
                put("relativePath", name)
                put("fileName", name)
                put("totalBytes", size)
                put("chunkSize", CHUNK_SIZE)
                put("sha256", sha)
                if (batchId != null) put("batchId", batchId)
            }
            onSendOffer(offer)
        }
    }

    fun handleFileResume(json: JSONObject) {
        val tid = json.optString("transferId")
        val jobMeta = outgoing[tid] ?: return
        val accepted = json.optBoolean("accepted", false)
        if (!accepted) {
            updateTransfer(tid) { it.copy(status = "Failed", error = json.optString("reason", "Rejected")) }
            outgoing.remove(tid)
            return
        }
        val offset = json.optLong("offset", 0L).coerceAtLeast(0L)
        updateTransfer(tid) { it.copy(status = "In Progress", transferredBytes = offset) }

        outgoingJobs[tid]?.cancel()
        outgoingJobs[tid] = scope.launch {
            try {
                context.contentResolver.openInputStream(jobMeta.uri)?.use { inp ->
                    if (offset > 0) inp.skip(offset)
                    val buf = ByteArray(jobMeta.chunkSize)
                    var pos = offset
                    while (isActive) {
                        val read = inp.read(buf)
                        if (read <= 0) break
                        val slice = if (read == buf.size) buf.copyOf() else buf.copyOf(read)
                        onSendChunk(tid, pos, slice)
                        pos += read
                        updateTransfer(tid) { it.copy(transferredBytes = pos) }
                        delay(4)
                    }
                }
            } catch (t: Throwable) {
                updateTransfer(tid) { it.copy(status = "Failed", error = t.message) }
            }
        }
    }

    fun handleFileAck(json: JSONObject) {
        val tid = json.optString("transferId")
        val received = json.optLong("receivedBytes", 0L)
        val complete = json.optBoolean("complete", false)
        val err = json.optString("error").takeIf { it.isNotEmpty() && it != "null" }
        updateTransfer(tid) {
            it.copy(
                transferredBytes = received,
                status = when {
                    err != null -> "Failed"
                    complete -> "Completed"
                    else -> it.status
                },
                error = err
            )
        }
        if (complete || err != null) {
            outgoingJobs.remove(tid)?.cancel()
            outgoing.remove(tid)
        }
    }

    fun handleFileOffer(json: JSONObject) {
        val tid = json.optString("transferId")
        val total = json.optLong("totalBytes", 0L)
        val chunkSize = json.optInt("chunkSize", CHUNK_SIZE)
        val sha = json.optString("sha256", "")
        val rel = LMDCodec.sanitizeRelativePath(json.optString("relativePath").ifEmpty { json.optString("fileName") })

        if (total < 0L || total > MAX_FILE_BYTES) {
            onSendResume(JSONObject().put("transferId", tid).put("offset", 0L).put("accepted", false).put("reason", "File exceeds 1 GiB"))
            return
        }

        val partFile = File(stagingDir, "$tid.part")
        val existing = if (partFile.exists() && partFile.length() <= total) partFile.length() else 0L
        val raf = RandomAccessFile(partFile, "rw")
        if (existing == 0L) raf.setLength(0L)

        incoming[tid] = Incoming(tid, rel, total, chunkSize, sha, partFile, raf, existing)
        prependTransfer(AndroidTransferItem(tid, File(rel).name, rel, false, total, existing, "In Progress"))
        onSendResume(JSONObject().put("transferId", tid).put("offset", existing).put("accepted", true))

        if (total == 0L) {
            finalizeIncoming(tid)
        }
    }

    fun handleFileChunk(packet: LMDCodec.FileChunkPacket) {
        val inc = incoming[packet.transferId] ?: return
        try {
            val done: Boolean
            synchronized(inc) {
                inc.raf.seek(packet.offset)
                inc.raf.write(packet.data)
                if (packet.offset == inc.receivedBytes) {
                    inc.receivedBytes += packet.data.size
                } else {
                    val endPos = packet.offset + packet.data.size
                    if (endPos > inc.receivedBytes) inc.receivedBytes = endPos
                }
                done = inc.receivedBytes >= inc.totalBytes && inc.partFile.length() >= inc.totalBytes
            }
            updateTransfer(packet.transferId) { it.copy(transferredBytes = inc.receivedBytes) }
            if (done) {
                finalizeIncoming(packet.transferId)
            }
        } catch (t: Throwable) {
            failIncoming(packet.transferId, t.message ?: "Write error")
        }
    }

    fun handleFileCancel(json: JSONObject) {
        val tid = json.optString("transferId")
        outgoingJobs.remove(tid)?.cancel()
        outgoing.remove(tid)
        incoming.remove(tid)?.let { try { it.raf.close() } catch (_: Throwable) {} }
        updateTransfer(tid) { it.copy(status = "Cancelled", error = json.optString("reason").takeIf { r -> r.isNotEmpty() }) }
    }

    fun cancel(tid: String) {
        handleFileCancel(JSONObject().put("transferId", tid).put("reason", "Cancelled by user"))
        onSendCancel(JSONObject().put("transferId", tid).put("reason", "Cancelled by user"))
    }

    private fun finalizeIncoming(tid: String) {
        val inc = incoming.remove(tid) ?: return
        try { inc.raf.close() } catch (_: Throwable) {}

        val actualSha = computeFileSha256(inc.partFile)
        val ok = inc.expectedSha256.isEmpty() || actualSha.equals(inc.expectedSha256, ignoreCase = true)
        if (!ok) {
            inc.partFile.delete()
            updateTransfer(tid) { it.copy(status = "Failed", error = "Checksum mismatch") }
            onSendAck(JSONObject().put("transferId", tid).put("receivedBytes", inc.receivedBytes).put("complete", true).put("verified", false).put("error", "Checksum mismatch"))
            return
        }

        val saved = saveToDownloads(inc.partFile, inc.relPath)
        inc.partFile.delete()
        if (saved) {
            updateTransfer(tid) { it.copy(status = "Completed", transferredBytes = inc.totalBytes) }
            onSendAck(JSONObject().put("transferId", tid).put("receivedBytes", inc.totalBytes).put("complete", true).put("verified", true))
            notifyFileSaved(File(inc.relPath).name)
        } else {
            updateTransfer(tid) { it.copy(status = "Failed", error = "Could not save to Downloads") }
            onSendAck(JSONObject().put("transferId", tid).put("receivedBytes", inc.receivedBytes).put("complete", true).put("verified", false).put("error", "Storage write failed"))
        }
    }

    private fun failIncoming(tid: String, reason: String) {
        val inc = incoming.remove(tid) ?: return
        try { inc.raf.close() } catch (_: Throwable) {}
        updateTransfer(tid) { it.copy(status = "Failed", error = reason) }
        onSendAck(JSONObject().put("transferId", tid).put("receivedBytes", inc.receivedBytes).put("complete", true).put("verified", false).put("error", reason))
    }

    private fun saveToDownloads(src: File, relPath: String): Boolean {
        return try {
            val subDir = relPath.substringBeforeLast('/', "").let {
                if (it.isEmpty()) "${Environment.DIRECTORY_DOWNLOADS}/LinkMyDroid/"
                else "${Environment.DIRECTORY_DOWNLOADS}/LinkMyDroid/$it/"
            }
            val displayName = relPath.substringAfterLast('/')
            val values = ContentValues().apply {
                put(MediaStore.Downloads.DISPLAY_NAME, displayName)
                put(MediaStore.Downloads.RELATIVE_PATH, subDir)
                put(MediaStore.Downloads.IS_PENDING, 1)
            }
            val resolver = context.contentResolver
            val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values) ?: return false
            resolver.openOutputStream(uri)?.use { out ->
                FileInputStream(src).use { inp -> inp.copyTo(out) }
            }
            values.clear()
            values.put(MediaStore.Downloads.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            true
        } catch (_: Throwable) {
            try {
                val fallbackDir = File(context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS), "LinkMyDroid").apply { mkdirs() }
                val dest = File(fallbackDir, relPath.substringAfterLast('/'))
                FileInputStream(src).use { inp -> dest.outputStream().use { inp.copyTo(it) } }
                true
            } catch (_: Throwable) {
                false
            }
        }
    }

    private fun notifyFileSaved(fileName: String) {
        try {
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? android.app.NotificationManager ?: return
            val notif = androidx.core.app.NotificationCompat.Builder(context, io.github.djuuan.linkmydroid.service.LinkForegroundService.CHANNEL_ID)
                .setSmallIcon(io.github.djuuan.linkmydroid.R.drawable.ic_notification)
                .setContentTitle("Saved from Mac")
                .setContentText("$fileName → Downloads/LinkMyDroid")
                .setAutoCancel(true)
                .build()
            nm.notify((System.currentTimeMillis() and 0xFFFF).toInt() + 2000, notif)
        } catch (_: Throwable) {}
    }

    private fun queryNameAndSize(uri: Uri): Pair<String, Long> {
        var name = uri.lastPathSegment?.substringAfterLast('/') ?: "file"
        var size = 0L
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                val nIdx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                val sIdx = c.getColumnIndex(OpenableColumns.SIZE)
                if (nIdx >= 0) name = c.getString(nIdx) ?: name
                if (sIdx >= 0) size = c.getLong(sIdx)
            }
        }
        return name to size
    }

    private fun computeUriSha256(uri: Uri): String {
        val md = MessageDigest.getInstance("SHA-256")
        val buf = ByteArray(128 * 1024)
        context.contentResolver.openInputStream(uri)?.use { inp ->
            while (true) {
                val n = inp.read(buf)
                if (n <= 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().toHexString()
    }

    private fun computeFileSha256(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        val buf = ByteArray(128 * 1024)
        FileInputStream(file).use { inp ->
            while (true) {
                val n = inp.read(buf)
                if (n <= 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().toHexString()
    }

    private fun prependTransfer(item: AndroidTransferItem) {
        _transfers.value = (listOf(item) + _transfers.value).take(100)
    }

    private fun updateTransfer(id: String, transform: (AndroidTransferItem) -> AndroidTransferItem) {
        _transfers.value = _transfers.value.map { if (it.id == id) transform(it) else it }
    }

    companion object {
        const val CHUNK_SIZE = 256 * 1024
        const val MAX_FILE_BYTES = 1_073_741_824L
    }
}
