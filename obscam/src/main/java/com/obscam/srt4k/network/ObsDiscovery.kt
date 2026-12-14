package com.obscam.srt4k.network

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
import java.util.Locale

data class CompanionTallyReply(
  val tally: String,
  val obsStreaming: Boolean,
  val obsRecording: Boolean,
  val commandId: Int? = null,
  val commandPayload: String? = null
)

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

  data class LocalNetInfo(
    val ip: String,
    val broadcast: InetAddress?,
    val priority: Int
  )

  fun collectLocalInterfaces(): List<LocalNetInfo> {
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

  suspend fun findObsHost(): DiscoveryResult = withContext(Dispatchers.IO) {
    val nets = collectLocalInterfaces()
    val localIps = nets.map { it.ip }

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

    val obsIp = probeObsWebSocketSubnet(nets)
    DiscoveryResult(
      ip = obsIp,
      port = null,
      hostName = null,
      viaCompanion = false,
      localIps = localIps
    )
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

  fun isTcpPortOpen(ip: String, port: Int, timeoutMs: Int): Boolean {
    return runCatching {
      Socket().use { socket ->
        socket.connect(InetSocketAddress(ip, port), timeoutMs)
        true
      }
    }.getOrDefault(false)
  }

  fun formatHeartbeat(
    deviceId: String,
    deviceName: String,
    platform: String = "Android",
    state: String,
    srtPort: Int,
    resolution: String,
    fps: Int,
    mbps: Double,
    quality: String,
    rttMs: Int,
    batteryPct: Int,
    tempC: Float = 0f,
    audioDb: Int = -60,
    audioMuted: Boolean = false,
    codec: String = "HEVC"
  ): String {
    val cleanId = deviceId.replace("|", "-").ifBlank { "android-cam" }
    val cleanName = deviceName.replace("|", "-").ifBlank { "Android" }
    val cleanMbps = String.format(Locale.US, "%.2f", mbps.coerceAtLeast(0.0))
    val cleanTemp = String.format(Locale.US, "%.1f", tempC.coerceAtLeast(0f))
    val muteFlag = if (audioMuted) "1" else "0"
    val cleanCodec = codec.replace("|", "-").ifBlank { "HEVC" }
    return "OBS4K_HEARTBEAT|$cleanId|$cleanName|$platform|$state|$srtPort|$resolution|$fps|$cleanMbps|$quality|$rttMs|${batteryPct.coerceIn(0, 100)}|$cleanTemp|$audioDb|$muteFlag|$cleanCodec"
  }

  fun parseTallyReply(raw: String): CompanionTallyReply? {
    val trimmed = raw.trim()
    if (!trimmed.startsWith("OBS4K_TALLY|")) return null
    val parts = trimmed.split("|")
    if (parts.size < 4) return null
    val tally = parts[1].uppercase(Locale.US)
    if (tally != "NONE" && tally != "PREVIEW" && tally != "PROGRAM") return null
    val cmdId = parts.getOrNull(4)?.toIntOrNull()
    val cmdPayload = parts.getOrNull(5)?.takeIf { it.isNotBlank() }
    return CompanionTallyReply(
      tally = tally,
      obsStreaming = parts[2] == "1",
      obsRecording = parts[3] == "1",
      commandId = cmdId,
      commandPayload = cmdPayload
    )
  }

  suspend fun sendCompanionHeartbeat(
    hostIp: String,
    deviceId: String,
    deviceName: String,
    state: String,
    srtPort: Int,
    resolution: String,
    fps: Int,
    mbps: Double,
    quality: String,
    rttMs: Int,
    batteryPct: Int,
    tempC: Float = 0f,
    audioDb: Int = -60,
    audioMuted: Boolean = false,
    codec: String = "HEVC"
  ): CompanionTallyReply? = withContext(Dispatchers.IO) {
    val targetIp = hostIp.trim()
    if (targetIp.isBlank()) return@withContext null
    runCatching {
      DatagramSocket().use { socket ->
        socket.soTimeout = 350
        val payload = formatHeartbeat(
          deviceId = deviceId,
          deviceName = deviceName,
          state = state,
          srtPort = srtPort,
          resolution = resolution,
          fps = fps,
          mbps = mbps,
          quality = quality,
          rttMs = rttMs,
          batteryPct = batteryPct,
          tempC = tempC,
          audioDb = audioDb,
          audioMuted = audioMuted,
          codec = codec
        ).toByteArray(Charsets.UTF_8)
        val addr = InetAddress.getByName(targetIp)
        socket.send(DatagramPacket(payload, payload.size, addr, DISCOVERY_UDP_PORT))

        val buffer = ByteArray(256)
        val reply = DatagramPacket(buffer, buffer.size)
        socket.receive(reply)
        val text = String(reply.data, 0, reply.length, Charsets.UTF_8)
        parseTallyReply(text)
      }
    }.getOrNull()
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
