package io.github.djuuan.linkmydroid.features

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Handler
import android.os.Looper
import io.github.djuuan.linkmydroid.protocol.sha256Hex
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import org.json.JSONObject
import java.util.UUID

data class ClipHistoryItem(
    val id: String,
    val text: String,
    val sha256: String,
    val timestamp: Long,
    val fromMac: Boolean
)

class ClipboardController(
    private val context: Context,
    private val onSendText: (JSONObject) -> Unit
) {
    private val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
    private val mainHandler = Handler(Looper.getMainLooper())
    private val _history = MutableStateFlow<List<ClipHistoryItem>>(emptyList())
    val history: StateFlow<List<ClipHistoryItem>> = _history

    @Volatile private var suppressedHash: String? = null
    @Volatile private var suppressedUntilMs: Long = 0L
    @Volatile var enabled: Boolean = true

    private val clipListener = ClipboardManager.OnPrimaryClipChangedListener {
        if (!enabled) return@OnPrimaryClipChangedListener
        val text = readCurrentText() ?: return@OnPrimaryClipChangedListener
        sendTextToMac(text)
    }

    fun start() {
        mainHandler.post {
            try { clipboard.addPrimaryClipChangedListener(clipListener) } catch (_: Throwable) {}
        }
    }

    fun stop() {
        mainHandler.post {
            try { clipboard.removePrimaryClipChangedListener(clipListener) } catch (_: Throwable) {}
        }
    }

    fun readCurrentText(): String? {
        val clip = try { clipboard.primaryClip } catch (_: Throwable) { null } ?: return null
        if (clip.itemCount == 0) return null
        return clip.getItemAt(0).coerceToText(context)?.toString()?.takeIf { it.isNotEmpty() }
    }

    fun sendCurrentClipboardNow(): Boolean {
        val text = readCurrentText() ?: return false
        sendTextToMac(text, ignoreSuppression = true)
        return true
    }

    fun sendTextToMac(text: String, ignoreSuppression: Boolean = false) {
        if (text.isEmpty()) return
        val hash = text.toByteArray(Charsets.UTF_8).sha256Hex()
        if (!ignoreSuppression && isSuppressed(hash)) return
        val now = System.currentTimeMillis()
        val id = UUID.randomUUID().toString()
        record(ClipHistoryItem(id, text, hash, now, fromMac = false))
        val payload = JSONObject().apply {
            put("id", id)
            put("text", text)
            put("sha256", hash)
            put("ts", now)
        }
        onSendText(payload)
    }

    fun handleIncomingText(json: JSONObject) {
        val text = json.optString("text")
        if (text.isEmpty()) return
        val hash = json.optString("sha256").ifEmpty { text.toByteArray(Charsets.UTF_8).sha256Hex() }
        val id = json.optString("id").ifEmpty { UUID.randomUUID().toString() }
        val ts = json.optLong("ts", System.currentTimeMillis())

        suppressedHash = hash
        suppressedUntilMs = System.currentTimeMillis() + 3000L

        mainHandler.post {
            try {
                clipboard.setPrimaryClip(ClipData.newPlainText("LinkMyDroid", text))
            } catch (_: Throwable) {}
        }
        record(ClipHistoryItem(id, text, hash, ts, fromMac = true))
    }

    fun copyToLocal(text: String) {
        val hash = text.toByteArray(Charsets.UTF_8).sha256Hex()
        suppressedHash = hash
        suppressedUntilMs = System.currentTimeMillis() + 2000L
        mainHandler.post {
            clipboard.setPrimaryClip(ClipData.newPlainText("LinkMyDroid", text))
        }
    }

    private fun isSuppressed(hash: String): Boolean =
        suppressedHash == hash && System.currentTimeMillis() < suppressedUntilMs

    private fun record(item: ClipHistoryItem) {
        val cur = _history.value
        if (cur.firstOrNull()?.sha256 == item.sha256) return
        _history.value = (listOf(item) + cur).take(50)
    }
}
