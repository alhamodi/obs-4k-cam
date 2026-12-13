package com.obscam.srt4k

import com.obscam.srt4k.model.CodecChoice
import com.obscam.srt4k.model.ResolutionTier
import com.obscam.srt4k.model.StreamConfigValidator
import com.obscam.srt4k.model.StreamProfile
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

class ProfileSerializationTest {

  @Test
  fun exportAndImportRoundTripExcludesSecrets() {
    val profiles = listOf(
      StreamProfile(
        id = "p1",
        name = "Studio 4K",
        hostIp = "192.168.43.5",
        port = 9000,
        resolution = ResolutionTier.UHD_4K,
        fps = 30,
        codec = CodecChoice.HEVC,
        bitrateMbps = 16,
        latencyMs = 50,
        audioEnabled = false
      )
    )

    val json = StreamConfigValidator.exportProfilesToJson(profiles)
    assertFalse(json.contains("passphrase", ignoreCase = true))

    val imported = StreamConfigValidator.importProfilesFromJson(json)
    assertEquals(1, imported.size)
    assertEquals("Studio 4K", imported[0].name)
    assertEquals("192.168.43.5", imported[0].hostIp)
    assertEquals(ResolutionTier.UHD_4K, imported[0].resolution)
    assertEquals(CodecChoice.HEVC, imported[0].codec)
  }
}
