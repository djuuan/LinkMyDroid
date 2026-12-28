package io.github.djuuan.linkmydroid.service

import org.junit.Assert.assertEquals
import org.junit.Test

class CurrentPositionTest {
    @Test
    fun addsPlayedTimeOnlyWhilePlaying() {
        assertEquals(40_000L, currentPositionMs(10_000L, 5_000L, 1f, true, 35_000L))
        assertEquals(55_000L, currentPositionMs(10_000L, 5_000L, 1.5f, true, 35_000L))
        assertEquals(10_000L, currentPositionMs(10_000L, 5_000L, 1f, false, 35_000L))
        assertEquals(-1L, currentPositionMs(-1L, 5_000L, 1f, true, 35_000L))
    }
}
