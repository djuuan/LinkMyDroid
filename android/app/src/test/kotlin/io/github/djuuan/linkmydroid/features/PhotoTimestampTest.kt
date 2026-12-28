package io.github.djuuan.linkmydroid.features

import org.junit.Assert.assertEquals
import org.junit.Test

class PhotoTimestampTest {
    @Test
    fun prefersTakenThenModifiedThenAdded() {
        assertEquals(1_700_000_000_123L, photoTimestampMs(1_700_000_000_123L, 1_800_000_000L, 1_900_000_000L))
        assertEquals(1_800_000_000_000L, photoTimestampMs(0L, 1_800_000_000L, 1_900_000_000L))
        assertEquals(1_900_000_000_000L, photoTimestampMs(0L, 0L, 1_900_000_000L))
    }
}
