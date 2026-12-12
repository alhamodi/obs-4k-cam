package com.obscam.srt4k

import android.content.Context

class StreamPrefs(context: Context) {

  private val prefs = context.getSharedPreferences("obs_4k_cam_prefs", Context.MODE_PRIVATE)

  var hostIp: String
    get() = prefs.getString("host_ip", "") ?: ""
    set(value) = prefs.edit().putString("host_ip", value.trim()).apply()

  var port: Int
    get() = prefs.getInt("port", 9000)
    set(value) = prefs.edit().putInt("port", value.coerceIn(1, 65535)).apply()

  var resolution: String
    get() = prefs.getString("resolution", "4K") ?: "4K"
    set(value) = prefs.edit().putString("resolution", value).apply()

  var fps: Int
    get() = prefs.getInt("fps", 30)
    set(value) = prefs.edit().putInt("fps", if (value == 60) 60 else 30).apply()

  var codec: String
    get() = prefs.getString("codec", "HEVC") ?: "HEVC"
    set(value) = prefs.edit().putString("codec", value).apply()

  var bitrateMbps: Int
    get() = prefs.getInt("bitrate_mbps", 16)
    set(value) = prefs.edit().putInt("bitrate_mbps", value.coerceIn(2, 50)).apply()

  var latencyMs: Int
    get() = prefs.getInt("latency_ms", 50)
    set(value) = prefs.edit().putInt("latency_ms", value.coerceIn(20, 2000)).apply()

  var audioEnabled: Boolean
    get() = prefs.getBoolean("audio_enabled", false)
    set(value) = prefs.edit().putBoolean("audio_enabled", value).apply()
}
