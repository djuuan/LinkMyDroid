package io.github.djuuan.linkmydroid.protocol

import android.net.Uri
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import java.util.Base64
import javax.crypto.Cipher
import javax.crypto.Mac
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

enum class LMDDirection(val code: Byte) {
    MAC_TO_PHONE(1),
    PHONE_TO_MAC(2);

    companion object {
        fun fromCode(code: Byte): LMDDirection =
            entries.firstOrNull { it.code == code }
                ?: throw IllegalArgumentException("Invalid LMD direction: $code")
    }
}

enum class LMDFrameType(val code: Byte) {
    PING(0x01),
    PONG(0x02),
    DEVICE_STATUS(0x03),

    CLIPBOARD_TEXT(0x10),
    CLIPBOARD_IMAGE(0x11),

    FILE_OFFER(0x20),
    FILE_RESUME(0x21),
    FILE_CHUNK(0x22),
    FILE_ACK(0x23),
    FILE_CANCEL(0x24),

    NOTIFICATION_POST(0x30),
    NOTIFICATION_REMOVE(0x31),
    NOTIFICATION_REPLY(0x32),

    SMS_LIST_REQ(0x40),
    SMS_LIST_RES(0x41),
    SMS_MESSAGES_REQ(0x42),
    SMS_MESSAGES_RES(0x43),
    SMS_SEND_REQ(0x44),
    SMS_SEND_RES(0x45),

    PHOTOS_LIST_REQ(0x50),
    PHOTOS_LIST_RES(0x51),
    PHOTO_THUMB_REQ(0x52),
    PHOTO_THUMB_RES(0x53),
    PHOTO_FULL_REQ(0x54),
    PHOTO_FULL_RES(0x55),

    MEDIA_STATE(0x60),
    MEDIA_COMMAND(0x61),

    LOCK_MAC(0x70),

    SCREEN_REQ(0x80.toByte()),
    SCREEN_STATE(0x81.toByte()),
    DISPLAY_REQ(0x82.toByte());

    companion object {
        fun fromCode(code: Byte): LMDFrameType =
            entries.firstOrNull { it.code == code }
                ?: throw IllegalArgumentException("Unknown frame type: ${code.toInt() and 0xFF}")
    }
}

data class LMDDerivedKeys(
    val macToPhone: ByteArray,
    val phoneToMac: ByteArray,
    val relayRoomId: String
) {
    fun keyFor(direction: LMDDirection): ByteArray = when (direction) {
        LMDDirection.MAC_TO_PHONE -> macToPhone
        LMDDirection.PHONE_TO_MAC -> phoneToMac
    }

    companion object {
        fun derive(masterKey: ByteArray, pairId: String): LMDDerivedKeys {
            require(masterKey.size == 32) { "masterKey must be 32 bytes" }
            val salt = "LMD1:$pairId".toByteArray(Charsets.UTF_8)
            val macToPhone = hkdfSha256(masterKey, salt, "mac->phone".toByteArray(Charsets.UTF_8), 32)
            val phoneToMac = hkdfSha256(masterKey, salt, "phone->mac".toByteArray(Charsets.UTF_8), 32)
            val roomId = hmacSha256(masterKey, "LMD1:relay-room:$pairId".toByteArray(Charsets.UTF_8)).toHexString()
            return LMDDerivedKeys(macToPhone, phoneToMac, roomId)
        }

        private fun hmacSha256(key: ByteArray, data: ByteArray): ByteArray {
            val mac = Mac.getInstance("HmacSHA256")
            mac.init(SecretKeySpec(key, "HmacSHA256"))
            return mac.doFinal(data)
        }

        private fun hkdfSha256(ikm: ByteArray, salt: ByteArray, info: ByteArray, outLen: Int): ByteArray {
            val prk = hmacSha256(salt, ikm)
            val okm = ByteArrayOutputStream(outLen)
            var t = ByteArray(0)
            var counter = 1
            while (okm.size() < outLen) {
                val input = ByteArray(t.size + info.size + 1)
                System.arraycopy(t, 0, input, 0, t.size)
                System.arraycopy(info, 0, input, t.size, info.size)
                input[input.size - 1] = counter.toByte()
                t = hmacSha256(prk, input)
                okm.write(t)
                counter++
            }
            return okm.toByteArray().copyOf(outLen)
        }
    }
}

data class LMDDecodedFrame(
    val direction: LMDDirection,
    val frameType: LMDFrameType,
    val epoch: Int,
    val seq: Long,
    val payload: ByteArray
)

data class PairingConfig(
    val pairId: String,
    val masterKeyB64Url: String,
    val macId: String,
    val macName: String,
    val lanHost: String?,
    val lanPort: Int,
    val bleUuid: String,
    val relayUrl: String?,
    val relayToken: String?
) {
    fun masterKeyBytes(): ByteArray = base64UrlDecode(masterKeyB64Url)
    fun deriveKeys(): LMDDerivedKeys = LMDDerivedKeys.derive(masterKeyBytes(), pairId)

    companion object {
        fun parseQrUri(rawUri: String): PairingConfig? {
            return try {
                val uri = Uri.parse(rawUri.trim())
                if (uri.scheme != "linkmydroid" || uri.host != "pair") return null
                if (uri.getQueryParameter("v") != "1") return null
                val pid = uri.getQueryParameter("pid")?.takeIf { it.isNotEmpty() } ?: return null
                val k = uri.getQueryParameter("k")?.takeIf { it.isNotEmpty() } ?: return null
                if (base64UrlDecode(k).size != 32) return null
                val mid = uri.getQueryParameter("mid")?.takeIf { it.isNotEmpty() } ?: return null
                val name = uri.getQueryParameter("name") ?: "Mac"
                val host = uri.getQueryParameter("host")?.takeIf { it.isNotBlank() }
                val port = uri.getQueryParameter("port")?.toIntOrNull() ?: 47821
                val ble = uri.getQueryParameter("ble")?.takeIf { it.isNotBlank() } ?: return null
                val relay = uri.getQueryParameter("relay")?.takeIf { it.isNotBlank() }
                val rtok = uri.getQueryParameter("rtok")?.takeIf { it.isNotBlank() }
                PairingConfig(pid, k, mid, name, host, port, ble, relay, rtok)
            } catch (_: Throwable) {
                null
            }
        }
    }
}

object LMDCodec {
    val MAGIC = "LMD1".toByteArray(Charsets.US_ASCII)
    const val MAX_FRAME_BYTES = 2 * 1024 * 1024
    const val HEADER_SIZE = 18
    const val TAG_SIZE = 16

    fun encodeFrame(
        keys: LMDDerivedKeys,
        direction: LMDDirection,
        frameType: LMDFrameType,
        epoch: Int,
        seq: Long,
        plaintext: ByteArray
    ): ByteArray {
        val aad = ByteBuffer.allocate(HEADER_SIZE).order(ByteOrder.BIG_ENDIAN).apply {
            put(MAGIC)
            put(direction.code)
            put(frameType.code)
            putInt(epoch)
            putLong(seq)
        }.array()

        val nonce = ByteBuffer.allocate(12).order(ByteOrder.BIG_ENDIAN).apply {
            putInt(epoch)
            putLong(seq)
        }.array()

        val cipher = Cipher.getInstance("ChaCha20-Poly1305")
        cipher.init(Cipher.ENCRYPT_MODE, SecretKeySpec(keys.keyFor(direction), "ChaCha20"), IvParameterSpec(nonce))
        cipher.updateAAD(aad)
        val cipherAndTag = cipher.doFinal(plaintext)

        val bodyLen = aad.size + cipherAndTag.size
        require(bodyLen <= MAX_FRAME_BYTES) { "Frame too large: $bodyLen" }

        return ByteBuffer.allocate(4 + bodyLen).order(ByteOrder.BIG_ENDIAN).apply {
            putInt(bodyLen)
            put(aad)
            put(cipherAndTag)
        }.array()
    }

    fun decodeWireFrame(
        wire: ByteArray,
        keys: LMDDerivedKeys,
        expectedDirection: LMDDirection? = null
    ): LMDDecodedFrame {
        require(wire.size >= 4 + HEADER_SIZE + TAG_SIZE) { "Wire frame too short" }
        val bodyLen = ByteBuffer.wrap(wire, 0, 4).order(ByteOrder.BIG_ENDIAN).int
        require(bodyLen in (HEADER_SIZE + TAG_SIZE)..MAX_FRAME_BYTES) { "Invalid bodyLen $bodyLen" }
        require(wire.size == 4 + bodyLen) { "Length mismatch" }
        return decodeFrameBody(wire.copyOfRange(4, wire.size), keys, expectedDirection)
    }

    fun decodeFrameBody(
        body: ByteArray,
        keys: LMDDerivedKeys,
        expectedDirection: LMDDirection? = null
    ): LMDDecodedFrame {
        require(body.size >= HEADER_SIZE + TAG_SIZE) { "Frame body too short" }
        require(body.size <= MAX_FRAME_BYTES) { "Frame body too large" }
        for (i in 0..3) {
            require(body[i] == MAGIC[i]) { "Bad LMD1 magic" }
        }
        val dir = LMDDirection.fromCode(body[4])
        if (expectedDirection != null) {
            require(dir == expectedDirection) { "Unexpected direction $dir" }
        }
        val fType = LMDFrameType.fromCode(body[5])
        val bb = ByteBuffer.wrap(body, 6, 12).order(ByteOrder.BIG_ENDIAN)
        val epoch = bb.int
        val seq = bb.long

        val aad = body.copyOfRange(0, HEADER_SIZE)
        val nonce = body.copyOfRange(6, 18)
        val cipherAndTag = body.copyOfRange(HEADER_SIZE, body.size)

        val cipher = Cipher.getInstance("ChaCha20-Poly1305")
        cipher.init(Cipher.DECRYPT_MODE, SecretKeySpec(keys.keyFor(dir), "ChaCha20"), IvParameterSpec(nonce))
        cipher.updateAAD(aad)
        val plaintext = cipher.doFinal(cipherAndTag)
        return LMDDecodedFrame(dir, fType, epoch, seq, plaintext)
    }

    fun packBinaryEnvelope(jsonBytes: ByteArray, binary: ByteArray): ByteArray {
        return ByteBuffer.allocate(4 + jsonBytes.size + binary.size).order(ByteOrder.BIG_ENDIAN).apply {
            putInt(jsonBytes.size)
            put(jsonBytes)
            put(binary)
        }.array()
    }

    fun unpackBinaryEnvelope(data: ByteArray): Pair<ByteArray, ByteArray> {
        require(data.size >= 4) { "Envelope too short" }
        val jsonLen = ByteBuffer.wrap(data, 0, 4).order(ByteOrder.BIG_ENDIAN).int
        require(jsonLen >= 0 && 4 + jsonLen <= data.size) { "Invalid jsonLen $jsonLen" }
        return data.copyOfRange(4, 4 + jsonLen) to data.copyOfRange(4 + jsonLen, data.size)
    }

    fun packFileChunk(transferId: String, offset: Long, chunk: ByteArray): ByteArray {
        val idBytes = transferId.toByteArray(Charsets.UTF_8).let { if (it.size > 255) it.copyOf(255) else it }
        return ByteBuffer.allocate(1 + idBytes.size + 8 + chunk.size).order(ByteOrder.BIG_ENDIAN).apply {
            put(idBytes.size.toByte())
            put(idBytes)
            putLong(offset)
            put(chunk)
        }.array()
    }

    data class FileChunkPacket(val transferId: String, val offset: Long, val data: ByteArray)

    fun unpackFileChunk(data: ByteArray): FileChunkPacket {
        require(data.size >= 10) { "Chunk packet too short" }
        val idLen = data[0].toInt() and 0xFF
        require(1 + idLen + 8 <= data.size) { "Invalid idLen" }
        val tid = String(data, 1, idLen, Charsets.UTF_8)
        val offset = ByteBuffer.wrap(data, 1 + idLen, 8).order(ByteOrder.BIG_ENDIAN).long
        val bytes = data.copyOfRange(1 + idLen + 8, data.size)
        return FileChunkPacket(tid, offset, bytes)
    }

    fun sanitizeRelativePath(raw: String): String {
        val normalized = raw.replace('\\', '/')
        val parts = mutableListOf<String>()
        for (seg in normalized.split('/')) {
            if (seg.isEmpty() || seg == "." || seg == "..") continue
            if (seg.any { it.code < 0x20 }) continue
            val clean = seg.replace(':', '_')
            if (clean.isNotEmpty()) parts.add(clean)
        }
        return if (parts.isEmpty()) "unnamed_file" else parts.joinToString("/")
    }
}

fun ByteArray.toHexString(): String = joinToString("") { "%02x".format(it.toInt() and 0xFF) }

fun String.hexToBytes(): ByteArray {
    require(length % 2 == 0) { "Odd hex length" }
    return ByteArray(length / 2) { i ->
        substring(i * 2, i * 2 + 2).toInt(16).toByte()
    }
}

fun base64UrlEncode(bytes: ByteArray): String =
    Base64.getUrlEncoder().withoutPadding().encodeToString(bytes)

fun base64UrlDecode(text: String): ByteArray =
    Base64.getUrlDecoder().decode(text)

fun ByteArray.sha256Hex(): String =
    MessageDigest.getInstance("SHA-256").digest(this).toHexString()
