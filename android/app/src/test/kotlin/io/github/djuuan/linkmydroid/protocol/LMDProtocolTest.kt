package io.github.djuuan.linkmydroid.protocol

import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Test
import java.io.File

class LMDProtocolTest {
    private fun loadVectors(): JSONObject {
        val candidates = listOf(
            File("../../protocol/vectors.json"),
            File("../protocol/vectors.json"),
            File("protocol/vectors.json")
        )
        val file = candidates.firstOrNull { it.exists() }
            ?: error("Could not locate protocol/vectors.json from ${File(".").absolutePath}")
        return JSONObject(file.readText(Charsets.UTF_8))
    }

    @Test
    fun canonicalVectorsMatchBitForBit() {
        val vec = loadVectors()
        val crypto = vec.getJSONObject("crypto")
        val masterKey = crypto.getString("masterKeyHex").hexToBytes()
        assertEquals(crypto.getString("masterKeyBase64Url"), base64UrlEncode(masterKey))

        val keys = LMDDerivedKeys.derive(masterKey, crypto.getString("pairId"))
        assertEquals(crypto.getString("macToPhoneKeyHex"), keys.macToPhone.toHexString())
        assertEquals(crypto.getString("phoneToMacKeyHex"), keys.phoneToMac.toHexString())
        assertEquals(crypto.getString("relayRoomId"), keys.relayRoomId)

        val frames = vec.getJSONArray("frames")
        for (i in 0 until frames.length()) {
            val fv = frames.getJSONObject(i)
            val dir = LMDDirection.fromCode(fv.getInt("direction").toByte())
            val type = LMDFrameType.fromCode(fv.getInt("frameType").toByte())
            val epoch = fv.getLong("epoch").toInt()
            val seq = fv.getLong("seq")
            val plain = fv.getString("plaintextHex").hexToBytes()
            val expectedWire = fv.getString("wireHex").hexToBytes()

            val encoded = LMDCodec.encodeFrame(keys, dir, type, epoch, seq, plain)
            assertArrayEquals("Encode mismatch for ${fv.getString("name")}", expectedWire, encoded)

            val decoded = LMDCodec.decodeWireFrame(expectedWire, keys, dir)
            assertEquals(type, decoded.frameType)
            assertEquals(epoch, decoded.epoch)
            assertEquals(seq, decoded.seq)
            assertArrayEquals(plain, decoded.payload)
        }

        val paths = vec.getJSONArray("pathSanitization")
        for (i in 0 until paths.length()) {
            val pv = paths.getJSONObject(i)
            assertEquals(pv.getString("expected"), LMDCodec.sanitizeRelativePath(pv.getString("input")))
        }
    }

    @Test
    fun binaryEnvelopeAndFileChunkRoundtrip() {
        val json = """{"id":"p1"}""".toByteArray(Charsets.UTF_8)
        val bin = byteArrayOf(10, 20, 30, 40)
        val packed = LMDCodec.packBinaryEnvelope(json, bin)
        val (uJson, uBin) = LMDCodec.unpackBinaryEnvelope(packed)
        assertArrayEquals(json, uJson)
        assertArrayEquals(bin, uBin)

        val chunkBytes = byteArrayOf(1, 2, 3, 4, 5)
        val chunkWire = LMDCodec.packFileChunk("tx-42", 131072L, chunkBytes)
        val unpacked = LMDCodec.unpackFileChunk(chunkWire)
        assertEquals("tx-42", unpacked.transferId)
        assertEquals(131072L, unpacked.offset)
        assertArrayEquals(chunkBytes, unpacked.data)
    }
}
