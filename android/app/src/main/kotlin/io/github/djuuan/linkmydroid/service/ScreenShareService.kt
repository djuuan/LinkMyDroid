package io.github.djuuan.linkmydroid.service

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.graphics.Point
import android.graphics.drawable.Icon
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import android.provider.Settings
import android.view.Display
import android.view.Surface
import androidx.core.content.IntentCompat
import io.github.djuuan.linkmydroid.R
import java.io.IOException
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.net.SocketTimeoutException
import java.nio.ByteBuffer
import kotlin.concurrent.thread

/**
 * Sends this phone's screen to the Mac, once [ScreenConsentActivity] has the user's yes. Runs until either
 * side closes the connection, the user stops it from the status bar, or Android does (it ends a capture
 * when the phone locks). Wire format: [ScreenShare].
 */
class ScreenShareService : Service() {
    private val main = Handler(Looper.getMainLooper())
    private val displays by lazy { getSystemService(DisplayManager::class.java) }
    @Volatile private var running = false
    /** Start the encoder over: the screen changed size, or the Mac wants a fresh picture. */
    @Volatile private var restart = false
    @Volatile private var sharing: Point? = null
    @Volatile private var askedForControl = false
    /** When the write that is going on now began, or 0. */
    @Volatile private var sendingSince = 0L
    private var projection: MediaProjection? = null
    private var socket: Socket? = null
    private var awake: PowerManager.WakeLock? = null

    private val displayListener = object : DisplayManager.DisplayListener {
        override fun onDisplayAdded(displayId: Int) = Unit
        override fun onDisplayRemoved(displayId: Int) = Unit
        override fun onDisplayChanged(displayId: Int) {
            if (displayId == Display.DEFAULT_DISPLAY && sharing != null && screenSize() != sharing) restart = true // folded or turned
        }
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (running || intent == null || intent.action == ACTION_STOP) {
            if (intent?.action == ACTION_STOP) stopSharing()
            return START_NOT_STICKY
        }
        // Android's order: the consent first, then this kind of foreground service, then the capture.
        startForeground(NOTIF_ID, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        val consent = IntentCompat.getParcelableExtra(intent, EXTRA_CONSENT, Intent::class.java)
        val host = intent.getStringExtra(EXTRA_HOST)
        val key = intent.getByteArrayExtra(EXTRA_KEY)
        val capture = consent?.let { getSystemService(MediaProjectionManager::class.java).getMediaProjection(android.app.Activity.RESULT_OK, it) }
        if (capture == null || host == null || key == null) {
            stopSharing()
            return START_NOT_STICKY
        }
        projection = capture
        capture.registerCallback(object : MediaProjection.Callback() {
            override fun onStop() = stopSharing()
        }, main)
        displays.registerDisplayListener(displayListener, main)
        // Without this the screen times out, the phone locks, and Android ends the capture.
        @Suppress("DEPRECATION") // its replacement is a flag on a window, and this has none
        awake = getSystemService(PowerManager::class.java)
            .newWakeLock(PowerManager.SCREEN_DIM_WAKE_LOCK, "linkmydroid:screen-share").apply { acquire(MAX_MS) }
        running = true
        instance = this
        thread(name = "screen-share") {
            try {
                val mac = InetSocketAddress(host, intent.getIntExtra(EXTRA_PORT, 0))
                share(capture, mac, ScreenShare.Sealer(key), ScreenShare.Opener(ScreenShare.controlKey(key)))
            } catch (e: Exception) {
                if (running) LinkForegroundService.activeService?.onLog("screen: ended (${e.javaClass.simpleName})")
            } finally {
                main.post { stopSharing() }
            }
        }
        return START_NOT_STICKY
    }

    override fun onDestroy() {
        stopSharing()
        super.onDestroy()
    }

    private fun stopSharing() {
        running = false
        if (instance === this) instance = null
        ScreenControlService.instance?.letGo()
        getSystemService(NotificationManager::class.java).cancel(CONTROL_NOTIF_ID)
        displays.unregisterDisplayListener(displayListener)
        try { socket?.close() } catch (_: IOException) {}
        socket = null
        projection?.stop()
        projection = null
        awake?.let { if (it.isHeld) it.release() }
        awake = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    private fun share(capture: MediaProjection, mac: InetSocketAddress, sealer: ScreenShare.Sealer, opener: ScreenShare.Opener) {
        Socket().use { s ->
            socket = s
            s.tcpNoDelay = true
            // Small on purpose. On slow Wi-Fi a write then blocks and the encoder skips pictures, instead of the
            // delay growing with every picture that waits in line.
            s.sendBufferSize = 128 * 1024
            s.connect(mac, 5_000)
            LinkForegroundService.activeService?.onLog("screen: sharing")
            thread(name = "screen-share-in") {
                s.soTimeout = 2_000
                val packet = ByteArray(ScreenShare.COMMAND_SIZE)
                var have = 0 // outlives a timeout halfway through a packet
                while (running) {
                    try {
                        val read = s.getInputStream().read(packet, have, packet.size - have)
                        if (read < 0) break // the Mac hung up
                        have += read
                        if (have == packet.size) {
                            have = 0
                            run(opener.open(packet))
                        }
                    } catch (_: SocketTimeoutException) {
                        // A Mac that fell asleep takes nothing and never says goodbye; the screen would stay on for it.
                        val since = sendingSince
                        if (since != 0L && SystemClock.elapsedRealtime() - since > STALLED_MS) break
                    } catch (_: Exception) { // the connection broke, or that wasn't our Mac's packet
                        break
                    }
                }
                running = false
                try { s.close() } catch (_: IOException) {} // frees a write that is stuck
            }
            var display: VirtualDisplay? = null
            try {
                while (running) {
                    restart = false
                    val screen = screenSize().also { sharing = it }
                    val (width, height) = ScreenShare.fit(screen.x, screen.y, LONGEST_SIDE)
                    val encoder = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
                    var surface: Surface? = null
                    try {
                        encoder.configure(format(width, height), null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                        surface = encoder.createInputSurface()
                        encoder.start()
                        // One virtual display for the whole session: Android 14 allows no second one per consent.
                        display = display?.apply {
                            resize(width, height, resources.displayMetrics.densityDpi)
                            setSurface(surface)
                        } ?: capture.createVirtualDisplay(
                            "LinkMyDroid", width, height, resources.displayMetrics.densityDpi,
                            DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR, surface, null, null,
                        )
                        send(encoder, s.getOutputStream(), sealer)
                        encoder.stop()
                    } finally {
                        display?.surface = null
                        encoder.release()
                        surface?.release()
                    }
                }
            } finally {
                display?.release()
            }
        }
    }

    private fun run(command: ScreenShare.Command) {
        val control = ScreenControlService.instance
        when {
            command.kind == ScreenShare.Kind.REFRESH -> restart = true
            control != null -> control.run(command)
            !askedForControl -> {
                askedForControl = true
                askForControl()
            }
        }
    }

    /** The Mac clicks, but nothing on this phone may carry that out. Only the user can change that, in Settings. */
    private fun askForControl() {
        LinkForegroundService.activeService?.tellMacAboutScreen("controlOff")
        val settings = PendingIntent.getActivity(
            this, 0, Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK), PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = Notification.Builder(this, LinkForegroundService.CHANNEL_SCREEN_ASK)
            .setContentTitle("Let your Mac click and swipe here?")
            .setContentText("Tap, open Installed apps, turn on LinkMyDroid")
            .setSmallIcon(R.drawable.ic_notification)
            .setAutoCancel(true)
            .setContentIntent(settings)
            .build()
        getSystemService(NotificationManager::class.java).notify(CONTROL_NOTIF_ID, notification)
    }

    /** The user switched [ScreenControlService] on or off. */
    internal fun controlChanged() {
        askedForControl = false
        val nm = getSystemService(NotificationManager::class.java)
        nm.notify(NOTIF_ID, notification())
        if (ScreenControlService.instance == null) return
        nm.cancel(CONTROL_NOTIF_ID)
        LinkForegroundService.activeService?.tellMacAboutScreen("controlOn")
    }

    /** Encoder to socket on this one thread, until the encoder has to start over or it all ends. */
    private fun send(encoder: MediaCodec, out: OutputStream, sealer: ScreenShare.Sealer) {
        val info = MediaCodec.BufferInfo()
        var config = ByteArray(0)
        while (running && !restart) {
            val index = encoder.dequeueOutputBuffer(info, 100_000)
            if (index < 0) continue
            val bytes = ByteArray(info.size)
            encoder.getOutputBuffer(index)?.apply { position(info.offset) }?.get(bytes)
            encoder.releaseOutputBuffer(index, false)
            if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) {
                config = bytes
                continue
            }
            if (bytes.isEmpty()) continue
            // The decoder can start at any key picture, as each brings its settings along.
            val picture = if (info.flags and MediaCodec.BUFFER_FLAG_KEY_FRAME != 0) config + bytes else bytes
            val packet = sealer.seal(picture)
            sendingSince = SystemClock.elapsedRealtime()
            out.write(ByteBuffer.allocate(4 + packet.size).putInt(packet.size).put(packet).array())
            sendingSince = 0
        }
    }

    private fun format(width: Int, height: Int) =
        MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, width, height).apply {
            setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
            setInteger(MediaFormat.KEY_BIT_RATE, 6_000_000)
            setInteger(MediaFormat.KEY_FRAME_RATE, 60)
            setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 10)
            setInteger(MediaFormat.KEY_MAX_B_FRAMES, 0) // those wait for the picture after them
            setInteger(MediaFormat.KEY_PRIORITY, 0) // real time
            setLong(MediaFormat.KEY_REPEAT_PREVIOUS_FRAME_AFTER, 100_000) // sharpens a picture that stands still
        }

    private fun notification(): Notification {
        getSystemService(NotificationManager::class.java)
            .createNotificationChannel(NotificationChannel(CHANNEL, "Screen sharing", NotificationManager.IMPORTANCE_LOW))
        val stop = PendingIntent.getService(
            this, 0, Intent(this, ScreenShareService::class.java).setAction(ACTION_STOP), PendingIntent.FLAG_IMMUTABLE,
        )
        return Notification.Builder(this, CHANNEL)
            .setContentTitle(if (ScreenControlService.instance == null) "Your Mac sees this screen" else "Your Mac sees and controls this screen")
            .setContentText("Ends when you stop it or lock the phone")
            .setSmallIcon(R.drawable.ic_notification)
            .setOngoing(true)
            .addAction(Notification.Action.Builder(Icon.createWithResource(this, R.drawable.ic_notification), "Stop", stop).build())
            .build()
    }

    companion object {
        const val EXTRA_CONSENT = "consent"
        const val EXTRA_HOST = "host"
        const val EXTRA_PORT = "port"
        const val EXTRA_KEY = "key"
        private const val ACTION_STOP = "io.github.djuuan.linkmydroid.STOP_SCREEN_SHARE"
        private const val CHANNEL = "linkmydroid_screen"
        private const val NOTIF_ID = 1007
        private const val CONTROL_NOTIF_ID = 1008
        private const val LONGEST_SIDE = 1600
        private const val STALLED_MS = 10_000L
        private const val MAX_MS = 4 * 60 * 60_000L

        /** Null while nothing is shared. */
        @Volatile var instance: ScreenShareService? = null
            private set
    }
}

/** The screen as it is now, folded or open, upright or on its side. */
internal fun Context.screenSize(): Point = Point().also {
    @Suppress("DEPRECATION") // WindowMetrics needs a window
    getSystemService(DisplayManager::class.java).getDisplay(Display.DEFAULT_DISPLAY).getRealSize(it)
}
