package io.github.djuuan.linkmydroid.service

import org.json.JSONObject
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.security.GeneralSecurityException
import java.util.Base64

class ScreenShareTest {
    private val vectors = JSONObject(
        listOf("../../protocol", "../protocol", "protocol").map { File(it, "screen-share.json") }.first { it.exists() }.readText()
    )
    private fun bytes(name: String, o: JSONObject = vectors) = Base64.getDecoder().decode(o.getString(name))

    @Test fun sealsLikeTheSharedVectors() {
        val key = ScreenShare.sessionKey(bytes("pairingKey"), bytes("salt"))
        assertArrayEquals(bytes("key"), key)
        val packets = vectors.getJSONArray("packets")
        for (i in 0 until packets.length()) {
            val p = packets.getJSONObject(i)
            assertArrayEquals(bytes("packet", p), ScreenShare.Sealer(key).seal(bytes("plaintext"), p.getLong("counter")))
        }
        val sealer = ScreenShare.Sealer(key)
        assertArrayEquals(bytes("packet", packets.getJSONObject(0)), sealer.seal(bytes("plaintext")))
        assertArrayEquals(bytes("packet", packets.getJSONObject(1)), sealer.seal(bytes("plaintext")))
    }

    @Test fun opensTheMacsCommandsLikeTheSharedVectors() {
        val key = ScreenShare.controlKey(bytes("key"))
        assertArrayEquals(bytes("controlKey"), key)
        val commands = vectors.getJSONArray("commands")
        val opener = ScreenShare.Opener(key)
        for (i in 0 until commands.length()) {
            val c = commands.getJSONObject(i)
            val packet = bytes("packet", c)
            assertEquals(ScreenShare.COMMAND_SIZE, packet.size)
            assertEquals(ScreenShare.Command(ScreenShare.Kind.entries[c.getInt("kind")], c.getInt("x"), c.getInt("y")), opener.open(packet))
        }
        // Neither a repeated command, nor one sealed with the pictures' key.
        assertThrows(GeneralSecurityException::class.java) { opener.open(bytes("packet", commands.getJSONObject(0))) }
        assertThrows(GeneralSecurityException::class.java) { ScreenShare.Opener(bytes("key")).open(bytes("packet", commands.getJSONObject(0))) }
    }

    @Test fun asTheMacsDisplayBothKeysWorkTheOtherWayRound() {
        val hello = vectors.getJSONArray("commands").getJSONObject(6)
        val command = ScreenShare.Command(ScreenShare.Kind.REFRESH, 2400, 1080)
        assertArrayEquals(bytes("packet", hello), ScreenShare.Sealer(bytes("controlKey")).seal(command.bytes(), hello.getLong("counter")))
        val pictures = vectors.getJSONArray("packets")
        val opener = ScreenShare.Opener(bytes("key"))
        for (i in 0..1) assertArrayEquals(bytes("plaintext"), opener.openPicture(bytes("packet", pictures.getJSONObject(i))))
        assertThrows(GeneralSecurityException::class.java) { opener.openPicture(bytes("packet", pictures.getJSONObject(1))) }
    }

    @Test fun onlyMovesGiveWay() {
        val queue = ScreenShare.Queue()
        fun add(kind: ScreenShare.Kind, x: Int) = queue.add(ScreenShare.Command(kind, x, 0))
        add(ScreenShare.Kind.DOWN, 1); add(ScreenShare.Kind.MOVE, 2); add(ScreenShare.Kind.MOVE, 3); add(ScreenShare.Kind.UP, 3)
        add(ScreenShare.Kind.DOWN, 4); add(ScreenShare.Kind.UP, 4); add(ScreenShare.Kind.MOVE, 5)
        val left = generateSequence { queue.next() }.map { it.kind.name.first() + "" + it.x }.toList()
        assertEquals(listOf("D1", "M3", "U3", "D4", "U4", "M5"), left)
    }

    @Test fun readsTheMacsRequest() {
        val start = ScreenShare.parse("""{"port":51234,"salt":"${vectors.getString("salt")}"}""") as ScreenShare.Request.Start
        assertEquals(51234, start.port)
        assertArrayEquals(bytes("salt"), start.salt)
        assertTrue(ScreenShare.parse("""{"cancel":true}""") is ScreenShare.Request.Cancel)
        listOf("""{"level":85}""", """{"port":0,"salt":"AAAA"}""", """{"port":5000,"salt":"AAAA"}""", """{"port":5000}""", "no").forEach {
            assertNull(it, ScreenShare.parse(it))
        }
    }

    @Test fun fitsTheScreenIntoWhatEncodersTake() {
        assertEquals(1008 to 1600, ScreenShare.fit(1248, 1972, 1600)) // folded
        assertEquals(1600 to 1200, ScreenShare.fit(2448, 1848, 1600)) // open
        assertEquals(720 to 1280, ScreenShare.fit(720, 1280, 1600)) // never enlarged
    }
}
