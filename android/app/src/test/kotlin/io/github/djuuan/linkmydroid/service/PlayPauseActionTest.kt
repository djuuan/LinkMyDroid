package io.github.djuuan.linkmydroid.service

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PlayPauseActionTest {
    @Test
    fun picksMiddleCompactActionOnlyWhenClear() {
        assertEquals(2, playPauseActionIndex(intArrayOf(1, 2, 3), 5))
        assertEquals(0, playPauseActionIndex(intArrayOf(0), 1))
        assertNull(playPauseActionIndex(intArrayOf(0, 1), 3))
        assertNull(playPauseActionIndex(intArrayOf(), 3))
        assertNull(playPauseActionIndex(null, 3))
        assertNull(playPauseActionIndex(intArrayOf(1, 7, 3), 5))
    }
}
