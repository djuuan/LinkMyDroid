package io.github.djuuan.linkmydroid.service

import android.app.Notification
import android.app.RemoteInput
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Bitmap
import android.media.AudioManager
import android.media.MediaMetadata
import android.media.session.MediaController
import android.media.session.MediaSession
import android.media.session.MediaSessionManager
import android.media.session.PlaybackState
import android.os.Build
import android.os.Bundle
import android.os.Parcelable
import android.os.SystemClock
import android.provider.Settings
import android.service.notification.NotificationListenerService
import android.service.notification.StatusBarNotification
import android.util.Base64
import io.github.djuuan.linkmydroid.storage.SecurePrefs
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.lang.ref.WeakReference
import java.util.concurrent.ConcurrentHashMap

/**
 * Position of play/pause among a media notification's actions, or null when it is not clear.
 * shortcut: assumes the usual previous / play / next order, revisit if a player uses another one.
 */
internal fun playPauseActionIndex(compactActions: IntArray?, actionCount: Int): Int? {
    if (compactActions == null || compactActions.size % 2 == 0) return null
    return compactActions[compactActions.size / 2].takeIf { it in 0 until actionCount }
}

/** A player reports its position only on changes, so a playing track has moved on since [updatedAt]. */
internal fun currentPositionMs(position: Long, updatedAt: Long, speed: Float, playing: Boolean, now: Long): Long =
    if (playing && position >= 0 && updatedAt > 0) position + ((now - updatedAt) * speed.toDouble()).toLong() else position

class NotificationMirrorService : NotificationListenerService() {
    private val replyActions = ConcurrentHashMap<String, Pair<Notification.Action, RemoteInput>>()
    private var mediaSessionManager: MediaSessionManager? = null
    private var activeController: MediaController? = null

    private val mediaCallback = object : MediaController.Callback() {
        override fun onPlaybackStateChanged(state: PlaybackState?) = emitCurrentMediaState()
        override fun onMetadataChanged(metadata: MediaMetadata?) = emitCurrentMediaState()
    }

    private val sessionsListener = MediaSessionManager.OnActiveSessionsChangedListener { controllers ->
        bindPrimaryMediaController(controllers)
    }

    override fun onListenerConnected() {
        super.onListenerConnected()
        instanceRef = WeakReference(this)
        isBound = true
        setupMediaObserver()
        // Ensure LinkForegroundService is running when Android binds the listener
        if (LinkForegroundService.activeService == null && SecurePrefs(this).loadPairing() != null) {
            try { LinkForegroundService.start(this) } catch (_: Throwable) {}
        }
        onListenerStatusChanged?.invoke(true)
        syncActiveNotifications()
    }

    override fun onListenerDisconnected() {
        isBound = false
        teardownMediaObserver()
        if (instanceRef?.get() === this) instanceRef = null
        onListenerStatusChanged?.invoke(false)
        super.onListenerDisconnected()
    }

    fun syncActiveNotifications() {
        val current = try { activeNotifications } catch (_: Throwable) { null } ?: return
        // Forward oldest-to-newest so Mac displays newest on top
        current.sortedBy { it.postTime }.forEach { sbn ->
            buildPayload(sbn)?.let { payload ->
                onNotificationPostedCallback?.invoke(sbn.packageName, payload)
            }
        }
    }

    override fun onNotificationPosted(sbn: StatusBarNotification) {
        if (LinkForegroundService.activeService == null && SecurePrefs(this).loadPairing() != null) {
            try { LinkForegroundService.start(this) } catch (_: Throwable) {}
        }
        val payload = buildPayload(sbn) ?: return
        onNotificationPostedCallback?.invoke(sbn.packageName, payload)
    }

    override fun onNotificationRemoved(sbn: StatusBarNotification) {
        replyActions.remove(sbn.key)
        onNotificationRemovedCallback?.invoke(sbn.key)
    }

    private fun buildPayload(sbn: StatusBarNotification): JSONObject? {
        if (sbn.packageName == packageName) return null
        if (sbn.isOngoing) return null
        val n = sbn.notification ?: return null
        val extras = n.extras ?: return null

        // Skip empty group-summary containers (e.g., "3 new messages" wrapper when individual child alerts exist)
        val isGroupSummary = (n.flags and Notification.FLAG_GROUP_SUMMARY) != 0

        var title = (extras.getCharSequence(Notification.EXTRA_CONVERSATION_TITLE)
            ?: extras.getCharSequence(Notification.EXTRA_TITLE_BIG)
            ?: extras.getCharSequence(Notification.EXTRA_TITLE))
            ?.toString()?.trim().orEmpty()

        var text = (extras.getCharSequence(Notification.EXTRA_BIG_TEXT)
            ?: extras.getCharSequence(Notification.EXTRA_TEXT)
            ?: extras.getCharSequence(Notification.EXTRA_SUB_TEXT))
            ?.toString()?.trim().orEmpty()

        // Extract latest message from MessagingStyle notifications (WhatsApp, Messages, Telegram, etc.)
        if (text.isEmpty()) {
            val msgs = getParcelableArrayCompat(extras, Notification.EXTRA_MESSAGES)
            val lastBundle = msgs?.lastOrNull() as? Bundle
            if (lastBundle != null) {
                val msgText = lastBundle.getCharSequence("text")?.toString()?.trim().orEmpty()
                val sender = lastBundle.getCharSequence("sender")?.toString()?.trim().orEmpty()
                if (msgText.isNotEmpty()) {
                    text = if (sender.isNotEmpty() && title != sender) "$sender: $msgText" else msgText
                }
            }
        }

        // Extract lines from InboxStyle notifications (Gmail, multi-line alerts)
        if (text.isEmpty()) {
            val lines = extras.getCharSequenceArray(Notification.EXTRA_TEXT_LINES)
            if (!lines.isNullOrEmpty()) {
                text = lines.takeLast(3).joinToString("\n") { it.toString().trim() }.trim()
            }
        }

        if (title.isEmpty() && text.isEmpty()) return null
        if (isGroupSummary && text.isEmpty()) return null

        val replyAction = findReplyAction(n)
        if (replyAction != null) {
            replyActions[sbn.key] = replyAction
        }

        val appName = try {
            val ai = packageManager.getApplicationInfo(sbn.packageName, 0)
            packageManager.getApplicationLabel(ai).toString()
        } catch (_: Throwable) {
            sbn.packageName
        }

        val appIconB64 = extractAppIconBase64(sbn.packageName)

        return JSONObject().apply {
            put("key", sbn.key)
            put("packageName", sbn.packageName)
            put("appName", appName)
            put("title", title)
            put("text", text)
            put("ts", sbn.postTime)
            put("canReply", replyAction != null)
            if (appIconB64 != null) put("appIconB64", appIconB64)
        }
    }

    private fun extractAppIconBase64(pkg: String): String? {
        return try {
            val drawable = packageManager.getApplicationIcon(pkg)
            val size = 72
            val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
            val canvas = android.graphics.Canvas(bmp)
            drawable.setBounds(0, 0, size, size)
            drawable.draw(canvas)
            val out = ByteArrayOutputStream()
            bmp.compress(Bitmap.CompressFormat.PNG, 90, out)
            bmp.recycle()
            Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
        } catch (_: Throwable) {
            null
        }
    }

    @Suppress("DEPRECATION")
    private fun getParcelableArrayCompat(extras: Bundle, key: String): Array<out Parcelable>? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            extras.getParcelableArray(key, Parcelable::class.java)
        } else {
            extras.getParcelableArray(key)
        }
    }

    fun dismissFromMac(key: String) {
        replyActions.remove(key)
        try { cancelNotification(key) } catch (_: Throwable) {}
    }

    fun replyFromMac(key: String, text: String) {
        val (action, remoteInput) = replyActions[key] ?: return
        try {
            val fillIn = Intent()
            val bundle = Bundle().apply { putCharSequence(remoteInput.resultKey, text) }
            RemoteInput.addResultsToIntent(arrayOf(remoteInput), fillIn, bundle)
            action.actionIntent.send(this, 0, fillIn)
        } catch (_: Throwable) {}
    }

    fun handleMediaCommand(action: String, value: Long?) {
        val ctrl = activeController
        val audio = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        when (action) {
            "play" -> ctrl?.let(::resume)
            "pause" -> ctrl?.transportControls?.pause()
            "toggle" -> {
                val playing = ctrl?.playbackState?.state == PlaybackState.STATE_PLAYING
                if (playing) ctrl?.transportControls?.pause() else ctrl?.let(::resume)
            }
            "next" -> ctrl?.transportControls?.skipToNext()
            "prev" -> ctrl?.transportControls?.skipToPrevious()
            "seek" -> if (value != null) ctrl?.transportControls?.seekTo(value)
            "volume" -> if (value != null && audio != null) {
                val max = audio.getStreamMaxVolume(AudioManager.STREAM_MUSIC)
                audio.setStreamVolume(AudioManager.STREAM_MUSIC, value.toInt().coerceIn(0, max), 0)
            }
        }
        emitCurrentMediaState()
    }

    private fun resume(ctrl: MediaController) {
        if (!pressPlayInNotification(ctrl)) ctrl.transportControls.play()
    }

    /**
     * Android 17 silently mutes a player that a background app resumes through transportControls. Pressing the
     * player's own notification button counts as a user action, which lets it play aloud.
     */
    private fun pressPlayInNotification(ctrl: MediaController): Boolean {
        if (Build.VERSION.SDK_INT < 37 || ctrl.playbackState?.state != PlaybackState.STATE_PAUSED) return false
        return try {
            val n = activeNotifications.map { it.notification }.firstOrNull {
                it.extras.getParcelable(Notification.EXTRA_MEDIA_SESSION, MediaSession.Token::class.java) == ctrl.sessionToken
            } ?: return false
            val actions = n.actions ?: return false
            val index = playPauseActionIndex(n.extras.getIntArray(Notification.EXTRA_COMPACT_ACTIONS), actions.size)
                ?: return false
            actions[index].actionIntent.send()
            true
        } catch (_: Throwable) {
            false
        }
    }

    fun emitCurrentMediaState() {
        val ctrl = activeController
        val audio = getSystemService(Context.AUDIO_SERVICE) as? AudioManager
        val vol = audio?.getStreamVolume(AudioManager.STREAM_MUSIC) ?: 0
        val maxVol = audio?.getStreamMaxVolume(AudioManager.STREAM_MUSIC) ?: 15

        if (ctrl == null) {
            onMediaStateCallback?.invoke(
                JSONObject().apply {
                    put("active", false)
                    put("playing", false)
                    put("title", "")
                    put("artist", "")
                    put("album", "")
                    put("appName", "")
                    put("durationMs", 0L)
                    put("positionMs", 0L)
                    put("volume", vol)
                    put("maxVolume", maxVol)
                }
            )
            return
        }

        val md = ctrl.metadata
        val ps = ctrl.playbackState
        val artBmp = md?.getBitmap(MediaMetadata.METADATA_KEY_ALBUM_ART)
            ?: md?.getBitmap(MediaMetadata.METADATA_KEY_ART)
        val artB64 = artBmp?.let { encodeThumbBase64(it) }
        val appName = try {
            val ai = packageManager.getApplicationInfo(ctrl.packageName, 0)
            packageManager.getApplicationLabel(ai).toString()
        } catch (_: Throwable) {
            ctrl.packageName
        }

        val obj = JSONObject().apply {
            put("active", true)
            put("playing", ps?.state == PlaybackState.STATE_PLAYING)
            put("title", md?.getString(MediaMetadata.METADATA_KEY_TITLE) ?: "")
            put("artist", md?.getString(MediaMetadata.METADATA_KEY_ARTIST) ?: "")
            put("album", md?.getString(MediaMetadata.METADATA_KEY_ALBUM) ?: "")
            put("appName", appName)
            put("durationMs", md?.getLong(MediaMetadata.METADATA_KEY_DURATION) ?: 0L)
            put("positionMs", ps?.let {
                currentPositionMs(
                    it.position, it.lastPositionUpdateTime, it.playbackSpeed,
                    it.state == PlaybackState.STATE_PLAYING, SystemClock.elapsedRealtime()
                )
            } ?: 0L)
            put("volume", vol)
            put("maxVolume", maxVol)
            if (artB64 != null) put("artworkB64", artB64)
        }
        onMediaStateCallback?.invoke(obj)
    }

    private fun setupMediaObserver() {
        try {
            val mgr = getSystemService(Context.MEDIA_SESSION_SERVICE) as? MediaSessionManager ?: return
            mediaSessionManager = mgr
            val cn = ComponentName(this, NotificationMirrorService::class.java)
            mgr.addOnActiveSessionsChangedListener(sessionsListener, cn)
            bindPrimaryMediaController(mgr.getActiveSessions(cn))
        } catch (_: Throwable) {}
    }

    private fun teardownMediaObserver() {
        try { activeController?.unregisterCallback(mediaCallback) } catch (_: Throwable) {}
        activeController = null
        try { mediaSessionManager?.removeOnActiveSessionsChangedListener(sessionsListener) } catch (_: Throwable) {}
    }

    private fun bindPrimaryMediaController(controllers: List<MediaController>?) {
        try { activeController?.unregisterCallback(mediaCallback) } catch (_: Throwable) {}
        val picked = controllers?.firstOrNull { it.playbackState?.state == PlaybackState.STATE_PLAYING }
            ?: controllers?.firstOrNull()
        activeController = picked
        picked?.registerCallback(mediaCallback)
        emitCurrentMediaState()
    }

    private fun findReplyAction(n: Notification): Pair<Notification.Action, RemoteInput>? {
        val actions = n.actions ?: return null
        for (a in actions) {
            val ri = a.remoteInputs?.firstOrNull { it.allowFreeFormInput }
            if (ri != null && a.actionIntent != null) return a to ri
        }
        return null
    }

    private fun encodeThumbBase64(bmp: Bitmap): String {
        val scaled = Bitmap.createScaledBitmap(bmp, 220, 220, true)
        val out = ByteArrayOutputStream()
        scaled.compress(Bitmap.CompressFormat.JPEG, 75, out)
        if (scaled !== bmp) scaled.recycle()
        return Base64.encodeToString(out.toByteArray(), Base64.NO_WRAP)
    }

    companion object {
        @Volatile private var instanceRef: WeakReference<NotificationMirrorService>? = null
        @Volatile var isBound: Boolean = false
        @Volatile var onNotificationPostedCallback: ((String, JSONObject) -> Unit)? = null
        @Volatile var onNotificationRemovedCallback: ((String) -> Unit)? = null
        @Volatile var onMediaStateCallback: ((JSONObject) -> Unit)? = null
        @Volatile var onListenerStatusChanged: ((Boolean) -> Unit)? = null

        fun current(): NotificationMirrorService? = instanceRef?.get()

        fun isAccessGranted(context: Context): Boolean {
            val flat = Settings.Secure.getString(context.contentResolver, "enabled_notification_listeners") ?: return false
            val target = ComponentName(context, NotificationMirrorService::class.java).flattenToString()
            val shortTarget = ComponentName(context, NotificationMirrorService::class.java).flattenToShortString()
            return flat.split(':').any { it.equals(target, ignoreCase = true) || it.equals(shortTarget, ignoreCase = true) }
        }

        fun ensureRebound(context: Context) {
            if (!isAccessGranted(context)) return
            if (current() != null) return
            try {
                requestRebind(ComponentName(context, NotificationMirrorService::class.java))
            } catch (_: Throwable) {}
        }
    }
}
