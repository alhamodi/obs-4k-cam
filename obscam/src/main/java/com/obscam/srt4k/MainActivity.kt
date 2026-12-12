package com.obscam.srt4k

import android.Manifest
import android.annotation.SuppressLint
import android.content.pm.PackageManager
import android.os.Bundle
import android.util.Size
import android.view.GestureDetector
import android.view.MotionEvent
import android.view.SurfaceHolder
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.TextView
import android.widget.Toast
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AppCompatActivity
import androidx.core.content.ContextCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.lifecycleScope
import com.google.android.material.chip.ChipGroup
import com.pedro.common.AudioCodec
import com.pedro.common.ConnectChecker
import com.pedro.common.VideoCodec
import com.pedro.encoder.input.video.CameraHelper
import com.pedro.library.srt.SrtCamera2
import com.pedro.library.view.OpenGlView
import kotlinx.coroutines.launch
import kotlin.math.abs

class MainActivity : AppCompatActivity(), ConnectChecker, SurfaceHolder.Callback {

  private lateinit var prefs: StreamPrefs
  private lateinit var srtCamera2: SrtCamera2

  private lateinit var openGlView: OpenGlView
  private lateinit var statusDot: View
  private lateinit var statusText: TextView
  private lateinit var statsText: TextView
  private lateinit var btnStream: Button
  private lateinit var btnDiscover: ImageButton
  private lateinit var btnSwitchCam: ImageButton
  private lateinit var btnTorch: ImageButton
  private lateinit var btnSettings: ImageButton
  private lateinit var btnDimmer: ImageButton

  private lateinit var settingsOverlay: FrameLayout
  private lateinit var settingsPanel: LinearLayout
  private lateinit var editHostIp: EditText
  private lateinit var editPort: EditText
  private lateinit var chipResGroup: ChipGroup
  private lateinit var chipFpsGroup: ChipGroup
  private lateinit var chipCodecGroup: ChipGroup
  private lateinit var chipBitrateGroup: ChipGroup
  private lateinit var chipLatencyGroup: ChipGroup
  private lateinit var chipAudioGroup: ChipGroup
  private lateinit var btnSaveSettings: Button
  private lateinit var btnCloseSettings: Button
  private lateinit var obsGuideText: TextView

  private lateinit var dimmerOverlay: FrameLayout

  private var surfaceReady = false
  private var activeWidth = 3840
  private var activeHeight = 2160
  private var currentFps = 0
  private var isDimmed = false
  private var userStopped = false

  private val permissionsLauncher = registerForActivityResult(
    ActivityResultContracts.RequestMultiplePermissions()
  ) { results ->
    val camGranted = results[Manifest.permission.CAMERA] == true || hasCameraPermission()
    if (camGranted) {
      startCameraPreview()
    } else {
      updateStatus(StatusTone.ERROR, getString(R.string.status_no_cam_perm))
    }
  }

  private enum class StatusTone { IDLE, CONNECTING, LIVE, ERROR }

  @SuppressLint("ClickableViewAccessibility")
  override fun onCreate(savedInstanceState: Bundle?) {
    super.onCreate(savedInstanceState)
    WindowCompat.setDecorFitsSystemWindows(window, false)
    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    setContentView(R.layout.activity_main)
    hideSystemBars()

    prefs = StreamPrefs(this)
    bindViews()

    srtCamera2 = SrtCamera2(openGlView, this)
    srtCamera2.setFpsListener { fps ->
      currentFps = fps
    }
    openGlView.holder.addCallback(this)

    setupPreviewGestures()
    setupControls()
    loadPrefsIntoUi()

    requestNeededPermissions()

    if (prefs.hostIp.isBlank()) {
      runAutoDiscovery(autoStart = false)
    }
  }

  private fun bindViews() {
    openGlView = findViewById(R.id.openGlView)
    statusDot = findViewById(R.id.statusDot)
    statusText = findViewById(R.id.statusText)
    statsText = findViewById(R.id.statsText)
    btnStream = findViewById(R.id.btnStream)
    btnDiscover = findViewById(R.id.btnDiscover)
    btnSwitchCam = findViewById(R.id.btnSwitchCam)
    btnTorch = findViewById(R.id.btnTorch)
    btnSettings = findViewById(R.id.btnSettings)
    btnDimmer = findViewById(R.id.btnDimmer)

    settingsOverlay = findViewById(R.id.settingsOverlay)
    settingsPanel = findViewById(R.id.settingsPanel)
    editHostIp = findViewById(R.id.editHostIp)
    editPort = findViewById(R.id.editPort)
    chipResGroup = findViewById(R.id.chipResGroup)
    chipFpsGroup = findViewById(R.id.chipFpsGroup)
    chipCodecGroup = findViewById(R.id.chipCodecGroup)
    chipBitrateGroup = findViewById(R.id.chipBitrateGroup)
    chipLatencyGroup = findViewById(R.id.chipLatencyGroup)
    chipAudioGroup = findViewById(R.id.chipAudioGroup)
    btnSaveSettings = findViewById(R.id.btnSaveSettings)
    btnCloseSettings = findViewById(R.id.btnCloseSettings)
    obsGuideText = findViewById(R.id.obsGuideText)

    dimmerOverlay = findViewById(R.id.dimmerOverlay)
  }

  private fun hideSystemBars() {
    val controller = WindowInsetsControllerCompat(window, window.decorView)
    controller.systemBarsBehavior =
      WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
    controller.hide(WindowInsetsCompat.Type.systemBars())
  }

  @SuppressLint("ClickableViewAccessibility")
  private fun setupPreviewGestures() {
    openGlView.setOnTouchListener { view, event ->
      when (event.actionMasked) {
        MotionEvent.ACTION_DOWN -> {
          if (event.pointerCount == 1 && srtCamera2.isOnPreview) {
            runCatching { srtCamera2.tapToFocus(view, event) }
          }
        }
        MotionEvent.ACTION_MOVE -> {
          if (event.pointerCount > 1 && srtCamera2.isOnPreview) {
            runCatching { srtCamera2.setZoom(event) }
          }
        }
      }
      true
    }

    val dimmerTapDetector = GestureDetector(
      this,
      object : GestureDetector.SimpleOnGestureListener() {
        override fun onDoubleTap(e: MotionEvent): Boolean {
          setDimmer(false)
          return true
        }
      }
    )
    dimmerOverlay.setOnTouchListener { _, event ->
      dimmerTapDetector.onTouchEvent(event)
      true
    }
  }

  private fun setupControls() {
    btnStream.setOnClickListener {
      if (srtCamera2.isStreaming) {
        stopStreaming()
      } else {
        startStreamingFlow()
      }
    }

    btnDiscover.setOnClickListener {
      runAutoDiscovery(autoStart = false)
    }

    btnSwitchCam.setOnClickListener {
      runCatching {
        srtCamera2.switchCamera()
        updateTorchIcon()
      }.onFailure {
        Toast.makeText(this, getString(R.string.err_switch_cam), Toast.LENGTH_SHORT).show()
      }
    }

    btnTorch.setOnClickListener {
      runCatching {
        if (srtCamera2.isLanternEnabled) {
          srtCamera2.disableLantern()
        } else {
          srtCamera2.enableLantern()
        }
        updateTorchIcon()
      }.onFailure {
        Toast.makeText(this, getString(R.string.err_torch_unavailable), Toast.LENGTH_SHORT).show()
      }
    }

    btnSettings.setOnClickListener {
      loadPrefsIntoUi()
      settingsOverlay.visibility = View.VISIBLE
    }

    btnCloseSettings.setOnClickListener {
      settingsOverlay.visibility = View.GONE
    }

    settingsOverlay.setOnClickListener {
      settingsOverlay.visibility = View.GONE
    }

    settingsPanel.setOnClickListener {
      // Prevent closing when tapping inside the panel
    }

    btnSaveSettings.setOnClickListener {
      saveUiToPrefs()
      settingsOverlay.visibility = View.GONE
      if (!srtCamera2.isStreaming && surfaceReady && hasCameraPermission()) {
        srtCamera2.stopPreview()
        startCameraPreview()
      }
    }

    btnDimmer.setOnClickListener {
      setDimmer(true)
    }
  }

  private fun setDimmer(enabled: Boolean) {
    isDimmed = enabled
    dimmerOverlay.visibility = if (enabled) View.VISIBLE else View.GONE
    val lp = window.attributes
    lp.screenBrightness = if (enabled) 0.01f else WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
    window.attributes = lp
  }

  private fun updateTorchIcon() {
    btnTorch.alpha = if (srtCamera2.isLanternEnabled) 1.0f else 0.7f
  }

  private fun loadPrefsIntoUi() {
    editHostIp.setText(prefs.hostIp)
    editPort.setText(prefs.port.toString())

    chipResGroup.check(
      when (prefs.resolution) {
        "1080p" -> R.id.chipRes1080
        "720p" -> R.id.chipRes720
        else -> R.id.chipRes4k
      }
    )
    chipFpsGroup.check(if (prefs.fps == 60) R.id.chipFps60 else R.id.chipFps30)
    chipCodecGroup.check(if (prefs.codec == "H264") R.id.chipCodecH264 else R.id.chipCodecHevc)
    chipBitrateGroup.check(
      when (prefs.bitrateMbps) {
        8 -> R.id.chipBit8
        12 -> R.id.chipBit12
        24 -> R.id.chipBit24
        else -> R.id.chipBit16
      }
    )
    chipLatencyGroup.check(
      when (prefs.latencyMs) {
        120 -> R.id.chipLat120
        250 -> R.id.chipLat250
        else -> R.id.chipLat50
      }
    )
    chipAudioGroup.check(if (prefs.audioEnabled) R.id.chipAudioOn else R.id.chipAudioOff)
    updateObsGuideText()
  }

  private fun saveUiToPrefs() {
    prefs.hostIp = editHostIp.text?.toString().orEmpty().trim()
    prefs.port = editPort.text?.toString()?.toIntOrNull() ?: 9000

    prefs.resolution = when (chipResGroup.checkedChipId) {
      R.id.chipRes1080 -> "1080p"
      R.id.chipRes720 -> "720p"
      else -> "4K"
    }
    prefs.fps = if (chipFpsGroup.checkedChipId == R.id.chipFps60) 60 else 30
    prefs.codec = if (chipCodecGroup.checkedChipId == R.id.chipCodecH264) "H264" else "HEVC"
    prefs.bitrateMbps = when (chipBitrateGroup.checkedChipId) {
      R.id.chipBit8 -> 8
      R.id.chipBit12 -> 12
      R.id.chipBit24 -> 24
      else -> 16
    }
    prefs.latencyMs = when (chipLatencyGroup.checkedChipId) {
      R.id.chipLat120 -> 120
      R.id.chipLat250 -> 250
      else -> 50
    }
    prefs.audioEnabled = chipAudioGroup.checkedChipId == R.id.chipAudioOn
    updateObsGuideText()
  }

  private fun updateObsGuideText() {
    val obsUrl = "srt://0.0.0.0:${prefs.port}?mode=listener&latency=${prefs.latencyMs * 1000}"
    obsGuideText.text = getString(R.string.obs_input_hint, obsUrl)
  }

  private fun runAutoDiscovery(autoStart: Boolean) {
    updateStatus(StatusTone.CONNECTING, getString(R.string.status_searching_obs))
    lifecycleScope.launch {
      val result = ObsDiscovery.findObsHost()
      if (!result.ip.isNullOrBlank()) {
        prefs.hostIp = result.ip
        if (result.port != null) prefs.port = result.port
        editHostIp.setText(prefs.hostIp)
        editPort.setText(prefs.port.toString())
        updateObsGuideText()
        val label = result.hostName ?: result.ip
        updateStatus(StatusTone.IDLE, getString(R.string.status_found_obs, label, result.ip))
        if (autoStart && !srtCamera2.isStreaming) {
          beginSrtStream()
        }
      } else {
        val localInfo = result.localIps.firstOrNull() ?: "-"
        updateStatus(StatusTone.ERROR, getString(R.string.status_obs_not_found, localInfo))
      }
    }
  }

  private fun startStreamingFlow() {
    if (!hasCameraPermission()) {
      requestNeededPermissions()
      return
    }
    if (prefs.audioEnabled && !hasAudioPermission()) {
      requestNeededPermissions()
      return
    }

    if (prefs.hostIp.isBlank()) {
      runAutoDiscovery(autoStart = true)
      return
    }
    beginSrtStream()
  }

  private fun beginSrtStream() {
    userStopped = false
    val (targetW, targetH) = resolveTargetResolution()
    val rotation = CameraHelper.getCameraOrientation(this)

    val videoCodec = if (prefs.codec == "HEVC") VideoCodec.H265 else VideoCodec.H264
    srtCamera2.setVideoCodec(videoCodec)

    val client = srtCamera2.streamClient
    client.setLatency(prefs.latencyMs)
    client.setReTries(30)
    client.setServerSilenceTimeout(6000)
    client.setOnlyVideo(!prefs.audioEnabled)

    val videoPrepared = srtCamera2.prepareVideo(
      targetW,
      targetH,
      prefs.fps,
      prefs.bitrateMbps * 1_000_000,
      1,
      rotation
    )
    if (!videoPrepared) {
      updateStatus(StatusTone.ERROR, getString(R.string.status_encoder_error))
      return
    }

    if (prefs.audioEnabled) {
      srtCamera2.setAudioCodec(AudioCodec.AAC)
      val audioPrepared = srtCamera2.prepareAudio(128 * 1024, 48000, true)
      if (!audioPrepared) {
        updateStatus(StatusTone.ERROR, getString(R.string.status_audio_error))
        return
      }
    }

    val url = "srt://${prefs.hostIp}:${prefs.port}"
    btnStream.text = getString(R.string.btn_stop)
    btnStream.setBackgroundResource(R.drawable.bg_btn_stop)
    updateStatus(StatusTone.CONNECTING, getString(R.string.status_connecting_to, prefs.hostIp))
    srtCamera2.startStream(url)
  }

  private fun stopStreaming() {
    userStopped = true
    if (srtCamera2.isStreaming) {
      srtCamera2.stopStream()
    }
    btnStream.text = getString(R.string.btn_start)
    btnStream.setBackgroundResource(R.drawable.bg_btn_start)
    statsText.text = "${activeWidth}x${activeHeight} • ${prefs.codec}"
    updateStatus(StatusTone.IDLE, getString(R.string.status_ready))
  }

  private fun resolveTargetResolution(): Pair<Int, Int> {
    val desired = when (prefs.resolution) {
      "1080p" -> 1920 to 1080
      "720p" -> 1280 to 720
      else -> 3840 to 2160
    }
    val supported: List<Size> = runCatching {
      if (srtCamera2.cameraFacing == CameraHelper.Facing.FRONT) {
        srtCamera2.resolutionsFront
      } else {
        srtCamera2.resolutionsBack
      }
    }.getOrDefault(emptyList())

    if (supported.isEmpty()) {
      activeWidth = desired.first
      activeHeight = desired.second
      return desired
    }

    val exact = supported.firstOrNull { it.width == desired.first && it.height == desired.second }
    if (exact != null) {
      activeWidth = exact.width
      activeHeight = exact.height
      return exact.width to exact.height
    }

    val best16x9 = supported
      .filter { it.width >= it.height && abs((it.width.toFloat() / it.height) - (16f / 9f)) < 0.08f }
      .minByOrNull { abs(it.width - desired.first) }
      ?: supported.minByOrNull { abs(it.width - desired.first) }

    val chosen = best16x9 ?: Size(desired.first, desired.second)
    activeWidth = chosen.width
    activeHeight = chosen.height
    return chosen.width to chosen.height
  }

  private fun startCameraPreview() {
    if (!surfaceReady || !hasCameraPermission() || srtCamera2.isOnPreview) return
    val (w, h) = resolveTargetResolution()
    val rotation = CameraHelper.getCameraOrientation(this)
    val facing = runCatching { srtCamera2.cameraFacing }.getOrDefault(CameraHelper.Facing.BACK)
    srtCamera2.startPreview(facing, w, h, prefs.fps, rotation)
    statsText.text = "${w}x${h} • ${prefs.fps}fps • ${prefs.codec}"
    if (!srtCamera2.isStreaming) {
      val hostLabel = prefs.hostIp.ifBlank { getString(R.string.label_auto) }
      updateStatus(StatusTone.IDLE, "${getString(R.string.status_ready)} ($hostLabel)")
    }
  }

  private fun hasCameraPermission(): Boolean =
    ContextCompat.checkSelfPermission(this, Manifest.permission.CAMERA) ==
      PackageManager.PERMISSION_GRANTED

  private fun hasAudioPermission(): Boolean =
    ContextCompat.checkSelfPermission(this, Manifest.permission.RECORD_AUDIO) ==
      PackageManager.PERMISSION_GRANTED

  private fun requestNeededPermissions() {
    val perms = mutableListOf<String>()
    if (!hasCameraPermission()) perms.add(Manifest.permission.CAMERA)
    if (prefs.audioEnabled && !hasAudioPermission()) perms.add(Manifest.permission.RECORD_AUDIO)
    if (perms.isNotEmpty()) {
      permissionsLauncher.launch(perms.toTypedArray())
    }
  }

  private fun updateStatus(tone: StatusTone, message: String) {
    statusText.text = message
    val dotDrawable = when (tone) {
      StatusTone.IDLE -> R.drawable.bg_dot_idle
      StatusTone.CONNECTING -> R.drawable.bg_dot_connecting
      StatusTone.LIVE -> R.drawable.bg_dot_live
      StatusTone.ERROR -> R.drawable.bg_dot_error
    }
    statusDot.setBackgroundResource(dotDrawable)
  }

  override fun surfaceCreated(holder: SurfaceHolder) {
    surfaceReady = true
    startCameraPreview()
  }

  override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) {
    surfaceReady = true
    startCameraPreview()
  }

  override fun surfaceDestroyed(holder: SurfaceHolder) {
    surfaceReady = false
    if (srtCamera2.isStreaming) {
      srtCamera2.stopStream()
    }
    if (srtCamera2.isOnPreview) {
      srtCamera2.stopPreview()
    }
  }

  override fun onDestroy() {
    super.onDestroy()
    if (srtCamera2.isStreaming) {
      srtCamera2.stopStream()
    }
    if (srtCamera2.isOnPreview) {
      srtCamera2.stopPreview()
    }
  }

  // --- ConnectChecker ---

  override fun onConnectionStarted(url: String) {
    runOnUiThread {
      updateStatus(StatusTone.CONNECTING, getString(R.string.status_connecting_to, prefs.hostIp))
    }
  }

  override fun onConnectionSuccess() {
    runOnUiThread {
      updateStatus(StatusTone.LIVE, "LIVE • ${activeWidth}x${activeHeight} ${prefs.codec}")
    }
  }

  override fun onConnectionFailed(reason: String) {
    runOnUiThread {
      if (!userStopped && srtCamera2.streamClient.reTry(2500, reason, null)) {
        updateStatus(StatusTone.CONNECTING, getString(R.string.status_retrying))
      } else {
        stopStreaming()
        updateStatus(StatusTone.ERROR, getString(R.string.status_failed, reason))
      }
    }
  }

  override fun onNewBitrate(bitrate: Long) {
    runOnUiThread {
      val mbps = String.format("%.1f", bitrate / 1_000_000.0)
      val fpsDisplay = if (currentFps > 0) currentFps else prefs.fps
      statsText.text = "${activeWidth}x${activeHeight} • ${fpsDisplay}fps • $mbps Mbps"
    }
  }

  override fun onDisconnect() {
    runOnUiThread {
      if (userStopped) {
        updateStatus(StatusTone.IDLE, getString(R.string.status_ready))
      } else {
        btnStream.text = getString(R.string.btn_start)
        btnStream.setBackgroundResource(R.drawable.bg_btn_start)
        updateStatus(StatusTone.IDLE, getString(R.string.status_disconnected))
      }
    }
  }

  override fun onAuthError() {
    runOnUiThread {
      stopStreaming()
      updateStatus(StatusTone.ERROR, getString(R.string.status_auth_error))
    }
  }

  override fun onAuthSuccess() = Unit
}
