package io.github.djuuan.linkmydroid.service

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.GestureDescription
import android.accessibilityservice.GestureDescription.StrokeDescription
import android.graphics.Path
import android.graphics.Point
import android.os.Handler
import android.os.Looper
import android.view.accessibility.AccessibilityEvent
import io.github.djuuan.linkmydroid.service.ScreenShare.Command
import io.github.djuuan.linkmydroid.service.ScreenShare.Kind

/**
 * Clicks, swipes, Back and Home from the Mac while [ScreenShareService] shows it this screen. Android lets
 * an app touch others only as an accessibility service, which the user switches on in Settings. This one
 * asks for gestures alone (`screen_control.xml`): it is told nothing of what is on the screen.
 */
class ScreenControlService : AccessibilityService() {
    private val main = Handler(Looper.getMainLooper())
    private val queue = ScreenShare.Queue()
    /** The finger that is down, and where. */
    private var finger: StrokeDescription? = null
    private var at = Point()
    private var busy = false

    override fun onServiceConnected() {
        instance = this
        ScreenShareService.instance?.controlChanged()
    }

    override fun onDestroy() {
        instance = null
        ScreenShareService.instance?.controlChanged()
        super.onDestroy()
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) = Unit
    override fun onInterrupt() = Unit

    internal fun run(command: Command) {
        main.post {
            queue.add(command)
            next()
        }
    }

    /** The Mac is gone: don't leave its finger on the screen. */
    fun letGo() {
        main.post {
            if (finger != null || busy) queue.add(Command(Kind.UP, -1, -1))
            next()
        }
    }

    /**
     * One piece of a touch at a time, as a new gesture cancels the one before it. A piece that goes on must
     * start exactly where the last one ended, hence the whole pixels.
     */
    private fun next() {
        while (!busy) {
            val command = queue.next() ?: return
            when (command.kind) {
                Kind.REFRESH -> {}
                Kind.BACK -> performGlobalAction(GLOBAL_ACTION_BACK)
                Kind.HOME -> performGlobalAction(GLOBAL_ACTION_HOME)
                Kind.DOWN -> {
                    at = pixel(command)
                    touch(StrokeDescription(path(at, at), 0, PIECE_MS, true))
                }
                Kind.MOVE, Kind.UP -> finger?.let {
                    val to = if (command.x < 0) at else pixel(command)
                    val piece = it.continueStroke(path(at, to), 0, PIECE_MS, command.kind == Kind.MOVE)
                    at = to
                    touch(piece)
                }
            }
        }
    }

    private fun touch(piece: StrokeDescription) {
        finger = piece.takeIf { it.willContinue() }
        busy = dispatchGesture(GestureDescription.Builder().addStroke(piece).build(), done, main)
        if (!busy) finger = null
    }

    private val done = object : GestureResultCallback() {
        override fun onCompleted(gesture: GestureDescription?) {
            busy = false
            next()
        }

        override fun onCancelled(gesture: GestureDescription?) { // a real finger came in between, for one
            finger = null
            onCompleted(gesture)
        }
    }

    private fun path(from: Point, to: Point) = Path().apply {
        moveTo(from.x.toFloat(), from.y.toFloat())
        if (from != to) lineTo(to.x.toFloat(), to.y.toFloat())
    }

    private fun pixel(command: Command): Point = screenSize().let {
        Point(command.x * (it.x - 1) / 0xFFFF, command.y * (it.y - 1) / 0xFFFF)
    }

    companion object {
        private const val PIECE_MS = 10L

        /** Null while it is switched off. */
        @Volatile var instance: ScreenControlService? = null
            private set
    }
}
