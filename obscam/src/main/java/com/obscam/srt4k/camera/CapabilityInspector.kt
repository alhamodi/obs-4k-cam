package com.obscam.srt4k.camera

import android.content.Context
import android.hardware.camera2.CameraCharacteristics
import android.hardware.camera2.CameraManager
import android.media.MediaCodecInfo
import android.media.MediaCodecList
import android.os.Build
import android.util.Range
import android.util.Size
import com.obscam.srt4k.model.CodecChoice
import com.obscam.srt4k.model.DeviceCapabilities
import com.obscam.srt4k.model.ResolutionTier
import com.pedro.encoder.input.video.CameraHelper
import com.pedro.library.srt.SrtCamera2
import kotlin.math.abs

object CapabilityInspector {

  fun inspect(context: Context, camera: SrtCamera2, facing: CameraHelper.Facing): DeviceCapabilities {
    val camManager = context.getSystemService(Context.CAMERA_SERVICE) as? CameraManager
    val cameraIds = runCatching { camManager?.cameraIdList ?: emptyArray() }.getOrDefault(emptyArray())
    if (cameraIds.isEmpty()) {
      return DeviceCapabilities(
        hasCamera = false,
        supportedResolutions = emptySet(),
        supportedFpsFor4K = emptySet(),
        supportedFpsFor1080p = emptySet(),
        supportedFpsFor720p = emptySet(),
        supportsHevc = false,
        supportsH264 = false,
        minZoom = 1f,
        maxZoom = 1f,
        minExposure = 0,
        maxExposure = 0,
        supportsTorch = false,
        supportedAwbModes = emptyList()
      )
    }

    val targetLensFacing = if (facing == CameraHelper.Facing.FRONT) {
      CameraCharacteristics.LENS_FACING_FRONT
    } else {
      CameraCharacteristics.LENS_FACING_BACK
    }
    val chars = runCatching {
      cameraIds.firstNotNullOfOrNull { id ->
        val c = camManager?.getCameraCharacteristics(id)
        if (c?.get(CameraCharacteristics.LENS_FACING) == targetLensFacing) c else null
      } ?: camManager?.getCameraCharacteristics(cameraIds.first())
    }.getOrNull()

    val sizes: List<Size> = runCatching {
      if (facing == CameraHelper.Facing.FRONT) camera.resolutionsFront else camera.resolutionsBack
    }.getOrDefault(emptyList())

    val hevcSupported = isCodecAvailable(CodecChoice.HEVC.mimeType)
    val h264Supported = isCodecAvailable(CodecChoice.H264.mimeType)

    val fps4K = supportedFpsForTier(camera, facing, sizes, ResolutionTier.UHD_4K)
    val fps1080 = supportedFpsForTier(camera, facing, sizes, ResolutionTier.FHD_1080)
    val fps720 = supportedFpsForTier(camera, facing, sizes, ResolutionTier.HD_720)

    val supportedRes = buildSet {
      if (fps4K.isNotEmpty()) add(ResolutionTier.UHD_4K)
      if (fps1080.isNotEmpty()) add(ResolutionTier.FHD_1080)
      if (fps720.isNotEmpty()) add(ResolutionTier.HD_720)
    }

    val zoomRange = runCatching { camera.zoomRange }.getOrNull()
    val fallbackMaxZoom = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
      chars?.get(CameraCharacteristics.CONTROL_ZOOM_RATIO_RANGE)?.upper
    } else {
      chars?.get(CameraCharacteristics.SCALER_AVAILABLE_MAX_DIGITAL_ZOOM)
    } ?: 1f
    val minZoom = zoomRange?.lower ?: 1f
    val maxZoom = (zoomRange?.upper ?: fallbackMaxZoom).coerceAtLeast(1f)

    val expRange = chars?.get(CameraCharacteristics.CONTROL_AE_COMPENSATION_RANGE)
    val minExp = runCatching { camera.minExposure }.getOrDefault(0).let {
      if (it == 0 && expRange != null) expRange.lower else it
    }
    val maxExp = runCatching { camera.maxExposure }.getOrDefault(0).let {
      if (it == 0 && expRange != null) expRange.upper else it
    }
    val torch = runCatching { camera.isLanternSupported }.getOrDefault(false) ||
      (chars?.get(CameraCharacteristics.FLASH_INFO_AVAILABLE) == true)
    val awbModes = runCatching { camera.autoWhiteBalanceModesAvailable }.getOrDefault(emptyList()).ifEmpty {
      chars?.get(CameraCharacteristics.CONTROL_AWB_AVAILABLE_MODES)?.toList() ?: emptyList()
    }

    return DeviceCapabilities(
      hasCamera = true,
      supportedResolutions = supportedRes,
      supportedFpsFor4K = fps4K,
      supportedFpsFor1080p = fps1080,
      supportedFpsFor720p = fps720,
      supportsHevc = hevcSupported,
      supportsH264 = h264Supported,
      minZoom = minZoom,
      maxZoom = maxZoom,
      minExposure = minExp,
      maxExposure = maxExp,
      supportsTorch = torch,
      supportedAwbModes = awbModes
    )
  }

  fun findBestSize(sizes: List<Size>, tier: ResolutionTier): Size? {
    if (sizes.isEmpty()) return null
    val exact = sizes.firstOrNull { it.width == tier.width && it.height == tier.height }
    if (exact != null) return exact
    return sizes
      .filter { it.width >= it.height && abs((it.width.toFloat() / it.height) - (16f / 9f)) < 0.08f }
      .firstOrNull { abs(it.width - tier.width) <= 200 }
  }

  private fun supportedFpsForTier(
    camera: SrtCamera2,
    facing: CameraHelper.Facing,
    sizes: List<Size>,
    tier: ResolutionTier
  ): Set<Int> {
    val matchedSize = findBestSize(sizes, tier) ?: return emptySet()
    val cameraRanges: List<Range<Int>> = runCatching {
      camera.getSupportedFps(matchedSize, facing)
    }.getOrDefault(emptyList())

    val encoderSupports24 = isEncoderRateSupported(matchedSize.width, matchedSize.height, 24)
    val encoderSupports30 = isEncoderRateSupported(matchedSize.width, matchedSize.height, 30)
    val encoderSupports60 = isEncoderRateSupported(matchedSize.width, matchedSize.height, 60)

    val result = linkedSetOf<Int>()
    for (target in listOf(24, 30, 60)) {
      val camOk = cameraRanges.isEmpty() || cameraRanges.any { range ->
        range.upper >= target && range.lower <= target
      }
      val encOk = when (target) {
        24 -> encoderSupports24
        30 -> encoderSupports30
        60 -> encoderSupports60
        else -> false
      }
      if (camOk && encOk) result.add(target)
    }
    return result
  }

  private fun isCodecAvailable(mimeType: String): Boolean {
    val codecs = runCatching { MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos }.getOrNull()
      ?: return false
    return codecs.any { info ->
      info.isEncoder && info.supportedTypes.any { it.equals(mimeType, ignoreCase = true) }
    }
  }

  private fun isEncoderRateSupported(width: Int, height: Int, fps: Int): Boolean {
    val codecs = runCatching { MediaCodecList(MediaCodecList.REGULAR_CODECS).codecInfos }.getOrNull()
      ?: return false
    for (info in codecs) {
      if (!info.isEncoder) continue
      if (!isHardwareEncoder(info)) continue
      for (mime in listOf(CodecChoice.HEVC.mimeType, CodecChoice.H264.mimeType)) {
        if (!info.supportedTypes.any { it.equals(mime, ignoreCase = true) }) continue
        val caps = runCatching { info.getCapabilitiesForType(mime).videoCapabilities }.getOrNull() ?: continue
        if (runCatching { caps.areSizeAndRateSupported(width, height, fps.toDouble()) }.getOrDefault(false)) {
          return true
        }
      }
    }
    return false
  }

  private fun isHardwareEncoder(info: MediaCodecInfo): Boolean {
    return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      info.isHardwareAccelerated
    } else {
      val name = info.name.lowercase()
      !name.startsWith("omx.google.") && !name.startsWith("c2.android.")
    }
  }
}
