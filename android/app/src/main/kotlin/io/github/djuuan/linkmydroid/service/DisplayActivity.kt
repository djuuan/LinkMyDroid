package io.github.djuuan.linkmydroid.service

import android.app.Activity
import android.content.Context
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.Surface
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.widget.FrameLayout
import androidx.core.view.WindowCompat
import java.io.DataInputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket
import kotlin.concurrent.thread

/**
 * This phone as one more display of the Mac, for as long as this is on screen. The user opens it from the
 * notification of a `DISPLAY_REQ` ([LinkForegroundService]). Wire format: [ScreenShare].
 */
class DisplayActivity : Activity(), SurfaceHolder.Callback {
    private val main = Handler(Looper.getMainLooper())
    private lateinit var picture: PictureView
    @Volatile private var running = false
    @Volatile private var socket: Socket? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (savedInstanceState != null) return finish() // the Mac's port was for one connection only
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        window.attributes = window.attributes.apply {
            layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_ALWAYS
        }
        WindowCompat.setDecorFitsSystemWindows(window, false)
        picture = PictureView(this)
        picture.holder.addCallback(this)
        setContentView(FrameLayout(this).apply {
            setBackgroundColor(android.graphics.Color.BLACK)
            addView(picture, FrameLayout.LayoutParams(FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT, Gravity.CENTER))
            setOnApplyWindowInsetsListener { view, insets -> // the Mac's menu bar would be under the camera
                val hole = insets.getInsets(WindowInsets.Type.displayCutout())
                view.setPadding(hole.left, hole.top, hole.right, hole.bottom)
                insets
            }
        })
        window.insetsController?.apply {
            systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            hide(WindowInsets.Type.systemBars())
        }
    }

    override fun surfaceCreated(holder: SurfaceHolder) = Unit

    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
        // Turning to landscape and hiding the bars change the size a few times first.
        main.removeCallbacksAndMessages(null)
        if (!running) main.postDelayed({ begin(holder.surface, width, height) }, SETTLE_MS)
    }

    override fun surfaceDestroyed(holder: SurfaceHolder) = end()

    override fun onStop() {
        super.onStop()
        end()
        finish()
    }

    private fun end() {
        main.removeCallbacksAndMessages(null)
        running = false
        try { socket?.close() } catch (_: IOException) {} // frees a read that is waiting
    }

    private fun begin(surface: Surface, width: Int, height: Int) {
        val mac = InetSocketAddress(intent.getStringExtra(ScreenShareService.EXTRA_HOST), intent.getIntExtra(ScreenShareService.EXTRA_PORT, 0))
        val key = intent.getByteArrayExtra(ScreenShareService.EXTRA_KEY) ?: return finish()
        running = true
        thread(name = "display") {
            try {
                show(mac, key, surface, width, height)
            } catch (e: Exception) {
                if (running) LinkForegroundService.activeService?.onLog("display: ended (${e.javaClass.simpleName})")
            } finally {
                running = false
                main.post { finish() }
            }
        }
    }

    private fun show(mac: InetSocketAddress, key: ByteArray, surface: Surface, width: Int, height: Int) {
        val decoder = MediaCodec.createDecoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        var drawer: Thread? = null
        try {
            val abilities = decoder.codecInfo.getCapabilitiesForType(MediaFormat.MIMETYPE_VIDEO_AVC)
            val (w, h) = LONGEST_SIDES.map { ScreenShare.fit(width, height, it) }
                .first { (w, h) -> abilities.videoCapabilities.isSizeSupported(w, h) }
            main.post { picture.show(w, h) }
            decoder.configure(MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, w, h).apply {
                setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, MAX_PICTURE)
                setInteger(MediaFormat.KEY_PRIORITY, 0) // real time
                if (abilities.isFeatureSupported(MediaCodecInfo.CodecCapabilities.FEATURE_LowLatency)) setInteger(MediaFormat.KEY_LOW_LATENCY, 1)
            }, surface, null, 0)
            decoder.start()
            drawer = thread(name = "display-out") { draw(decoder) }
            Socket().use { s ->
                socket = s
                if (!running) return // ended before there was a socket to close
                s.tcpNoDelay = true
                s.soTimeout = SILENCE_MS
                s.connect(mac, 5_000)
                val sealer = ScreenShare.Sealer(ScreenShare.controlKey(key))
                val opener = ScreenShare.Opener(key)
                val ready = ScreenShare.Command(ScreenShare.Kind.REFRESH, w, h).bytes()
                val input = DataInputStream(s.getInputStream().buffered(64 * 1024))
                s.getOutputStream().write(sealer.seal(ready))
                LinkForegroundService.activeService?.onLog("display: showing ${w}x$h")
                while (running) {
                    val length = input.readInt()
                    if (length !in 17..MAX_PICTURE) throw IOException("length $length")
                    decode(decoder, opener.openPicture(ByteArray(length).also(input::readFully)))
                    s.getOutputStream().write(sealer.seal(ready))
                }
            }
        } finally {
            running = false
            drawer?.join()
            decoder.release()
        }
    }

    private fun decode(decoder: MediaCodec, picture: ByteArray) {
        while (running) {
            val index = decoder.dequeueInputBuffer(100_000)
            if (index < 0) continue
            decoder.getInputBuffer(index)!!.put(picture)
            return decoder.queueInputBuffer(index, 0, picture.size, System.nanoTime() / 1000, 0)
        }
    }

    /** On its own thread, so that a picture doesn't wait for the next one to come in. */
    private fun draw(decoder: MediaCodec) {
        val info = MediaCodec.BufferInfo()
        try {
            while (running) {
                val index = decoder.dequeueOutputBuffer(info, 100_000)
                if (index >= 0) decoder.releaseOutputBuffer(index, true)
            }
        } catch (_: IllegalStateException) { // the decoder gave up, or the surface is gone
            end()
        }
    }

    /** As large as fits without stretching the picture, also after the phone is folded or opened. */
    private class PictureView(context: Context) : SurfaceView(context) {
        private var pictureWidth = 0
        private var pictureHeight = 0

        fun show(width: Int, height: Int) {
            pictureWidth = width
            pictureHeight = height
            requestLayout()
        }

        override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
            val width = MeasureSpec.getSize(widthMeasureSpec)
            val height = MeasureSpec.getSize(heightMeasureSpec)
            if (pictureWidth == 0) return setMeasuredDimension(width, height)
            val scale = minOf(width.toFloat() / pictureWidth, height.toFloat() / pictureHeight)
            setMeasuredDimension((pictureWidth * scale).toInt(), (pictureHeight * scale).toInt())
        }
    }

    private companion object {
        /** The first that this phone's decoder takes. */
        val LONGEST_SIDES = listOf(2560, 1920, 1280)
        const val MAX_PICTURE = 4 shl 20
        const val SETTLE_MS = 500L
        /** The Mac repeats its picture every 2 seconds, so by then it is gone. */
        const val SILENCE_MS = 10_000
    }
}
