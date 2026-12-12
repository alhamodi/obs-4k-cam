package com.obscam.srt4k

import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import java.io.File
import java.net.DatagramPacket
import java.net.DatagramSocket
import java.net.Inet4Address
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.NetworkInterface
import java.net.Socket

data class DiscoveryResult(
  val ip: String?,
  val port: Int?,
  val hostName: String?,
  val viaCompanion: Boolean,
  val localIps: List<String>
)

object ObsDiscovery {

  private const val DISCOVERY_UDP_PORT = 9001
  private const val OBS_WS_PORT = 4455
  private const val DISCOVER_PAYLOAD = "OBS4K_DISCOVER"

  private data class LocalNetInfo(
    val ip: String,
    val broadcast: InetAddress?,
    val priority: Int
  )

  suspend fun findObsHost(): DiscoveryResult = withContext(Dispatchers.IO) {
    val nets = collectLocalInterfaces()
    val localIps = nets.map { it.ip }

    // Stage 1: Instant UDP broadcast to OBS 4K Cam Mac companion (< 700ms)
    val udpHit = probeCompanionUdp(nets)
    if (udpHit != null) {
      return@withContext DiscoveryResult(
        ip = udpHit.first,
        port = udpHit.second,
        hostName = udpHit.third,
        viaCompanion = true,
        localIps = localIps
      )
    }

    // Stage 2: Parallel TCP probe on port 4455 (OBS WebSocket) across Hotspot/LAN /24 subnets
    val obsIp = probeObsWebSocketSubnet(nets)
    DiscoveryResult(
      ip = obsIp,
      port = null,
      hostName = null,
      viaCompanion = false,
      localIps = localIps
    )
  }

  private fun collectLocalInterfaces(): List<LocalNetInfo> {
    val result = mutableListOf<LocalNetInfo>()
    val interfaces = runCatching { NetworkInterface.getNetworkInterfaces()?.toList() }.getOrNull() ?: emptyList()
    for (iface in interfaces) {
      val up = runCatching { iface.isUp && !iface.isLoopback }.getOrDefault(false)
      if (!up) continue
      val name = iface.name.lowercase()
      val priority = when {
        name.startsWith("ap") || name.startsWith("swlan") -> 0
        name.startsWith("wlan") -> 1
        name.startsWith("rndis") || name.startsWith("usb") -> 2
        else -> 3
      }
      for (ifaceAddr in iface.interfaceAddresses) {
        val addr = ifaceAddr.address
        if (addr is Inet4Address && !addr.isLoopbackAddress) {
          val host = addr.hostAddress ?: continue
          result.add(LocalNetInfo(ip = host, broadcast = ifaceAddr.broadcast, priority = priority))
        }
      }
    }
    return result.sortedBy { it.priority }
  }

  private fun probeCompanionUdp(nets: List<LocalNetInfo>): Triple<String, Int, String>? {
    return runCatching {
      DatagramSocket().use { socket ->
        socket.broadcast = true
        socket.soTimeout = 700
        val payload = DISCOVER_PAYLOAD.toByteArray(Charsets.UTF_8)
        val targets = linkedSetOf<InetAddress>()
        nets.mapNotNullTo(targets) { it.broadcast }
        targets.add(InetAddress.getByName("255.255.255.255"))

        for (target in targets) {
          runCatching {
            socket.send(DatagramPacket(payload, payload.size, target, DISCOVERY_UDP_PORT))
          }
        }

        val buffer = ByteArray(512)
        val reply = DatagramPacket(buffer, buffer.size)
        val deadline = System.currentTimeMillis() + 700
        while (System.currentTimeMillis() < deadline) {
          socket.receive(reply)
          val text = String(reply.data, 0, reply.length, Charsets.UTF_8).trim()
          if (text.startsWith("OBS4K_HOST|")) {
            val parts = text.split("|")
            val ip = parts.getOrNull(1)?.takeIf { it.isNotBlank() }
              ?: reply.address.hostAddress.orEmpty()
            val port = parts.getOrNull(2)?.toIntOrNull() ?: 9000
            val hostName = parts.getOrNull(3).orEmpty().ifBlank { "Mac OBS" }
            if (ip.isNotBlank()) return@use Triple(ip, port, hostName)
          }
        }
        null
      }
    }.getOrNull()
  }

  private suspend fun probeObsWebSocketSubnet(nets: List<LocalNetInfo>): String? = coroutineScope {
    val localIpSet = nets.map { it.ip }.toSet()
    val candidates = linkedSetOf<String>()

    // Prioritize ARP neighbors if readable
    runCatching {
      val arpFile = File("/proc/net/arp")
      if (arpFile.canRead()) {
        arpFile.readLines().drop(1).forEach { line ->
          val ip = line.trim().split(Regex("\\s+")).firstOrNull()
          if (ip != null && ip !in localIpSet && isValidIpv4(ip)) {
            candidates.add(ip)
          }
        }
      }
    }

    // Add /24 hosts for every active local IPv4 interface
    for (net in nets) {
      val parts = net.ip.split(".")
      if (parts.size != 4) continue
      val prefix = "${parts[0]}.${parts[1]}.${parts[2]}"
      for (host in 1..254) {
        val candidate = "$prefix.$host"
        if (candidate !in localIpSet) {
          candidates.add(candidate)
        }
      }
    }

    val semaphore = Semaphore(64)
    val results = candidates.map { ip ->
      async(Dispatchers.IO) {
        semaphore.withPermit {
          if (isTcpPortOpen(ip, OBS_WS_PORT, 400)) ip else null
        }
      }
    }.awaitAll()

    results.firstOrNull { it != null }
  }

  private fun isTcpPortOpen(ip: String, port: Int, timeoutMs: Int): Boolean {
    return runCatching {
      Socket().use { socket ->
        socket.connect(InetSocketAddress(ip, port), timeoutMs)
        true
      }
    }.getOrDefault(false)
  }

  private fun isValidIpv4(ip: String): Boolean {
    val parts = ip.split(".")
    if (parts.size != 4) return false
    return parts.all { part ->
      val num = part.toIntOrNull() ?: return@all false
      num in 0..255
    }
  }
}
