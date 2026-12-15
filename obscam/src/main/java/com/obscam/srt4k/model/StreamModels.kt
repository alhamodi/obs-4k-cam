package com.obscam.srt4k.model

import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

enum class ResolutionTier(val id: String, val width: Int, val height: Int, val label: String) {
  UHD_4K("4K", 3840, 2160, "4K"),
  FHD_1080("1080p", 1920, 1080, "1080p"),
  HD_720("720p", 1280, 720, "720p");

  companion object {
    fun fromId(id: String?): ResolutionTier = entries.firstOrNull { it.id == id } ?: UHD_4K
  }
}

enum class CodecChoice(val id: String, val label: String, val mimeType: String) {
  HEVC("HEVC", "HEVC (H.265)", "video/hevc"),
  H264("H264", "H.264", "video/avc");

  companion object {
    fun fromId(id: String?): CodecChoice = entries.firstOrNull { it.id == id } ?: HEVC
  }
}

enum class ConnectionQuality {
  EXCELLENT,
  GOOD,
  FAIR,
  POOR,
  OFFLINE
}

enum class ThemeMode(val id: String) {
  DARK("dark"),
  LIGHT("light"),
  SYSTEM("system");

  companion object {
    fun fromId(id: String?): ThemeMode = entries.firstOrNull { it.id == id } ?: DARK
  }
}

enum class AppLanguage(val tag: String) {
  ARABIC("ar"),
  ENGLISH("en"),
  SYSTEM("system");

  companion object {
    fun fromTag(tag: String?): AppLanguage = entries.firstOrNull { it.tag == tag } ?: ARABIC
  }
}

data class StreamProfile(
  val id: String = UUID.randomUUID().toString(),
  val name: String,
  val hostIp: String = "",
  val port: Int = 9000,
  val resolution: ResolutionTier = ResolutionTier.UHD_4K,
  val fps: Int = 30,
  val codec: CodecChoice = CodecChoice.HEVC,
  val bitrateMbps: Int = 16,
  val latencyMs: Int = 50,
  val audioEnabled: Boolean = false,
  val stabilizationEnabled: Boolean = true,
  val bt709Enabled: Boolean = true
) {
  fun toSafeJson(): JSONObject = JSONObject().apply {
    put("id", id)
    put("name", name)
    put("hostIp", hostIp)
    put("port", port)
    put("resolution", resolution.id)
    put("fps", fps)
    put("codec", codec.id)
    put("bitrateMbps", bitrateMbps)
    put("latencyMs", latencyMs)
    put("audioEnabled", audioEnabled)
    put("stabilizationEnabled", stabilizationEnabled)
    put("bt709Enabled", bt709Enabled)
  }

  companion object {
    fun fromJson(obj: JSONObject): StreamProfile = StreamProfile(
      id = obj.optString("id").ifBlank { UUID.randomUUID().toString() },
      name = obj.optString("name", "OBS Profile").ifBlank { "OBS Profile" },
      hostIp = obj.optString("hostIp", "").trim(),
      port = obj.optInt("port", 9000).coerceIn(1, 65535),
      resolution = ResolutionTier.fromId(obj.optString("resolution")),
      fps = obj.optInt("fps", 30).let { if (it in listOf(24, 30, 60)) it else 30 },
      codec = CodecChoice.fromId(obj.optString("codec")),
      bitrateMbps = obj.optInt("bitrateMbps", 16).coerceIn(2, 50),
      latencyMs = obj.optInt("latencyMs", 50).coerceIn(20, 2000),
      audioEnabled = obj.optBoolean("audioEnabled", false),
      stabilizationEnabled = obj.optBoolean("stabilizationEnabled", true),
      bt709Enabled = obj.optBoolean("bt709Enabled", true)
    )

    fun builtInPresets(): List<StreamProfile> = listOf(
      StreamProfile(
        id = "preset-obs-4k30",
        name = "OBS 4K30 Studio (HEVC)",
        resolution = ResolutionTier.UHD_4K,
        fps = 30,
        codec = CodecChoice.HEVC,
        bitrateMbps = 16,
        latencyMs = 50,
        audioEnabled = false
      ),
      StreamProfile(
        id = "preset-obs-1080p60",
        name = "OBS 1080p60 Smooth (HEVC)",
        resolution = ResolutionTier.FHD_1080,
        fps = 60,
        codec = CodecChoice.HEVC,
        bitrateMbps = 12,
        latencyMs = 50,
        audioEnabled = false
      ),
      StreamProfile(
        id = "preset-obs-720p30",
        name = "OBS 720p30 Reliable (H.264)",
        resolution = ResolutionTier.HD_720,
        fps = 30,
        codec = CodecChoice.H264,
        bitrateMbps = 6,
        latencyMs = 120,
        audioEnabled = false
      )
    )
  }
}

data class StreamSessionRecord(
  val id: String = UUID.randomUUID().toString(),
  val startedAtMs: Long,
  val durationSeconds: Long,
  val profileName: String,
  val targetHost: String,
  val resolutionLabel: String,
  val fps: Int,
  val codec: String,
  val avgBitrateMbps: Double,
  val reconnectCount: Int,
  val endReason: String
) {
  fun toJson(): JSONObject = JSONObject().apply {
    put("id", id)
    put("startedAtMs", startedAtMs)
    put("durationSeconds", durationSeconds)
    put("profileName", profileName)
    put("targetHost", targetHost)
    put("resolutionLabel", resolutionLabel)
    put("fps", fps)
    put("codec", codec)
    put("avgBitrateMbps", avgBitrateMbps)
    put("reconnectCount", reconnectCount)
    put("endReason", endReason)
  }

  companion object {
    fun fromJson(obj: JSONObject): StreamSessionRecord = StreamSessionRecord(
      id = obj.optString("id").ifBlank { UUID.randomUUID().toString() },
      startedAtMs = obj.optLong("startedAtMs", 0L),
      durationSeconds = obj.optLong("durationSeconds", 0L),
      profileName = obj.optString("profileName", "-"),
      targetHost = obj.optString("targetHost", "-"),
      resolutionLabel = obj.optString("resolutionLabel", "-"),
      fps = obj.optInt("fps", 30),
      codec = obj.optString("codec", "HEVC"),
      avgBitrateMbps = obj.optDouble("avgBitrateMbps", 0.0),
      reconnectCount = obj.optInt("reconnectCount", 0),
      endReason = obj.optString("endReason", "-")
    )
  }
}

data class DeviceCapabilities(
  val hasCamera: Boolean,
  val supportedResolutions: Set<ResolutionTier>,
  val supportedFpsFor4K: Set<Int>,
  val supportedFpsFor1080p: Set<Int>,
  val supportedFpsFor720p: Set<Int>,
  val supportsHevc: Boolean,
  val supportsH264: Boolean,
  val minZoom: Float,
  val maxZoom: Float,
  val minExposure: Int,
  val maxExposure: Int,
  val supportsTorch: Boolean,
  val supportedAwbModes: List<Int>
) {
  fun supportedFpsFor(tier: ResolutionTier): Set<Int> = when (tier) {
    ResolutionTier.UHD_4K -> supportedFpsFor4K
    ResolutionTier.FHD_1080 -> supportedFpsFor1080p
    ResolutionTier.HD_720 -> supportedFpsFor720p
  }

  fun isCombinationSupported(tier: ResolutionTier, fps: Int, codec: CodecChoice): Boolean {
    if (!hasCamera) return false
    if (tier !in supportedResolutions) return false
    if (fps !in supportedFpsFor(tier)) return false
    if (codec == CodecChoice.HEVC && !supportsHevc) return false
    if (codec == CodecChoice.H264 && !supportsH264) return false
    return true
  }
}

data class ValidationResult(
  val isValid: Boolean,
  val errorCode: String? = null
)

object StreamConfigValidator {

  private val IPV4_REGEX = Regex(
    "^((25[0-5]|2[0-4]\\d|1\\d\\d|[1-9]?\\d)\\.){3}(25[0-5]|2[0-4]\\d|1\\d\\d|[1-9]?\\d)$"
  )
  private val NUMERIC_HOST_REGEX = Regex("^[0-9.]+$")
  private val HOSTNAME_REGEX = Regex("^[a-zA-Z0-9]([a-zA-Z0-9.-]{0,251}[a-zA-Z0-9])?$")

  fun isValidHost(host: String): Boolean {
    val trimmed = host.trim()
    if (trimmed.isEmpty()) return false
    if (NUMERIC_HOST_REGEX.matches(trimmed)) return IPV4_REGEX.matches(trimmed)
    return HOSTNAME_REGEX.matches(trimmed) && !trimmed.contains("..")
  }

  fun validateConfig(
    hostIp: String,
    port: Int,
    latencyMs: Int,
    bitrateMbps: Int,
    passphrase: String
  ): ValidationResult {
    if (!isValidHost(hostIp)) return ValidationResult(false, "INVALID_HOST")
    if (port !in 1..65535) return ValidationResult(false, "INVALID_PORT")
    if (latencyMs !in 20..2000) return ValidationResult(false, "INVALID_LATENCY")
    if (bitrateMbps !in 2..50) return ValidationResult(false, "INVALID_BITRATE")
    if (passphrase.isNotEmpty() && passphrase.length !in 10..79) {
      return ValidationResult(false, "INVALID_PASSPHRASE_LENGTH")
    }
    return ValidationResult(true)
  }

  fun buildAndroidSrtUrl(hostIp: String, port: Int): String =
    "srt://${hostIp.trim()}:$port?streamid=obscam"

  fun evaluateConnectionQuality(
    isStreaming: Boolean,
    rttMicros: Int,
    packetsLostDelta: Int,
    droppedFramesDelta: Long,
    hasCongestion: Boolean
  ): ConnectionQuality {
    if (!isStreaming) return ConnectionQuality.OFFLINE
    val rttMs = rttMicros / 1000
    if (hasCongestion || droppedFramesDelta >= 15 || packetsLostDelta >= 20 || rttMs >= 250) {
      return ConnectionQuality.POOR
    }
    if (droppedFramesDelta >= 5 || packetsLostDelta >= 5 || rttMs >= 120) {
      return ConnectionQuality.FAIR
    }
    if (droppedFramesDelta > 0 || packetsLostDelta > 0 || rttMs >= 50) {
      return ConnectionQuality.GOOD
    }
    return ConnectionQuality.EXCELLENT
  }

  fun exportProfilesToJson(profiles: List<StreamProfile>): String {
    val root = JSONObject()
    root.put("schemaVersion", 2)
    val array = JSONArray()
    profiles.forEach { array.put(it.toSafeJson()) }
    root.put("profiles", array)
    return root.toString(2)
  }

  fun importProfilesFromJson(rawJson: String): List<StreamProfile> {
    val root = JSONObject(rawJson)
    val array = root.optJSONArray("profiles") ?: return emptyList()
    val list = mutableListOf<StreamProfile>()
    for (i in 0 until array.length()) {
      val obj = array.optJSONObject(i) ?: continue
      list.add(StreamProfile.fromJson(obj))
    }
    return list
  }
}

data class QrPairingPayload(
  val host: String?,
  val port: Int?,
  val cameraName: String?,
  val token: String?,
  val signalBaseUrl: String?
)

object QrPairingParser {
  fun parse(raw: String): QrPairingPayload? {
    val trimmed = raw.trim()
    if (trimmed.isEmpty()) return null
    val uri = runCatching { java.net.URI(trimmed) }.getOrNull() ?: return null
    val scheme = uri.scheme?.lowercase() ?: return null
    val params = parseQuery(uri.rawQuery)

    if (scheme == "srt") {
      val host = uri.host?.takeIf { it.isNotBlank() } ?: return null
      val port = uri.port.takeIf { it in 1..65535 }
      return QrPairingPayload(host, port, null, null, null)
    }

    if (scheme == "obs4kcam") {
      val host = params["host"]?.takeIf { it.isNotBlank() }
      val port = params["port"]?.toIntOrNull()?.takeIf { it in 1..65535 }
      val name = params["name"]?.takeIf { it.isNotBlank() }
      val token = params["token"]?.takeIf { it.isNotBlank() }
      val signal = params["signal"]?.takeIf { it.isNotBlank() }
      if (host == null && token == null && port == null) return null
      return QrPairingPayload(host, port, name, token, signal)
    }

    if (scheme == "https" || scheme == "http") {
      var token = params["token"]?.takeIf { it.isNotBlank() }
      if (token == null) {
        val segs = (uri.path ?: "").split('/').filter { it.isNotBlank() }
        val pairIdx = segs.indexOf("pair")
        if (pairIdx >= 0 && pairIdx + 1 < segs.size) {
          token = segs[pairIdx + 1]
        }
      }
      val host = params["host"]?.takeIf { it.isNotBlank() }
      val port = params["port"]?.toIntOrNull()?.takeIf { it in 1..65535 }
      val name = params["name"]?.takeIf { it.isNotBlank() }
      val explicitSignal = params["signal"]?.takeIf { it.isNotBlank() }
      val defaultSignal = if (token != null && !uri.authority.isNullOrBlank()) "${scheme}://${uri.authority}" else null
      val signal = explicitSignal ?: defaultSignal
      if (token == null && host == null) return null
      return QrPairingPayload(host, port, name, token, signal)
    }
    return null
  }

  private fun parseQuery(rawQuery: String?): Map<String, String> {
    if (rawQuery.isNullOrBlank()) return emptyMap()
    val out = linkedMapOf<String, String>()
    for (part in rawQuery.split('&')) {
      if (part.isBlank()) continue
      val eq = part.indexOf('=')
      val rawKey = if (eq >= 0) part.substring(0, eq) else part
      val rawVal = if (eq >= 0) part.substring(eq + 1) else ""
      val key = java.net.URLDecoder.decode(rawKey, "UTF-8")
      val valDecoded = java.net.URLDecoder.decode(rawVal, "UTF-8")
      out[key] = valDecoded
    }
    return out
  }
}
