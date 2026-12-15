package com.obscam.srt4k

import android.Manifest
import android.annotation.SuppressLint
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.content.pm.ActivityInfo
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.hardware.camera2.CameraCharacteristics
import android.net.Uri
import android.os.Bundle
import android.provider.Settings
import android.util.Size
import android.view.GestureDetector
import android.view.MotionEvent
import android.view.SurfaceHolder
import android.view.View
import android.view.WindowManager
import android.widget.AdapterView
import android.widget.ArrayAdapter
import android.widget.Button
import android.widget.EditText
import android.widget.FrameLayout
import android.widget.ImageButton
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.SeekBar
import android.widget.Spinner
import android.widget.TextView
import android.widget.Toast
import androidx.activity.OnBackPressedCallback
import androidx.activity.result.contract.ActivityResultContracts
import androidx.appcompat.app.AlertDialog
import androidx.appcompat.app.AppCompatActivity
import androidx.appcompat.app.AppCompatDelegate
import androidx.core.content.ContextCompat
import androidx.core.os.LocaleListCompat
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import androidx.lifecycle.lifecycleScope
import com.google.android.material.chip.Chip
import com.google.android.material.chip.ChipGroup
import com.google.android.material.switchmaterial.SwitchMaterial
import com.journeyapps.barcodescanner.ScanContract
import com.journeyapps.barcodescanner.ScanOptions
import com.obscam.srt4k.audio.AudioLevelTester
import com.obscam.srt4k.camera.CapabilityInspector
import com.obscam.srt4k.data.ProfileRepository
import com.obscam.srt4k.model.AppLanguage
import com.obscam.srt4k.model.CodecChoice
import com.obscam.srt4k.model.ConnectionQuality
import com.obscam.srt4k.model.DeviceCapabilities
import com.obscam.srt4k.model.QrPairingParser
import com.obscam.srt4k.model.ResolutionTier
import com.obscam.srt4k.model.StreamConfigValidator
import com.obscam.srt4k.model.StreamProfile
import com.obscam.srt4k.model.StreamSessionRecord
import com.obscam.srt4k.model.ThemeMode
import com.obscam.srt4k.network.ConnectionTester
import com.obscam.srt4k.network.ObsDiscovery
import com.obscam.srt4k.system.DeviceHealthMonitor
import com.pedro.common.AudioCodec
import com.pedro.common.ConnectChecker
import com.pedro.common.VideoCodec
import com.pedro.encoder.input.video.CameraHelper
import com.pedro.library.srt.SrtCamera2
import com.pedro.library.view.OpenGlView
import com.pedro.srt.srt.packets.control.handshake.EncryptionType
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class MainActivity : AppCompatActivity(), ConnectChecker, SurfaceHolder.Callback {

  private lateinit var repo: ProfileRepository
  private lateinit var activeProfile: StreamProfile
  private lateinit var srtCamera2: SrtCamera2
  private val audioTester = AudioLevelTester()

  private lateinit var openGlView: OpenGlView
  private lateinit var statusDot: View
  private lateinit var qualityBadge: TextView
  private lateinit var statusText: TextView
  private lateinit var durationText: TextView
  private lateinit var statsText: TextView
  private lateinit var telemetryText: TextView
  private lateinit var alertBanner: LinearLayout
  private lateinit var alertBannerText: TextView
  private lateinit var btnAlertAction: Button

  private lateinit var btnStream: Button
  private lateinit var btnScanQr: ImageButton
  private lateinit var btnDiscover: ImageButton
  private lateinit var btnSwitchCam: ImageButton
  private lateinit var btnProCamera: ImageButton
  private lateinit var btnMuteAudio: ImageButton
  private lateinit var btnTorch: ImageButton
  private lateinit var btnDimmer: ImageButton
  private lateinit var btnSettings: ImageButton

  // Pro camera overlay
  private lateinit var proCameraOverlay: FrameLayout
  private lateinit var proCameraPanel: LinearLayout
  private lateinit var txtZoomLabel: TextView
  private lateinit var seekZoom: SeekBar
  private lateinit var txtExposureLabel: TextView
  private lateinit var seekExposure: SeekBar
  private lateinit var switchAeLock: SwitchMaterial
  private lateinit var chipWbGroup: ChipGroup
  private lateinit var switchAutoFocus: SwitchMaterial
  private lateinit var switchEis: SwitchMaterial
  private lateinit var btnCloseProCam: Button

  // Settings & profiles overlay
  private lateinit var settingsOverlay: FrameLayout
  private lateinit var settingsPanel: LinearLayout
  private lateinit var spinnerProfiles: Spinner
  private lateinit var btnNewProfile: Button
  private lateinit var btnDeleteProfile: Button
  private lateinit var editProfileName: EditText
  private lateinit var editHostIp: EditText
  private lateinit var editPort: EditText
  private lateinit var editPassphrase: EditText
  private lateinit var btnTestConnection: Button
  private lateinit var btnTestMic: Button
  private lateinit var micLevelBar: ProgressBar
  private lateinit var testResultText: TextView
  private lateinit var capabilityNoteText: TextView
  private lateinit var chipResGroup: ChipGroup
  private lateinit var chipRes4k: Chip
  private lateinit var chipRes1080: Chip
  private lateinit var chipRes720: Chip
  private lateinit var chipFpsGroup: ChipGroup
  private lateinit var chipFps24: Chip
  private lateinit var chipFps30: Chip
  private lateinit var chipFps60: Chip
  private lateinit var chipCodecGroup: ChipGroup
  private lateinit var chipCodecHevc: Chip
  private lateinit var chipCodecH264: Chip
  private lateinit var chipBitrateGroup: ChipGroup
  private lateinit var chipLatencyGroup: ChipGroup
  private lateinit var chipAudioGroup: ChipGroup
  private lateinit var chipThemeGroup: ChipGroup
  private lateinit var chipLangGroup: ChipGroup
  private lateinit var btnExportJson: Button
  private lateinit var btnImportJson: Button
  private lateinit var btnHistory: Button
  private lateinit var btnHelp: Button
  private lateinit var obsGuideText: TextView
  private lateinit var btnSaveSettings: Button
  private lateinit var btnCloseSettings: Button

  private lateinit var dimmerOverlay: FrameLayout

  private var surfaceReady = false
  private var capabilities: DeviceCapabilities? = null
  private var activeWidth = 1920
  private var activeHeight = 1080
  private var activeFps = 30
  private var currentFps = 0
  private var latestBitrateBps = 0L
  private var reconnectCount = 0
  private var streamStartedAtMs = 0L
  private var lastPacketsLost = 0
  private var lastDroppedFrames = 0L
  private var bitrateSamplesSum = 0.0
  private var bitrateSamplesCount = 0
  private var userStopped = false
  private var isTestingMic = false
  private var isSpinnerProgrammatic = false
  private var telemetryJob: Job? = null
  private var telemetryTickCount = 0
  private var currentTallyState = "NONE"
  private var lastRemoteCommandId = 0
  private var lastQualityForHeartbeat = ConnectionQuality.OFFLINE
  private var lastRttMsForHeartbeat = 0

  private val qrScanLauncher = registerForActivityResult(ScanContract()) { result ->
    if (surfaceReady && !srtCamera2.isOnPreview) {
      startSafePreview()
    }
    val raw = result.contents?.trim().orEmpty()
    if (raw.isNotEmpty()) {
      if (!applyPairingUrl(raw, autoStart = true)) {
        Toast.makeText(this, "Invalid OBS 4K Cam QR code", Toast.LENGTH_LONG).show()
      }
    }
  }

  private fun launchQrScanner() {
    if (!hasCameraPermission()) {
      requestNeededPermissions()
      return
    }
    if (srtCamera2.isStreaming) {
      stopStreaming("Stopped to scan QR")
    }
    if (srtCamera2.isOnPreview) {
      runCatching { srtCamera2.stopPreview() }
    }
    val opts = ScanOptions().apply {
      setDesiredBarcodeFormats(ScanOptions.QR_CODE)
      setPrompt("وجّه الكاميرا نحو رمز QR من OBS 4K Cam")
      setBeepEnabled(true)
      setOrientationLocked(false)
    }
    qrScanLauncher.launch(opts)
  }

  private enum class StatusTone { IDLE, CONNECTING, LIVE, ERROR }

  private val permissionsLauncher = registerForActivityResult(
    ActivityResultContracts.RequestMultiplePermissions()
  ) { results ->
    val camGranted = results[Manifest.permission.CAMERA] == true || hasCameraPermission()
    if (camGranted) {
      hideAlertBanner()
      startCameraPreview()
    } else {
      updateStatus(StatusTone.ERROR, getString(R.string.status_no_cam_perm))
      showAlertBanner(getString(R.string.status_no_cam_perm), showSettingsButton = true)
    }
  }

  @SuppressLint("ClickableViewAccessibility")
  override fun onCreate(savedInstanceState: Bundle?) {
    repo = ProfileRepository(this)
    applySavedPreferences()

    super.onCreate(savedInstanceState)
    WindowCompat.setDecorFitsSystemWindows(window, false)
    window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
    setContentView(R.layout.activity_main)
    hideSystemBars()

    activeProfile = repo.getActiveProfile()
    bindViews()

    srtCamera2 = SrtCamera2(openGlView, this)
    srtCamera2.setFpsListener { fps -> currentFps = fps }
    openGlView.holder.addCallback(this)

    setupBackHandler()
    setupPreviewGestures()
    setupControls()
    loadProfileIntoUi(activeProfile)
    refreshHealthAndTelemetryOnce()
    startTelemetryLoop()

    requestNeededPermissions()

    if (!handlePairingIntent(intent) && activeProfile.hostIp.isBlank()) {
      runAutoDiscovery(autoStart = false)
    }
  }

  override fun onNewIntent(intent: Intent) {
    super.onNewIntent(intent)
    setIntent(intent)
    handlePairingIntent(intent)
  }

  private fun applySavedPreferences() {
    val nightMode = when (repo.themeMode) {
      ThemeMode.LIGHT -> AppCompatDelegate.MODE_NIGHT_NO
      ThemeMode.DARK -> AppCompatDelegate.MODE_NIGHT_YES
      ThemeMode.SYSTEM -> AppCompatDelegate.MODE_NIGHT_FOLLOW_SYSTEM
    }
    AppCompatDelegate.setDefaultNightMode(nightMode)

    val localeTags = when (repo.appLanguage) {
      AppLanguage.ARABIC -> "ar"
      AppLanguage.ENGLISH -> "en"
      AppLanguage.SYSTEM -> ""
    }
    val desired = LocaleListCompat.forLanguageTags(localeTags)
    if (AppCompatDelegate.getApplicationLocales() != desired) {
      AppCompatDelegate.setApplicationLocales(desired)
    }
  }

  private fun setupBackHandler() {
    onBackPressedDispatcher.addCallback(
      this,
      object : OnBackPressedCallback(true) {
        override fun handleOnBackPressed() {
          when {
            dimmerOverlay.visibility == View.VISIBLE -> setDimmer(false)
            proCameraOverlay.visibility == View.VISIBLE -> proCameraOverlay.visibility = View.GONE
            settingsOverlay.visibility == View.VISIBLE -> {
              stopMicTesterIfRunning()
              settingsOverlay.visibility = View.GONE
            }
            srtCamera2.isStreaming -> {
              AlertDialog.Builder(this@MainActivity)
                .setTitle(R.string.confirm_exit_title)
                .setMessage(R.string.confirm_exit_msg)
                .setPositiveButton(R.string.confirm_exit_yes) { _, _ ->
                  stopStreaming("User exited")
                  finish()
                }
                .setNegativeButton(R.string.confirm_exit_no, null)
                .show()
            }
            else -> {
              isEnabled = false
              onBackPressedDispatcher.onBackPressed()
            }
          }
        }
      }
    )
  }

  private fun bindViews() {
    openGlView = findViewById(R.id.openGlView)
    statusDot = findViewById(R.id.statusDot)
    qualityBadge = findViewById(R.id.qualityBadge)
    statusText = findViewById(R.id.statusText)
    durationText = findViewById(R.id.durationText)
    statsText = findViewById(R.id.statsText)
    telemetryText = findViewById(R.id.telemetryText)
    alertBanner = findViewById(R.id.alertBanner)
    alertBannerText = findViewById(R.id.alertBannerText)
    btnAlertAction = findViewById(R.id.btnAlertAction)

    btnStream = findViewById(R.id.btnStream)
    btnScanQr = findViewById(R.id.btnScanQr)
    btnDiscover = findViewById(R.id.btnDiscover)
    btnSwitchCam = findViewById(R.id.btnSwitchCam)
    btnProCamera = findViewById(R.id.btnProCamera)
    btnMuteAudio = findViewById(R.id.btnMuteAudio)
    btnTorch = findViewById(R.id.btnTorch)
    btnDimmer = findViewById(R.id.btnDimmer)
    btnSettings = findViewById(R.id.btnSettings)

    proCameraOverlay = findViewById(R.id.proCameraOverlay)
    proCameraPanel = findViewById(R.id.proCameraPanel)
    txtZoomLabel = findViewById(R.id.txtZoomLabel)
    seekZoom = findViewById(R.id.seekZoom)
    txtExposureLabel = findViewById(R.id.txtExposureLabel)
    seekExposure = findViewById(R.id.seekExposure)
    switchAeLock = findViewById(R.id.switchAeLock)
    chipWbGroup = findViewById(R.id.chipWbGroup)
    switchAutoFocus = findViewById(R.id.switchAutoFocus)
    switchEis = findViewById(R.id.switchEis)
    btnCloseProCam = findViewById(R.id.btnCloseProCam)

    settingsOverlay = findViewById(R.id.settingsOverlay)
    settingsPanel = findViewById(R.id.settingsPanel)
    spinnerProfiles = findViewById(R.id.spinnerProfiles)
    btnNewProfile = findViewById(R.id.btnNewProfile)
    btnDeleteProfile = findViewById(R.id.btnDeleteProfile)
    editProfileName = findViewById(R.id.editProfileName)
    editHostIp = findViewById(R.id.editHostIp)
    editPort = findViewById(R.id.editPort)
    editPassphrase = findViewById(R.id.editPassphrase)
    btnTestConnection = findViewById(R.id.btnTestConnection)
    btnTestMic = findViewById(R.id.btnTestMic)
    micLevelBar = findViewById(R.id.micLevelBar)
    testResultText = findViewById(R.id.testResultText)
    capabilityNoteText = findViewById(R.id.capabilityNoteText)
    chipResGroup = findViewById(R.id.chipResGroup)
    chipRes4k = findViewById(R.id.chipRes4k)
    chipRes1080 = findViewById(R.id.chipRes1080)
    chipRes720 = findViewById(R.id.chipRes720)
    chipFpsGroup = findViewById(R.id.chipFpsGroup)
    chipFps24 = findViewById(R.id.chipFps24)
    chipFps30 = findViewById(R.id.chipFps30)
    chipFps60 = findViewById(R.id.chipFps60)
    chipCodecGroup = findViewById(R.id.chipCodecGroup)
    chipCodecHevc = findViewById(R.id.chipCodecHevc)
    chipCodecH264 = findViewById(R.id.chipCodecH264)
    chipBitrateGroup = findViewById(R.id.chipBitrateGroup)
    chipLatencyGroup = findViewById(R.id.chipLatencyGroup)
    chipAudioGroup = findViewById(R.id.chipAudioGroup)
    chipThemeGroup = findViewById(R.id.chipThemeGroup)
    chipLangGroup = findViewById(R.id.chipLangGroup)
    btnExportJson = findViewById(R.id.btnExportJson)
    btnImportJson = findViewById(R.id.btnImportJson)
    btnHistory = findViewById(R.id.btnHistory)
    btnHelp = findViewById(R.id.btnHelp)
    obsGuideText = findViewById(R.id.obsGuideText)
    btnSaveSettings = findViewById(R.id.btnSaveSettings)
    btnCloseSettings = findViewById(R.id.btnCloseSettings)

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
            runCatching {
              srtCamera2.tapToFocus(view, event)
              srtCamera2.tapToMeterExposure(view, event)
            }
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
    btnAlertAction.setOnClickListener {
      startActivity(
        Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS).apply {
          data = Uri.fromParts("package", packageName, null)
        }
      )
    }

    btnStream.setOnClickListener {
      if (srtCamera2.isStreaming) {
        stopStreaming("Stopped by user")
      } else {
        startStreamingFlow()
      }
    }

    btnScanQr.setOnClickListener {
      launchQrScanner()
    }
    btnScanQr.setOnLongClickListener {
      showPairLinkDialog()
      true
    }

    btnDiscover.setOnClickListener {
      runAutoDiscovery(autoStart = false)
    }
    btnDiscover.setOnLongClickListener {
      showPairLinkDialog()
      true
    }

    btnSwitchCam.setOnClickListener {
      runCatching {
        srtCamera2.switchCamera()
        refreshCapabilities()
        updateTorchIcon()
      }.onFailure {
        Toast.makeText(this, R.string.err_switch_cam, Toast.LENGTH_SHORT).show()
      }
    }

    btnProCamera.setOnClickListener {
      syncProCameraControls()
      proCameraOverlay.visibility = View.VISIBLE
    }
    proCameraOverlay.setOnClickListener { proCameraOverlay.visibility = View.GONE }
    proCameraPanel.setOnClickListener { }
    btnCloseProCam.setOnClickListener { proCameraOverlay.visibility = View.GONE }

    setupProCameraListeners()

    btnMuteAudio.setOnClickListener {
      if (!activeProfile.audioEnabled) {
        Toast.makeText(this, "Audio is OFF in profile settings", Toast.LENGTH_SHORT).show()
        return@setOnClickListener
      }
      if (srtCamera2.isAudioMuted) {
        srtCamera2.enableAudio()
        btnMuteAudio.setImageResource(R.drawable.ic_mic_on)
      } else {
        srtCamera2.disableAudio()
        btnMuteAudio.setImageResource(R.drawable.ic_mute)
      }
    }

    btnTorch.setOnClickListener {
      runCatching {
        if (srtCamera2.isLanternEnabled) srtCamera2.disableLantern() else srtCamera2.enableLantern()
        updateTorchIcon()
      }.onFailure {
        Toast.makeText(this, R.string.err_torch_unavailable, Toast.LENGTH_SHORT).show()
      }
    }

    btnDimmer.setOnClickListener { setDimmer(true) }

    btnSettings.setOnClickListener {
      refreshCapabilities()
      loadProfileIntoUi(activeProfile)
      settingsOverlay.visibility = View.VISIBLE
    }
    btnCloseSettings.setOnClickListener {
      stopMicTesterIfRunning()
      settingsOverlay.visibility = View.GONE
    }
    settingsOverlay.setOnClickListener {
      stopMicTesterIfRunning()
      settingsOverlay.visibility = View.GONE
    }
    settingsPanel.setOnClickListener { }

    btnNewProfile.setOnClickListener {
      val created = StreamProfile(
        name = "Studio ${repo.getProfiles().size + 1}",
        hostIp = editHostIp.text?.toString().orEmpty().trim(),
        port = editPort.text?.toString()?.toIntOrNull() ?: 9000
      )
      repo.upsertProfile(created)
      activeProfile = created
      loadProfileIntoUi(created)
    }

    btnDeleteProfile.setOnClickListener {
      if (repo.deleteProfile(activeProfile.id)) {
        activeProfile = repo.getActiveProfile()
        loadProfileIntoUi(activeProfile)
      } else {
        Toast.makeText(this, "Cannot delete the last profile", Toast.LENGTH_SHORT).show()
      }
    }

    btnTestConnection.setOnClickListener { runConnectionDiagnostics() }
    btnTestMic.setOnClickListener { toggleMicTester() }
    btnHistory.setOnClickListener { showHistoryDialog() }
    btnHelp.setOnClickListener { showHelpDialog() }
    btnExportJson.setOnClickListener { exportProfilesToClipboard() }
    btnImportJson.setOnClickListener { showImportJsonDialog() }

    btnSaveSettings.setOnClickListener {
      stopMicTesterIfRunning()
      if (!saveUiToActiveProfile()) return@setOnClickListener
      settingsOverlay.visibility = View.GONE
      applySavedPreferences()
      if (!srtCamera2.isStreaming && surfaceReady && hasCameraPermission()) {
        srtCamera2.stopPreview()
        startCameraPreview()
      }
    }
  }

  private fun setupProCameraListeners() {
    seekZoom.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
      override fun onProgressChanged(seekBar: SeekBar?, progress: Int, fromUser: Boolean) {
        if (!fromUser || !srtCamera2.isOnPreview) return
        val caps = capabilities ?: return
        val level = caps.minZoom + (caps.maxZoom - caps.minZoom) * (progress / 100f)
        runCatching {
          srtCamera2.setZoom(level)
          txtZoomLabel.text = "${getString(R.string.label_zoom)} (${String.format(Locale.US, "%.1fx", level)})"
        }
      }
      override fun onStartTrackingTouch(seekBar: SeekBar?) = Unit
      override fun onStopTrackingTouch(seekBar: SeekBar?) = Unit
    })

    seekExposure.setOnSeekBarChangeListener(object : SeekBar.OnSeekBarChangeListener {
      override fun onProgressChanged(seekBar: SeekBar?, progress: Int, fromUser: Boolean) {
        if (!fromUser || !srtCamera2.isOnPreview) return
        val caps = capabilities ?: return
        if (caps.maxExposure <= caps.minExposure) return
        val ev = caps.minExposure + ((caps.maxExposure - caps.minExposure) * progress / 100)
        runCatching {
          srtCamera2.exposure = ev
          txtExposureLabel.text = "${getString(R.string.label_exposure)}: $ev"
        }
      }
      override fun onStartTrackingTouch(seekBar: SeekBar?) = Unit
      override fun onStopTrackingTouch(seekBar: SeekBar?) = Unit
    })

    switchAeLock.setOnCheckedChangeListener { _, checked ->
      if (!srtCamera2.isOnPreview) return@setOnCheckedChangeListener
      runCatching {
        if (checked) srtCamera2.enableExposureLock() else srtCamera2.disableExposureLock()
      }
    }

    chipWbGroup.setOnCheckedStateChangeListener { _, checkedIds ->
      val checkedId = checkedIds.firstOrNull() ?: return@setOnCheckedStateChangeListener
      if (!srtCamera2.isOnPreview) return@setOnCheckedStateChangeListener
      runCatching {
        when (checkedId) {
          R.id.chipWbLock -> srtCamera2.enableWhiteBalanceLock()
          R.id.chipWbDay -> {
            srtCamera2.disableWhiteBalanceLock()
            srtCamera2.enableAutoWhiteBalance(CameraCharacteristics.CONTROL_AWB_MODE_DAYLIGHT)
          }
          R.id.chipWbCloudy -> {
            srtCamera2.disableWhiteBalanceLock()
            srtCamera2.enableAutoWhiteBalance(CameraCharacteristics.CONTROL_AWB_MODE_CLOUDY_DAYLIGHT)
          }
          R.id.chipWbTungsten -> {
            srtCamera2.disableWhiteBalanceLock()
            srtCamera2.enableAutoWhiteBalance(CameraCharacteristics.CONTROL_AWB_MODE_INCANDESCENT)
          }
          else -> {
            srtCamera2.disableWhiteBalanceLock()
            srtCamera2.enableAutoWhiteBalance(CameraCharacteristics.CONTROL_AWB_MODE_AUTO)
          }
        }
      }
    }

    switchAutoFocus.setOnCheckedChangeListener { _, checked ->
      if (!srtCamera2.isOnPreview) return@setOnCheckedChangeListener
      runCatching {
        if (checked) srtCamera2.enableAutoFocus() else srtCamera2.disableAutoFocus()
      }
    }

    switchEis.setOnCheckedChangeListener { _, checked ->
      activeProfile = activeProfile.copy(stabilizationEnabled = checked)
      repo.upsertProfile(activeProfile)
      if (!srtCamera2.isOnPreview) return@setOnCheckedChangeListener
      runCatching {
        if (checked) srtCamera2.enableVideoStabilization() else srtCamera2.disableVideoStabilization()
      }
    }
  }

  private fun syncProCameraControls() {
    val caps = capabilities
    if (caps != null && caps.maxZoom > caps.minZoom) {
      val currentZoom = runCatching { srtCamera2.zoom }.getOrDefault(1f)
      val pct = (((currentZoom - caps.minZoom) / (caps.maxZoom - caps.minZoom)) * 100f).toInt().coerceIn(0, 100)
      seekZoom.isEnabled = true
      seekZoom.progress = pct
      txtZoomLabel.text = "${getString(R.string.label_zoom)} (${String.format(Locale.US, "%.1fx", currentZoom)})"
    } else {
      seekZoom.isEnabled = false
      txtZoomLabel.text = "${getString(R.string.label_zoom)} (1.0x)"
    }

    if (caps != null && caps.maxExposure > caps.minExposure) {
      val exp = runCatching { srtCamera2.exposure }.getOrDefault(0)
      val pct = ((exp - caps.minExposure) * 100 / (caps.maxExposure - caps.minExposure)).coerceIn(0, 100)
      seekExposure.isEnabled = true
      seekExposure.progress = pct
      txtExposureLabel.text = "${getString(R.string.label_exposure)}: $exp"
    } else {
      seekExposure.isEnabled = false
    }

    switchAeLock.isChecked = runCatching { srtCamera2.isExposureLockEnabled }.getOrDefault(false)
    switchAutoFocus.isChecked = runCatching { srtCamera2.isAutoFocusEnabled }.getOrDefault(true)
    switchEis.isChecked = activeProfile.stabilizationEnabled

    val wbLocked = runCatching { srtCamera2.isWhiteBalanceLockEnabled }.getOrDefault(false)
    val wbChipId = if (wbLocked) {
      R.id.chipWbLock
    } else {
      when (runCatching { srtCamera2.whiteBalance }.getOrDefault(CameraCharacteristics.CONTROL_AWB_MODE_AUTO)) {
        CameraCharacteristics.CONTROL_AWB_MODE_DAYLIGHT -> R.id.chipWbDay
        CameraCharacteristics.CONTROL_AWB_MODE_CLOUDY_DAYLIGHT -> R.id.chipWbCloudy
        CameraCharacteristics.CONTROL_AWB_MODE_INCANDESCENT -> R.id.chipWbTungsten
        else -> R.id.chipWbAuto
      }
    }
    chipWbGroup.check(wbChipId)
  }

  private fun loadProfileIntoUi(profile: StreamProfile) {
    val profiles = repo.getProfiles()
    val names = profiles.map { it.name }
    isSpinnerProgrammatic = true
    spinnerProfiles.adapter = ArrayAdapter(this, android.R.layout.simple_spinner_dropdown_item, names)
    val selectedIdx = profiles.indexOfFirst { it.id == profile.id }.coerceAtLeast(0)
    spinnerProfiles.setSelection(selectedIdx, false)
    spinnerProfiles.onItemSelectedListener = object : AdapterView.OnItemSelectedListener {
      override fun onItemSelected(parent: AdapterView<*>?, view: View?, pos: Int, id: Long) {
        if (isSpinnerProgrammatic) {
          isSpinnerProgrammatic = false
          return
        }
        val chosen = profiles.getOrNull(pos) ?: return
        activeProfile = chosen
        repo.activeProfileId = chosen.id
        loadProfileIntoUi(chosen)
      }
      override fun onNothingSelected(parent: AdapterView<*>?) = Unit
    }

    editProfileName.setText(profile.name)
    editHostIp.setText(profile.hostIp)
    editPort.setText(profile.port.toString())
    editPassphrase.setText(repo.getPassphrase(profile.id))

    chipResGroup.check(
      when (profile.resolution) {
        ResolutionTier.FHD_1080 -> R.id.chipRes1080
        ResolutionTier.HD_720 -> R.id.chipRes720
        ResolutionTier.UHD_4K -> R.id.chipRes4k
      }
    )
    chipFpsGroup.check(
      when (profile.fps) {
        24 -> R.id.chipFps24
        60 -> R.id.chipFps60
        else -> R.id.chipFps30
      }
    )
    chipCodecGroup.check(if (profile.codec == CodecChoice.H264) R.id.chipCodecH264 else R.id.chipCodecHevc)
    chipBitrateGroup.check(
      when (profile.bitrateMbps) {
        4 -> R.id.chipBit4
        8 -> R.id.chipBit8
        12 -> R.id.chipBit12
        24 -> R.id.chipBit24
        else -> R.id.chipBit16
      }
    )
    chipLatencyGroup.check(
      when (profile.latencyMs) {
        120 -> R.id.chipLat120
        250 -> R.id.chipLat250
        500 -> R.id.chipLat500
        else -> R.id.chipLat50
      }
    )
    chipAudioGroup.check(if (profile.audioEnabled) R.id.chipAudioOn else R.id.chipAudioOff)
    chipThemeGroup.check(if (repo.themeMode == ThemeMode.LIGHT) R.id.chipThemeLight else R.id.chipThemeDark)
    chipLangGroup.check(if (repo.appLanguage == AppLanguage.ENGLISH) R.id.chipLangEn else R.id.chipLangAr)

    chipResGroup.setOnCheckedStateChangeListener { _, checkedIds ->
      val tier = when (checkedIds.firstOrNull()) {
        R.id.chipRes1080 -> ResolutionTier.FHD_1080
        R.id.chipRes720 -> ResolutionTier.HD_720
        else -> ResolutionTier.UHD_4K
      }
      updateFpsChipsForTier(tier)
    }

    applyCapabilityGatingToUi()
    updateObsGuideText()
    updateMuteButtonUi()
  }

  private fun updateFpsChipsForTier(tier: ResolutionTier) {
    val caps = capabilities ?: return
    val allowed = caps.supportedFpsFor(tier)
    if (allowed.isEmpty()) return
    chipFps24.isEnabled = 24 in allowed
    chipFps30.isEnabled = 30 in allowed
    chipFps60.isEnabled = 60 in allowed

    val checkedFps = when (chipFpsGroup.checkedChipId) {
      R.id.chipFps24 -> 24
      R.id.chipFps60 -> 60
      else -> 30
    }
    if (checkedFps !in allowed) {
      val fallback = if (30 in allowed) 30 else allowed.max()
      chipFpsGroup.check(
        when (fallback) {
          24 -> R.id.chipFps24
          60 -> R.id.chipFps60
          else -> R.id.chipFps30
        }
      )
    }
  }

  private fun applyCapabilityGatingToUi() {
    val caps = capabilities
    if (caps == null) {
      capabilityNoteText.visibility = View.GONE
      return
    }
    if (!caps.hasCamera) {
      capabilityNoteText.visibility = View.VISIBLE
      capabilityNoteText.text = getString(R.string.status_no_camera_hw)
      return
    }

    chipRes4k.isEnabled = ResolutionTier.UHD_4K in caps.supportedResolutions
    chipRes1080.isEnabled = ResolutionTier.FHD_1080 in caps.supportedResolutions
    chipRes720.isEnabled = ResolutionTier.HD_720 in caps.supportedResolutions
    chipCodecHevc.isEnabled = caps.supportsHevc
    chipCodecH264.isEnabled = caps.supportsH264

    val selectedTier = when (chipResGroup.checkedChipId) {
      R.id.chipRes1080 -> ResolutionTier.FHD_1080
      R.id.chipRes720 -> ResolutionTier.HD_720
      else -> ResolutionTier.UHD_4K
    }
    updateFpsChipsForTier(selectedTier)

    val notes = mutableListOf<String>()
    if (!chipRes4k.isEnabled) notes.add("4K unavailable on active sensor/encoder")
    if (caps.supportedFpsFor4K.none { it == 60 }) notes.add("4K60 unsupported; max 4K=${caps.supportedFpsFor4K.maxOrNull() ?: 0}fps")
    if (!caps.supportsHevc) notes.add("HEVC hardware encoder unavailable")
    capabilityNoteText.visibility = if (notes.isEmpty()) View.GONE else View.VISIBLE
    capabilityNoteText.text = notes.joinToString(" • ")
  }

  private fun saveUiToActiveProfile(): Boolean {
    val name = editProfileName.text?.toString()?.trim().orEmpty().ifBlank { activeProfile.name }
    val hostIp = editHostIp.text?.toString()?.trim().orEmpty()
    val port = editPort.text?.toString()?.toIntOrNull() ?: 9000
    val passphrase = editPassphrase.text?.toString()?.trim().orEmpty()

    val res = when (chipResGroup.checkedChipId) {
      R.id.chipRes1080 -> ResolutionTier.FHD_1080
      R.id.chipRes720 -> ResolutionTier.HD_720
      else -> ResolutionTier.UHD_4K
    }
    val fps = when (chipFpsGroup.checkedChipId) {
      R.id.chipFps24 -> 24
      R.id.chipFps60 -> 60
      else -> 30
    }
    val codec = if (chipCodecGroup.checkedChipId == R.id.chipCodecH264) CodecChoice.H264 else CodecChoice.HEVC
    val bitrate = when (chipBitrateGroup.checkedChipId) {
      R.id.chipBit4 -> 4
      R.id.chipBit8 -> 8
      R.id.chipBit12 -> 12
      R.id.chipBit24 -> 24
      else -> 16
    }
    val latency = when (chipLatencyGroup.checkedChipId) {
      R.id.chipLat120 -> 120
      R.id.chipLat250 -> 250
      R.id.chipLat500 -> 500
      else -> 50
    }
    val audio = chipAudioGroup.checkedChipId == R.id.chipAudioOn

    if (hostIp.isNotEmpty() || passphrase.isNotEmpty()) {
      val checkHost = if (hostIp.isEmpty()) "0.0.0.0" else hostIp
      val validation = StreamConfigValidator.validateConfig(checkHost, port, latency, bitrate, passphrase)
      if (!validation.isValid) {
        Toast.makeText(this, R.string.err_invalid_config, Toast.LENGTH_LONG).show()
        return false
      }
    }

    val updated = activeProfile.copy(
      name = name,
      hostIp = hostIp,
      port = port.coerceIn(1, 65535),
      resolution = res,
      fps = fps,
      codec = codec,
      bitrateMbps = bitrate,
      latencyMs = latency,
      audioEnabled = audio
    )
    activeProfile = updated
    repo.upsertProfile(updated, passphrase)

    repo.themeMode = if (chipThemeGroup.checkedChipId == R.id.chipThemeLight) ThemeMode.LIGHT else ThemeMode.DARK
    repo.appLanguage = if (chipLangGroup.checkedChipId == R.id.chipLangEn) AppLanguage.ENGLISH else AppLanguage.ARABIC
    updateObsGuideText()
    updateMuteButtonUi()
    return true
  }

  private fun updateObsGuideText() {
    val obsUrl = "srt://0.0.0.0:${activeProfile.port}?mode=listener&latency=${activeProfile.latencyMs * 1000}"
    obsGuideText.text = getString(R.string.obs_input_hint, obsUrl)
  }

  private fun updateMuteButtonUi() {
    btnMuteAudio.visibility = if (activeProfile.audioEnabled) View.VISIBLE else View.GONE
    btnMuteAudio.setImageResource(
      if (runCatching { srtCamera2.isAudioMuted }.getOrDefault(false)) R.drawable.ic_mute else R.drawable.ic_mic_on
    )
  }

  private fun refreshCapabilities() {
    val facing = runCatching { srtCamera2.cameraFacing }.getOrDefault(CameraHelper.Facing.BACK)
    val caps = CapabilityInspector.inspect(this, srtCamera2, facing)
    capabilities = caps
    if (!caps.hasCamera) {
      showAlertBanner(getString(R.string.status_no_camera_hw), showSettingsButton = false)
    }
    applyCapabilityGatingToUi()
  }

  private fun runAutoDiscovery(autoStart: Boolean) {
    updateStatus(StatusTone.CONNECTING, getString(R.string.status_searching_obs))
    lifecycleScope.launch {
      val result = ObsDiscovery.findObsHost()
      if (!result.ip.isNullOrBlank()) {
        val nextPort = result.port ?: activeProfile.port
        activeProfile = activeProfile.copy(hostIp = result.ip, port = nextPort)
        repo.upsertProfile(activeProfile)
        editHostIp.setText(activeProfile.hostIp)
        editPort.setText(activeProfile.port.toString())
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

  private fun runConnectionDiagnostics() {
    val ip = editHostIp.text?.toString()?.trim().orEmpty()
    val port = editPort.text?.toString()?.toIntOrNull() ?: 9000
    testResultText.visibility = View.VISIBLE
    testResultText.text = getString(R.string.status_searching_obs)
    lifecycleScope.launch {
      val report = ConnectionTester.runDiagnostics(ip, port)
      val summary = buildString {
        append("LAN/Hotspot: ").append(if (report.hasLocalNetwork) "OK (${report.localIp})" else "MISSING")
        append(" | Companion UDP: ").append(if (report.companionUdpResponsive) "OK" else "No")
        append(" | OBS WS: ").append(if (report.targetReachableViaObsWs) "OK (${report.targetRttMs}ms)" else "Closed/Off")
        append(" | UDP Send: ").append(if (report.udpPortBindable) "OK" else "Failed")
      }
      testResultText.text = summary
    }
  }

  private fun toggleMicTester() {
    if (!hasAudioPermission()) {
      permissionsLauncher.launch(arrayOf(Manifest.permission.RECORD_AUDIO))
      return
    }
    if (isTestingMic) {
      stopMicTesterIfRunning()
      return
    }
    if (srtCamera2.isStreaming) {
      Toast.makeText(this, "Stop stream before testing mic", Toast.LENGTH_SHORT).show()
      return
    }
    isTestingMic = true
    btnTestMic.text = getString(R.string.btn_stop_mic)
    micLevelBar.visibility = View.VISIBLE
    testResultText.visibility = View.VISIBLE
    audioTester.start(
      scope = lifecycleScope,
      onLevel = { norm, db ->
        micLevelBar.progress = norm
        testResultText.text = "Mic Level: $db dBFS ($norm%)"
      },
      onError = { err ->
        stopMicTesterIfRunning()
        testResultText.text = err
      }
    )
  }

  private fun stopMicTesterIfRunning() {
    if (!isTestingMic) return
    audioTester.stop()
    isTestingMic = false
    btnTestMic.text = getString(R.string.btn_test_mic)
    micLevelBar.visibility = View.GONE
  }

  private fun startStreamingFlow() {
    stopMicTesterIfRunning()
    val caps = capabilities
    if (caps != null && !caps.hasCamera) {
      updateStatus(StatusTone.ERROR, getString(R.string.status_no_camera_hw))
      return
    }
    if (!hasCameraPermission()) {
      requestNeededPermissions()
      return
    }
    if (activeProfile.audioEnabled && !hasAudioPermission()) {
      requestNeededPermissions()
      return
    }
    if (activeProfile.hostIp.isBlank()) {
      runAutoDiscovery(autoStart = true)
      return
    }
    val passphrase = repo.getPassphrase(activeProfile.id)
    val validation = StreamConfigValidator.validateConfig(
      activeProfile.hostIp,
      activeProfile.port,
      activeProfile.latencyMs,
      activeProfile.bitrateMbps,
      passphrase
    )
    if (!validation.isValid) {
      updateStatus(StatusTone.ERROR, getString(R.string.err_invalid_config))
      return
    }
    beginSrtStream()
  }

  private fun resolveSafeVideoParams(): Triple<Int, Int, Int> {
    val facing = runCatching { srtCamera2.cameraFacing }.getOrDefault(CameraHelper.Facing.BACK)
    val caps = capabilities ?: CapabilityInspector.inspect(this, srtCamera2, facing).also { capabilities = it }
    val sizes = runCatching {
      if (facing == CameraHelper.Facing.FRONT) srtCamera2.resolutionsFront else srtCamera2.resolutionsBack
    }.getOrDefault(emptyList())

    var chosenTier = activeProfile.resolution
    if (chosenTier !in caps.supportedResolutions && caps.supportedResolutions.isNotEmpty()) {
      chosenTier = listOf(ResolutionTier.FHD_1080, ResolutionTier.HD_720, ResolutionTier.UHD_4K)
        .firstOrNull { it in caps.supportedResolutions } ?: ResolutionTier.FHD_1080
    }

    var chosenFps = activeProfile.fps
    val allowedFps = caps.supportedFpsFor(chosenTier)
    if (allowedFps.isNotEmpty() && chosenFps !in allowedFps) {
      chosenFps = if (30 in allowedFps) 30 else allowedFps.max()
    }

    if (chosenTier != activeProfile.resolution || chosenFps != activeProfile.fps) {
      showAlertBanner(
        getString(R.string.err_unsupported_combo, activeProfile.resolution.label, activeProfile.fps),
        showSettingsButton = false
      )
    }

    val matchedSize: Size? = CapabilityInspector.findBestSize(sizes, chosenTier)
    val w = matchedSize?.width ?: chosenTier.width
    val h = matchedSize?.height ?: chosenTier.height
    activeWidth = w
    activeHeight = h
    activeFps = chosenFps
    return Triple(w, h, chosenFps)
  }

  private fun beginSrtStream() {
    userStopped = false
    reconnectCount = 0
    bitrateSamplesSum = 0.0
    bitrateSamplesCount = 0
    lastPacketsLost = 0
    lastDroppedFrames = 0L

    val (targetW, targetH, targetFps) = resolveSafeVideoParams()
    val rotation = CameraHelper.getCameraOrientation(this)
    val caps = capabilities
    val useHevc = activeProfile.codec == CodecChoice.HEVC && (caps?.supportsHevc != false)
    val videoCodec = if (useHevc) VideoCodec.H265 else VideoCodec.H264

    srtCamera2.setVideoCodec(videoCodec)
    srtCamera2.forceBt709Color(activeProfile.bt709Enabled)

    val client = srtCamera2.streamClient
    client.setLatency(activeProfile.latencyMs)
    client.setReTries(30)
    client.setServerSilenceTimeout(6000)
    client.setOnlyVideo(!activeProfile.audioEnabled)
    client.resetDroppedVideoFrames()

    val passphrase = repo.getPassphrase(activeProfile.id)
    if (passphrase.length in 10..79) {
      runCatching { client.setPassphrase(passphrase, EncryptionType.AES128) }
    } else {
      runCatching { client.setPassphrase("", EncryptionType.NONE) }
    }

    val videoPrepared = srtCamera2.prepareVideo(
      targetW,
      targetH,
      targetFps,
      activeProfile.bitrateMbps * 1_000_000,
      1,
      rotation
    )
    if (!videoPrepared) {
      updateStatus(StatusTone.ERROR, getString(R.string.status_encoder_error, "${targetW}x${targetH}@${targetFps}"))
      return
    }

    if (activeProfile.audioEnabled) {
      srtCamera2.setAudioCodec(AudioCodec.AAC)
      val audioPrepared = srtCamera2.prepareAudio(128 * 1024, 48000, true)
      if (!audioPrepared) {
        updateStatus(StatusTone.ERROR, getString(R.string.status_audio_error))
        return
      }
    }

    requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_LOCKED
    streamStartedAtMs = System.currentTimeMillis()
    durationText.visibility = View.VISIBLE
    btnStream.text = getString(R.string.btn_stop)
    btnStream.setBackgroundResource(R.drawable.bg_btn_stop)
    updateStatus(StatusTone.CONNECTING, getString(R.string.status_connecting_to, activeProfile.hostIp))

    srtCamera2.startStream(StreamConfigValidator.buildAndroidSrtUrl(activeProfile.hostIp, activeProfile.port))
  }

  private fun stopStreaming(endReason: String = "Stopped") {
    val wasStreaming = srtCamera2.isStreaming || streamStartedAtMs > 0L
    userStopped = true
    if (srtCamera2.isStreaming) {
      srtCamera2.stopStream()
    }
    requestedOrientation = ActivityInfo.SCREEN_ORIENTATION_SENSOR
    durationText.visibility = View.GONE
    btnStream.text = getString(R.string.btn_start)
    btnStream.setBackgroundResource(R.drawable.bg_btn_start)

    if (wasStreaming && streamStartedAtMs > 0L) {
      val durationSec = ((System.currentTimeMillis() - streamStartedAtMs) / 1000L).coerceAtLeast(0L)
      val avgMbps = if (bitrateSamplesCount > 0) bitrateSamplesSum / bitrateSamplesCount else 0.0
      repo.addHistoryRecord(
        StreamSessionRecord(
          startedAtMs = streamStartedAtMs,
          durationSeconds = durationSec,
          profileName = activeProfile.name,
          targetHost = "${activeProfile.hostIp}:${activeProfile.port}",
          resolutionLabel = "${activeWidth}x${activeHeight}",
          fps = activeFps,
          codec = activeProfile.codec.id,
          avgBitrateMbps = avgMbps,
          reconnectCount = reconnectCount,
          endReason = endReason
        )
      )
      streamStartedAtMs = 0L
    }

    statsText.text = "${activeWidth}x${activeHeight} • ${activeFps}fps • ${activeProfile.codec.id}"
    updateQualityUi(ConnectionQuality.OFFLINE)
    updateStatus(StatusTone.IDLE, getString(R.string.status_ready))
  }

  private fun startCameraPreview() {
    if (!surfaceReady || !hasCameraPermission() || srtCamera2.isOnPreview) return
    val facing = runCatching { srtCamera2.cameraFacing }.getOrDefault(CameraHelper.Facing.BACK)
    refreshCapabilities()
    val (w, h, fps) = resolveSafeVideoParams()
    val rotation = CameraHelper.getCameraOrientation(this)
    srtCamera2.startPreview(facing, w, h, fps, rotation)
    refreshCapabilities()
    if (activeProfile.stabilizationEnabled) {
      runCatching { srtCamera2.enableVideoStabilization() }
    }
    updateTorchIcon()
    statsText.text = "${w}x${h} • ${fps}fps • ${activeProfile.codec.id}"
    if (!srtCamera2.isStreaming) {
      val hostLabel = activeProfile.hostIp.ifBlank { getString(R.string.label_auto) }
      updateStatus(StatusTone.IDLE, "${getString(R.string.status_ready)} ($hostLabel)")
    }
  }

  private fun startTelemetryLoop() {
    telemetryJob?.cancel()
    telemetryJob = lifecycleScope.launch {
      while (isActive) {
        refreshHealthAndTelemetryOnce()
        delay(1000L)
      }
    }
  }

  private fun refreshHealthAndTelemetryOnce() {
    val health = DeviceHealthMonitor.read(this)
    if (health.isThermalWarning) {
      showAlertBanner(getString(R.string.thermal_warning, health.temperatureC), showSettingsButton = false)
    }

    val isLive = ::srtCamera2.isInitialized && srtCamera2.isStreaming
    if (isLive && streamStartedAtMs > 0L) {
      val elapsed = ((System.currentTimeMillis() - streamStartedAtMs) / 1000L).coerceAtLeast(0L)
      durationText.text = String.format(Locale.US, "%02d:%02d:%02d", elapsed / 3600, (elapsed % 3600) / 60, elapsed % 60)

      val client = srtCamera2.streamClient
      val rttMicros = runCatching { client.getRtt() }.getOrDefault(0)
      val totalLost = runCatching { client.getPacketsLost() }.getOrDefault(0)
      val totalDropped = runCatching { client.getDroppedVideoFrames() }.getOrDefault(0L)
      val congested = runCatching { client.hasCongestion() }.getOrDefault(false)

      val lostDelta = (totalLost - lastPacketsLost).coerceAtLeast(0)
      val dropDelta = (totalDropped - lastDroppedFrames).coerceAtLeast(0L)
      lastPacketsLost = totalLost
      lastDroppedFrames = totalDropped

      val quality = StreamConfigValidator.evaluateConnectionQuality(
        isStreaming = true,
        rttMicros = rttMicros,
        packetsLostDelta = lostDelta,
        droppedFramesDelta = dropDelta,
        hasCongestion = congested
      )
      updateQualityUi(quality)

      val rttMs = rttMicros / 1000
      val audioTag = when {
        !activeProfile.audioEnabled -> "Audio:OFF"
        runCatching { srtCamera2.isAudioMuted }.getOrDefault(false) -> "Audio:MUTE"
        else -> "Audio:ON"
      }
      telemetryText.text =
        "RTT:${rttMs}ms • Loss:$totalLost • Drop:$totalDropped • Re:$reconnectCount • $audioTag • ${health.batteryPercent}% ${String.format(Locale.US, "%.0f°C", health.temperatureC)}"
      lastQualityForHeartbeat = quality
      lastRttMsForHeartbeat = rttMs
    } else {
      updateQualityUi(ConnectionQuality.OFFLINE)
      lastQualityForHeartbeat = ConnectionQuality.OFFLINE
      lastRttMsForHeartbeat = 0
      val audioTag = if (activeProfile.audioEnabled) "Audio:ON" else "Audio:OFF"
      telemetryText.text =
        "RTT:- • $audioTag • Bat:${health.batteryPercent}% ${String.format(Locale.US, "%.0f°C", health.temperatureC)}"
    }

    telemetryTickCount++
    if (telemetryTickCount % 2 == 0) {
      sendHeartbeatIfHostConfigured(health.batteryPercent, health.temperatureC, isLive)
    }
  }

  @SuppressLint("HardwareIds")
  private fun sendHeartbeatIfHostConfigured(batteryPercent: Int, temperatureC: Float, isLive: Boolean) {
    val hostIp = activeProfile.hostIp.trim()
    if (!StreamConfigValidator.isValidHost(hostIp)) {
      currentTallyState = "NONE"
      return
    }
    val deviceId = runCatching {
      val androidId = Settings.Secure.getString(contentResolver, Settings.Secure.ANDROID_ID).orEmpty()
      "${android.os.Build.MODEL.replace(" ", "_")}-${androidId.take(6)}"
    }.getOrDefault("android-cam")
    val deviceName = activeProfile.name.ifBlank { android.os.Build.MODEL.ifBlank { "Android" } }
    val state = if (isLive) "LIVE" else "IDLE"
    val resLabel = "${activeWidth}x${activeHeight}"
    val fpsVal = if (isLive && currentFps > 0) currentFps else activeFps
    val mbps = latestBitrateBps / 1_000_000.0
    val port = activeProfile.port
    val qualityName = lastQualityForHeartbeat.name
    val rtt = lastRttMsForHeartbeat
    val audioMuted = !activeProfile.audioEnabled || runCatching { srtCamera2.isAudioMuted }.getOrDefault(false)
    val audioDb = if (audioMuted) -60 else -18
    val codec = activeProfile.codec.id

    lifecycleScope.launch(Dispatchers.IO) {
      val reply = ObsDiscovery.sendCompanionHeartbeat(
        hostIp = hostIp,
        deviceId = deviceId,
        deviceName = deviceName,
        state = state,
        srtPort = port,
        resolution = resLabel,
        fps = fpsVal,
        mbps = mbps,
        quality = qualityName,
        rttMs = rtt,
        batteryPct = batteryPercent,
        tempC = temperatureC,
        audioDb = audioDb,
        audioMuted = audioMuted,
        codec = codec
      )
      launch(Dispatchers.Main) {
        val newTally = reply?.tally ?: "NONE"
        if (newTally != currentTallyState) {
          currentTallyState = newTally
          val base = if (isLive) "LIVE • ${activeWidth}x${activeHeight}" else "${getString(R.string.status_ready)} (${activeProfile.name})"
          val tagged = when (newTally) {
            "PROGRAM" -> "[ON AIR] $base"
            "PREVIEW" -> "[PREVIEW] $base"
            else -> base
          }
          updateStatus(if (isLive) StatusTone.LIVE else StatusTone.IDLE, tagged)
        }
        val cmdId = reply?.commandId
        val cmdPayload = reply?.commandPayload
        if (cmdId != null && cmdId > lastRemoteCommandId && cmdPayload != null) {
          lastRemoteCommandId = cmdId
          handleRemoteOperatorCommand(cmdPayload)
        }
      }
    }
  }

  private fun handleRemoteOperatorCommand(payload: String) {
    val parts = payload.split(":")
    val op = parts.firstOrNull().orEmpty()
    when (op) {
      "RENAME" -> {
        val newName = payload.substringAfter(":", "").trim()
        if (newName.isNotEmpty()) {
          activeProfile = activeProfile.copy(name = newName)
          repo.upsertProfile(activeProfile)
          Toast.makeText(this, "Camera renamed: $newName", Toast.LENGTH_SHORT).show()
        }
      }
      "SET_PORT" -> {
        val newPort = parts.getOrNull(1)?.toIntOrNull()
        if (newPort != null && newPort in 1024..65535) {
          activeProfile = activeProfile.copy(port = newPort)
          repo.upsertProfile(activeProfile)
          Toast.makeText(this, "SRT port → $newPort", Toast.LENGTH_SHORT).show()
        }
      }
      "SET_MUTE" -> {
        val muted = parts.getOrNull(1) == "1"
        if (::srtCamera2.isInitialized && activeProfile.audioEnabled) {
          if (muted) {
            srtCamera2.disableAudio()
            btnMuteAudio.setImageResource(R.drawable.ic_mute)
          } else {
            srtCamera2.enableAudio()
            btnMuteAudio.setImageResource(R.drawable.ic_mic_on)
          }
        }
      }
      "SET_VIDEO" -> {
        val resTier = ResolutionTier.fromId(parts.getOrNull(1))
        val fpsVal = parts.getOrNull(2)?.toIntOrNull() ?: activeProfile.fps
        val mbpsVal = parts.getOrNull(3)?.toIntOrNull() ?: activeProfile.bitrateMbps
        val codecChoice = CodecChoice.fromId(parts.getOrNull(4))
        activeProfile = activeProfile.copy(
          resolution = resTier,
          fps = fpsVal,
          bitrateMbps = mbpsVal.coerceIn(2, 50),
          codec = codecChoice
        )
        repo.upsertProfile(activeProfile)
        if (!srtCamera2.isStreaming && surfaceReady && hasCameraPermission()) {
          srtCamera2.stopPreview()
          startCameraPreview()
        } else {
          Toast.makeText(this, "Remote video applied on next stream: ${resTier.label}@${fpsVal}", Toast.LENGTH_SHORT).show()
        }
      }
      "START_STREAM" -> {
        if (!srtCamera2.isStreaming) startStreamingFlow()
      }
      "STOP_STREAM" -> {
        if (srtCamera2.isStreaming) stopStreaming("Remote Director Stop")
      }
      "RECONNECT" -> {
        if (srtCamera2.isStreaming) {
          stopStreaming("Remote Reconnect")
          lifecycleScope.launch {
            delay(800L)
            startStreamingFlow()
          }
        } else {
          startStreamingFlow()
        }
      }
    }
  }

  private fun updateQualityUi(quality: ConnectionQuality) {
    val (resId, colorRes) = when (quality) {
      ConnectionQuality.EXCELLENT -> R.string.quality_excellent to R.color.accent_excellent
      ConnectionQuality.GOOD -> R.string.quality_good to R.color.accent_good
      ConnectionQuality.FAIR -> R.string.quality_fair to R.color.accent_fair
      ConnectionQuality.POOR -> R.string.quality_poor to R.color.accent_poor
      ConnectionQuality.OFFLINE -> R.string.quality_offline to R.color.accent_idle
    }
    qualityBadge.setText(resId)
    qualityBadge.setTextColor(ContextCompat.getColor(this, colorRes))
  }

  private fun setDimmer(enabled: Boolean) {
    dimmerOverlay.visibility = if (enabled) View.VISIBLE else View.GONE
    val lp = window.attributes
    lp.screenBrightness = if (enabled) 0.01f else WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE
    window.attributes = lp
  }

  private fun updateTorchIcon() {
    val supported = capabilities?.supportsTorch ?: true
    btnTorch.isEnabled = supported
    btnTorch.alpha = when {
      !supported -> 0.35f
      runCatching { srtCamera2.isLanternEnabled }.getOrDefault(false) -> 1.0f
      else -> 0.7f
    }
  }

  private fun showAlertBanner(message: String, showSettingsButton: Boolean) {
    alertBanner.visibility = View.VISIBLE
    alertBannerText.text = message
    btnAlertAction.visibility = if (showSettingsButton) View.VISIBLE else View.GONE
  }

  private fun hideAlertBanner() {
    alertBanner.visibility = View.GONE
  }

  private fun showHistoryDialog() {
    val items = repo.getHistory()
    val fmt = SimpleDateFormat("yyyy-MM-dd HH:mm", Locale.US)
    val body = if (items.isEmpty()) {
      getString(R.string.history_empty)
    } else {
      items.joinToString("\n\n") { rec ->
        val date = fmt.format(Date(rec.startedAtMs))
        "$date | ${rec.profileName}\n${rec.targetHost} • ${rec.resolutionLabel}@${rec.fps} (${rec.codec})\n${rec.durationSeconds}s • ${String.format(Locale.US, "%.1f", rec.avgBitrateMbps)} Mbps • Re:${rec.reconnectCount} • ${rec.endReason}"
      }
    }
    AlertDialog.Builder(this)
      .setTitle(R.string.history_title)
      .setMessage(body)
      .setPositiveButton(R.string.btn_close, null)
      .setNeutralButton("Clear") { _, _ -> repo.clearHistory() }
      .show()
  }

  private fun showHelpDialog() {
    AlertDialog.Builder(this)
      .setTitle(R.string.help_title)
      .setMessage(R.string.help_body)
      .setPositiveButton(R.string.btn_close, null)
      .show()
  }

  private fun exportProfilesToClipboard() {
    val json = repo.exportProfilesJson()
    val clipboard = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
    clipboard.setPrimaryClip(ClipData.newPlainText("OBS 4K Cam Profiles", json))
    Toast.makeText(this, "Exported profiles JSON to clipboard (secrets excluded)", Toast.LENGTH_LONG).show()
  }

  private fun showImportJsonDialog() {
    val input = EditText(this).apply {
      hint = "{\"schemaVersion\": 2, \"profiles\": [...]}"
      minLines = 4
    }
    AlertDialog.Builder(this)
      .setTitle(R.string.btn_import)
      .setView(input)
      .setPositiveButton(R.string.btn_save) { _, _ ->
        val raw = input.text?.toString().orEmpty()
        val count = runCatching { repo.importProfilesJson(raw) }.getOrDefault(0)
        if (count > 0) {
          activeProfile = repo.getActiveProfile()
          loadProfileIntoUi(activeProfile)
          Toast.makeText(this, "Imported $count profile(s)", Toast.LENGTH_SHORT).show()
        } else {
          Toast.makeText(this, "Invalid JSON format", Toast.LENGTH_SHORT).show()
        }
      }
      .setNegativeButton(R.string.btn_close, null)
      .show()
  }

  private fun handlePairingIntent(intent: Intent?): Boolean {
    val rawUrl = intent?.data?.toString() ?: return false
    return applyPairingUrl(rawUrl)
  }

  private fun applyPairingUrl(rawUrl: String, autoStart: Boolean = false): Boolean {
    val parsed = QrPairingParser.parse(rawUrl) ?: return false
    val nextHost = parsed.host?.takeIf { it.isNotBlank() } ?: activeProfile.hostIp
    val nextPort = parsed.port ?: activeProfile.port
    val nextName = parsed.cameraName?.takeIf { it.isNotBlank() } ?: activeProfile.name
    activeProfile = activeProfile.copy(
      name = nextName,
      hostIp = nextHost,
      port = nextPort
    )
    repo.upsertProfile(activeProfile)
    loadProfileIntoUi(activeProfile)
    editHostIp.setText(activeProfile.hostIp)
    editPort.setText(activeProfile.port.toString())

    if (parsed.host == null && parsed.token != null && parsed.signalBaseUrl != null) {
      updateStatus(StatusTone.CONNECTING, "Resolving QR studio session…")
      lifecycleScope.launch(kotlinx.coroutines.Dispatchers.IO) {
        val resolved = runCatching {
          val url = java.net.URL("${parsed.signalBaseUrl.trimEnd('/')}/api/pair-info/${parsed.token}")
          val conn = (url.openConnection() as java.net.HttpURLConnection).apply {
            connectTimeout = 5000
            readTimeout = 5000
          }
          if (conn.responseCode == 200) {
            val txt = conn.inputStream.bufferedReader().readText()
            org.json.JSONObject(txt)
          } else null
        }.getOrNull()
        kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Main) {
          val sHost = resolved?.optString("srtHost").orEmpty().takeIf { it.isNotBlank() }
          val sPort = resolved?.optInt("srtPort", activeProfile.port)?.takeIf { it in 1..65535 } ?: activeProfile.port
          val sName = resolved?.optString("cameraName").orEmpty().takeIf { it.isNotBlank() } ?: activeProfile.name
          if (sHost != null) {
            activeProfile = activeProfile.copy(name = sName, hostIp = sHost, port = sPort)
            repo.upsertProfile(activeProfile)
            loadProfileIntoUi(activeProfile)
            editHostIp.setText(sHost)
            editPort.setText(sPort.toString())
            updateStatus(StatusTone.IDLE, getString(R.string.status_found_obs, sName, "$sHost:$sPort"))
            Toast.makeText(this@MainActivity, "QR Paired: $sName ($sHost:$sPort)", Toast.LENGTH_SHORT).show()
            if (autoStart && !srtCamera2.isStreaming) {
              openGlView.postDelayed({ if (!srtCamera2.isStreaming) startStreamingFlow() }, 350L)
            }
          } else {
            runAutoDiscovery(autoStart = autoStart)
          }
        }
      }
      return true
    }

    if (nextHost.isNotBlank()) {
      updateStatus(StatusTone.IDLE, getString(R.string.status_found_obs, nextName, "$nextHost:$nextPort"))
      Toast.makeText(this, "QR paired: $nextName ($nextHost:$nextPort)", Toast.LENGTH_LONG).show()
      if (autoStart && !srtCamera2.isStreaming) {
        openGlView.postDelayed({ if (!srtCamera2.isStreaming) startStreamingFlow() }, 350L)
      }
    } else {
      Toast.makeText(this, "QR token detected ($nextPort) — discovering Mac IP...", Toast.LENGTH_SHORT).show()
      runAutoDiscovery(autoStart = autoStart)
    }
    return true
  }

  private fun showPairLinkDialog() {
    val input = EditText(this).apply {
      hint = "obs4kcam://pair?host=192.168.x.x&port=9000 or https://..."
      minLines = 2
    }
    AlertDialog.Builder(this)
      .setTitle("QR / Universal Connect Link")
      .setView(input)
      .setPositiveButton(R.string.btn_save) { _, _ ->
        val raw = input.text?.toString().orEmpty()
        if (!applyPairingUrl(raw)) {
          Toast.makeText(this, "Invalid obs4kcam:// or pairing link", Toast.LENGTH_SHORT).show()
        }
      }
      .setNegativeButton(R.string.btn_close, null)
      .show()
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
    if (activeProfile.audioEnabled && !hasAudioPermission()) perms.add(Manifest.permission.RECORD_AUDIO)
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

  override fun onConfigurationChanged(newConfig: Configuration) {
    super.onConfigurationChanged(newConfig)
    hideSystemBars()
    if (!srtCamera2.isStreaming && surfaceReady && hasCameraPermission()) {
      srtCamera2.stopPreview()
      startCameraPreview()
    }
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
    stopMicTesterIfRunning()
    if (srtCamera2.isStreaming) {
      stopStreaming("Surface destroyed")
    }
    if (srtCamera2.isOnPreview) {
      srtCamera2.stopPreview()
    }
  }

  override fun onDestroy() {
    super.onDestroy()
    telemetryJob?.cancel()
    stopMicTesterIfRunning()
    if (srtCamera2.isStreaming) {
      stopStreaming("Activity destroyed")
    }
    if (srtCamera2.isOnPreview) {
      srtCamera2.stopPreview()
    }
  }

  // --- ConnectChecker ---

  override fun onConnectionStarted(url: String) {
    runOnUiThread {
      updateStatus(StatusTone.CONNECTING, getString(R.string.status_connecting_to, activeProfile.hostIp))
    }
  }

  override fun onConnectionSuccess() {
    runOnUiThread {
      updateStatus(StatusTone.LIVE, "LIVE • ${activeWidth}x${activeHeight}")
    }
  }

  override fun onConnectionFailed(reason: String) {
    runOnUiThread {
      if (!userStopped && srtCamera2.streamClient.reTry(2500, reason, null)) {
        reconnectCount++
        updateStatus(StatusTone.CONNECTING, getString(R.string.status_retrying, reconnectCount))
      } else {
        stopStreaming("Failed: $reason")
        updateStatus(StatusTone.ERROR, getString(R.string.status_failed, reason))
      }
    }
  }

  override fun onNewBitrate(bitrate: Long) {
    latestBitrateBps = bitrate
    val mbps = bitrate / 1_000_000.0
    bitrateSamplesSum += mbps
    bitrateSamplesCount++
    runOnUiThread {
      val fpsDisplay = if (currentFps > 0) currentFps else activeFps
      statsText.text = String.format(
        Locale.US,
        "%dx%d • %dfps • %.1f Mbps • %s",
        activeWidth,
        activeHeight,
        fpsDisplay,
        mbps,
        activeProfile.codec.id
      )
    }
  }

  override fun onDisconnect() {
    runOnUiThread {
      if (!userStopped && srtCamera2.isStreaming) {
        stopStreaming("Disconnected")
      }
    }
  }

  override fun onAuthError() {
    runOnUiThread {
      stopStreaming("Auth error")
      updateStatus(StatusTone.ERROR, getString(R.string.status_auth_error))
    }
  }

  override fun onAuthSuccess() = Unit
}
