package com.obscam.srt4k

import com.obscam.srt4k.network.ObsDiscovery
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class HeartbeatProtocolTest {

  @Test
  fun formatHeartbeatSanitizesDelimitersAndClampsBattery() {
    val msg = ObsDiscovery.formatHeartbeat(
      deviceId = "pixel|8",
      deviceName = "Pixel 8|Pro",
      state = "LIVE",
      srtPort = 9002,
      resolution = "3840x2160",
      fps = 30,
      mbps = 16.25,
      quality = "EXCELLENT",
      rttMs = 12,
      batteryPct = 105
    )
    assertEquals("OBS4K_HEARTBEAT|pixel-8|Pixel 8-Pro|Android|LIVE|9002|3840x2160|30|16.25|EXCELLENT|12|100", msg)
  }

  @Test
  fun parseTallyReplyHandlesProgramPreviewAndInvalid() {
    val prog = ObsDiscovery.parseTallyReply("OBS4K_TALLY|PROGRAM|1|1")
    assertNotNull(prog)
    assertEquals("PROGRAM", prog?.tally)
    assertTrue(prog?.obsStreaming == true)
    assertTrue(prog?.obsRecording == true)

    val prev = ObsDiscovery.parseTallyReply("OBS4K_TALLY|PREVIEW|0|0")
    assertEquals("PREVIEW", prev?.tally)
    assertTrue(prev?.obsStreaming == false)

    assertNull(ObsDiscovery.parseTallyReply("INVALID"))
    assertNull(ObsDiscovery.parseTallyReply("OBS4K_TALLY|UNKNOWN|0|0"))
  }
}
