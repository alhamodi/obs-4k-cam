package com.obscam.srt4k

import com.obscam.srt4k.model.StreamConfigValidator
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class StreamConfigValidatorTest {

  @Test
  fun validIpv4AndHostnameAccepted() {
    assertTrue(StreamConfigValidator.isValidHost("192.168.43.1"))
    assertTrue(StreamConfigValidator.isValidHost("10.122.185.36"))
    assertTrue(StreamConfigValidator.isValidHost("obs-mac.local"))
  }

  @Test
  fun invalidHostRejected() {
    assertFalse(StreamConfigValidator.isValidHost(""))
    assertFalse(StreamConfigValidator.isValidHost("999.168.1.1"))
    assertFalse(StreamConfigValidator.isValidHost("bad host name"))
    assertFalse(StreamConfigValidator.isValidHost("a..b"))
  }

  @Test
  fun configValidationChecksPortLatencyBitrateAndPassphrase() {
    assertTrue(StreamConfigValidator.validateConfig("192.168.1.10", 9000, 50, 16, "").isValid)
    assertTrue(StreamConfigValidator.validateConfig("192.168.1.10", 9000, 50, 16, "SecretPass123").isValid)

    assertEquals("INVALID_PORT", StreamConfigValidator.validateConfig("192.168.1.10", 0, 50, 16, "").errorCode)
    assertEquals("INVALID_PORT", StreamConfigValidator.validateConfig("192.168.1.10", 70000, 50, 16, "").errorCode)
    assertEquals("INVALID_LATENCY", StreamConfigValidator.validateConfig("192.168.1.10", 9000, 5, 16, "").errorCode)
    assertEquals("INVALID_BITRATE", StreamConfigValidator.validateConfig("192.168.1.10", 9000, 50, 100, "").errorCode)
    assertEquals("INVALID_PASSPHRASE_LENGTH", StreamConfigValidator.validateConfig("192.168.1.10", 9000, 50, 16, "short").errorCode)
  }

  @Test
  fun androidSrtUrlIncludesNonEmptyStreamId() {
    assertEquals(
      "srt://192.168.43.1:9000?streamid=obscam",
      StreamConfigValidator.buildAndroidSrtUrl(" 192.168.43.1 ", 9000)
    )
  }
}
