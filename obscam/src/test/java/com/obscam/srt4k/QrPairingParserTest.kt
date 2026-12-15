package com.obscam.srt4k

import com.obscam.srt4k.model.QrPairingParser
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

class QrPairingParserTest {

  @Test
  fun parsesObs4kCamDeepLinkCleanly() {
    val parsed = QrPairingParser.parse(
      "obs4kcam://pair?host=192.168.1.42&port=9002&name=Pixel%208%20Pro&token=abc123"
    )
    assertNotNull(parsed)
    assertEquals("192.168.1.42", parsed?.host)
    assertEquals(9002, parsed?.port)
    assertEquals("Pixel 8 Pro", parsed?.cameraName)
    assertEquals("abc123", parsed?.token)
  }

  @Test
  fun parsesHttpsTunnelPairLink() {
    val parsed = QrPairingParser.parse(
      "https://studio-xyz.trycloudflare.com/pair/tok_secure_99?host=192.168.100.5&port=9004&name=CAM3"
    )
    assertNotNull(parsed)
    assertEquals("tok_secure_99", parsed?.token)
    assertEquals("192.168.100.5", parsed?.host)
    assertEquals(9004, parsed?.port)
    assertEquals("CAM3", parsed?.cameraName)
  }

  @Test
  fun parsesGitHubPagesQueryLink() {
    val parsed = QrPairingParser.parse(
      "https://alhamodi.github.io/obs-4k-cam/pair/?token=tok42&signal=https://demo.trycloudflare.com"
    )
    assertNotNull(parsed)
    assertEquals("tok42", parsed?.token)
    assertEquals("https://demo.trycloudflare.com", parsed?.signalBaseUrl)
  }

  @Test
  fun parsesDirectSrtUrlAndRailwayHttpsUrlCleanly() {
    val srtParsed = QrPairingParser.parse("srt://10.0.1.183:9002?mode=caller&latency=50000")
    assertNotNull(srtParsed)
    assertEquals("10.0.1.183", srtParsed?.host)
    assertEquals(9002, srtParsed?.port)

    val railwayParsed = QrPairingParser.parse("https://obs4k-signaling-production.up.railway.app/pair/TOK_LIVE_1")
    assertNotNull(railwayParsed)
    assertEquals("TOK_LIVE_1", railwayParsed?.token)
    assertEquals("https://obs4k-signaling-production.up.railway.app", railwayParsed?.signalBaseUrl)
  }

  @Test
  fun rejectsInvalidOrEmptyAndDropsOutOfRangePort() {
    assertNull(QrPairingParser.parse(""))
    assertNull(QrPairingParser.parse("not-a-valid-uri-at-all"))
    assertNull(QrPairingParser.parse("https://example.com/no-token"))

    val badPort = QrPairingParser.parse("obs4kcam://pair?host=10.0.0.5&port=99999")
    assertNotNull(badPort)
    assertEquals("10.0.0.5", badPort?.host)
    assertNull(badPort?.port)
  }
}
