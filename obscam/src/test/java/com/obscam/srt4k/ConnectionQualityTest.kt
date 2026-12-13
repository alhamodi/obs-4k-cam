package com.obscam.srt4k

import com.obscam.srt4k.model.CodecChoice
import com.obscam.srt4k.model.ConnectionQuality
import com.obscam.srt4k.model.DeviceCapabilities
import com.obscam.srt4k.model.ResolutionTier
import com.obscam.srt4k.model.StreamConfigValidator
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class ConnectionQualityTest {

  @Test
  fun connectionQualityReflectsTelemetry() {
    assertEquals(
      ConnectionQuality.OFFLINE,
      StreamConfigValidator.evaluateConnectionQuality(false, 0, 0, 0, false)
    )
    assertEquals(
      ConnectionQuality.EXCELLENT,
      StreamConfigValidator.evaluateConnectionQuality(true, 15_000, 0, 0, false)
    )
    assertEquals(
      ConnectionQuality.GOOD,
      StreamConfigValidator.evaluateConnectionQuality(true, 60_000, 1, 0, false)
    )
    assertEquals(
      ConnectionQuality.FAIR,
      StreamConfigValidator.evaluateConnectionQuality(true, 150_000, 2, 0, false)
    )
    assertEquals(
      ConnectionQuality.POOR,
      StreamConfigValidator.evaluateConnectionQuality(true, 20_000, 0, 0, true)
    )
  }

  @Test
  fun capabilityGatingRejectsUnsupported4K60() {
    val caps = DeviceCapabilities(
      hasCamera = true,
      supportedResolutions = setOf(ResolutionTier.UHD_4K, ResolutionTier.FHD_1080, ResolutionTier.HD_720),
      supportedFpsFor4K = setOf(24, 30),
      supportedFpsFor1080p = setOf(24, 30, 60),
      supportedFpsFor720p = setOf(24, 30, 60),
      supportsHevc = true,
      supportsH264 = true,
      minZoom = 1f,
      maxZoom = 8f,
      minExposure = -12,
      maxExposure = 12,
      supportsTorch = true,
      supportedAwbModes = listOf(1)
    )

    assertTrue(caps.isCombinationSupported(ResolutionTier.UHD_4K, 30, CodecChoice.HEVC))
    assertFalse(caps.isCombinationSupported(ResolutionTier.UHD_4K, 60, CodecChoice.HEVC))
    assertTrue(caps.isCombinationSupported(ResolutionTier.FHD_1080, 60, CodecChoice.HEVC))
  }
}
