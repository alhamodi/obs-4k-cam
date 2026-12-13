package com.obscam.srt4k.network

import com.obscam.srt4k.model.StreamConfigValidator
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.Socket

data class ConnectionTestReport(
  val hasLocalNetwork: Boolean,
  val localIp: String?,
  val targetReachableViaObsWs: Boolean,
  val targetRttMs: Long?,
  val companionUdpResponsive: Boolean,
  val udpPortBindable: Boolean,
  val passed: Boolean,
  val errorCode: String? = null
)

object ConnectionTester {

  suspend fun runDiagnostics(hostIp: String, srtPort: Int): ConnectionTestReport = withContext(Dispatchers.IO) {
    val nets = ObsDiscovery.collectLocalInterfaces()
    val localIp = nets.firstOrNull()?.ip
    if (nets.isEmpty()) {
      return@withContext ConnectionTestReport(
        hasLocalNetwork = false,
        localIp = null,
        targetReachableViaObsWs = false,
        targetRttMs = null,
        companionUdpResponsive = false,
        udpPortBindable = false,
        passed = false,
        errorCode = "NO_NETWORK"
      )
    }

    if (!StreamConfigValidator.isValidHost(hostIp) || srtPort !in 1..65535) {
      return@withContext ConnectionTestReport(
        hasLocalNetwork = true,
        localIp = localIp,
        targetReachableViaObsWs = false,
        targetRttMs = null,
        companionUdpResponsive = false,
        udpPortBindable = false,
        passed = false,
        errorCode = "INVALID_TARGET"
      )
    }

    var rttMs: Long? = null
    val obsWsOk = runCatching {
      val start = System.nanoTime()
      Socket().use { s ->
        s.connect(InetSocketAddress(hostIp.trim(), 4455), 1200)
      }
      rttMs = (System.nanoTime() - start) / 1_000_000L
      true
    }.getOrDefault(false)

    val companionOk = runCatching {
      DatagramSocket().use { socket ->
        socket.soTimeout = 600
        val payload = "OBS4K_DISCOVER".toByteArray(Charsets.UTF_8)
        val addr = InetAddress.getByName(hostIp.trim())
        socket.send(DatagramPacket(payload, payload.size, addr, 9001))
        val buf = ByteArray(256)
        val reply = DatagramPacket(buf, buf.size)
        socket.receive(reply)
        String(reply.data, 0, reply.length, Charsets.UTF_8).startsWith("OBS4K_HOST|")
      }
    }.getOrDefault(false)

    val udpOk = runCatching {
      DatagramSocket().use { socket ->
        val addr = InetAddress.getByName(hostIp.trim())
        val ping = byteArrayOf(0x00)
        socket.send(DatagramPacket(ping, ping.size, addr, srtPort))
        true
      }
    }.getOrDefault(false)

    val passed = obsWsOk || companionOk || udpOk
    ConnectionTestReport(
      hasLocalNetwork = true,
      localIp = localIp,
      targetReachableViaObsWs = obsWsOk,
      targetRttMs = rttMs,
      companionUdpResponsive = companionOk,
      udpPortBindable = udpOk,
      passed = passed,
      errorCode = if (passed) null else "HOST_UNREACHABLE"
    )
  }
}
