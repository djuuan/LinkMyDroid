package io.github.djuuan.linkmydroid.service

import org.json.JSONObject
import java.nio.ByteBuffer
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/**
 * What the phone and the Mac agree on for screen sharing without ADB. Kept free of `Context`, so plain
 * JVM tests cover it.
 *
 * The Mac opens a port just for this and names it, with a random salt, in a `SCREEN_REQ` frame.
 * The phone connects there and sends H.264 (Annex B, one picture per packet), each packet as
 * `length (u32 BE) || ChaCha20-Poly1305(picture)`. The Mac sends its [Command]s back the same way, without
 * the length as they are all [COMMAND_SIZE]. Closing the connection ends it from either side. Shared
 * vectors: `protocol/screen-share.json`.
 *
 * [DisplayActivity] runs it the other way round, after a `DISPLAY_REQ` frame: the Mac sends the pictures, of a
 * display it adds for this phone, and the phone the commands. Those are all [Kind.REFRESH] with the picture's
 * width and height in pixels: one to begin, then one for each picture it has taken. The Mac leaves only a few
 * unanswered, so the delay can't grow on slow Wi-Fi.
 */
internal object ScreenShare {
    sealed interface Request {
        class Start(val port: Int, val salt: ByteArray) : Request
        data object Cancel : Request
    }

    /** A `SCREEN_REQ` from the Mac, or null when it isn't one we understand. */
    fun parse(json: String): Request? = try {
        val o = JSONObject(json)
        val port = o.optInt("port")
        when {
            o.optBoolean("cancel") -> Request.Cancel
            port in 1..65535 -> Request.Start(port, Base64.getDecoder().decode(o.getString("salt"))).takeIf { it.salt.size == 16 }
            else -> null
        }
    } catch (e: Exception) {
        null
    }

    /** The key for one session, so its packet counter can start at zero. */
    fun sessionKey(pairingKey: ByteArray, salt: ByteArray): ByteArray = hmac(pairingKey, salt + "screen".toByteArray())

    /** The Mac's direction has its own: both count from zero, and one key may never seal two packets with one number. */
    fun controlKey(sessionKey: ByteArray): ByteArray = hmac(sessionKey, "control".toByteArray())

    private fun hmac(key: ByteArray, data: ByteArray): ByteArray =
        Mac.getInstance("HmacSHA256").run {
            init(SecretKeySpec(key, "HmacSHA256"))
            doFinal(data)
        }

    private fun nonce(counter: Long) = IvParameterSpec(ByteBuffer.allocate(12).putInt(0).putLong(counter).array())

    /** Encrypts the packets of one session, in order. */
    class Sealer(key: ByteArray) {
        private val key = SecretKeySpec(key, "ChaCha20")
        private val cipher = Cipher.getInstance("ChaCha20-Poly1305")
        private var counter = 0L

        fun seal(plain: ByteArray, at: Long = counter): ByteArray {
            cipher.init(Cipher.ENCRYPT_MODE, key, nonce(at))
            counter = at + 1
            return cipher.doFinal(plain)
        }
    }

    /** In the order of their numbers on the wire. */
    enum class Kind { REFRESH, DOWN, MOVE, UP, BACK, HOME }

    /** What the Mac wants, and for a touch where: 0..65535 across and down the picture. */
    data class Command(val kind: Kind, val x: Int, val y: Int) {
        fun bytes(): ByteArray = ByteBuffer.allocate(5).put(kind.ordinal.toByte()).putShort(x.toShort()).putShort(y.toShort()).array()
    }

    /** kind (u8), x and y (u16 BE), and the seal's tag. */
    const val COMMAND_SIZE = 5 + 16

    /** Decrypts the Mac's packets of one session, in order. Throws on anything else. */
    class Opener(key: ByteArray) {
        private val key = SecretKeySpec(key, "ChaCha20")
        private val cipher = Cipher.getInstance("ChaCha20-Poly1305")
        private var counter = 0L

        fun openPicture(packet: ByteArray, at: Long = counter): ByteArray {
            cipher.init(Cipher.DECRYPT_MODE, key, nonce(at))
            return cipher.doFinal(packet).also { counter = at + 1 }
        }

        fun open(packet: ByteArray): Command {
            val plain = ByteBuffer.wrap(openPicture(packet))
            return Command(Kind.entries[plain.get().toInt()], plain.getShort().toInt() and 0xFFFF, plain.getShort().toInt() and 0xFFFF)
        }
    }

    /** Commands that wait for the touch before them to be carried out. Only a move gives way, to a newer one. */
    class Queue {
        private val waiting = ArrayDeque<Command>()

        fun add(command: Command) {
            if (command.kind == Kind.MOVE && waiting.lastOrNull()?.kind == Kind.MOVE) waiting.removeLast()
            waiting.addLast(command)
        }

        fun next(): Command? = waiting.removeFirstOrNull()
    }

    /** [width] x [height] shrunk to at most [longest], in the multiples of 8 that video encoders want. */
    fun fit(width: Int, height: Int, longest: Int): Pair<Int, Int> {
        val scale = minOf(1.0, longest.toDouble() / maxOf(width, height))
        fun side(v: Int) = maxOf(8, (v * scale).toInt() / 8 * 8)
        return side(width) to side(height)
    }
}
