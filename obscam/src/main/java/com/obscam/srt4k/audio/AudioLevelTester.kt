package com.obscam.srt4k.audio

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlin.math.log10
import kotlin.math.sqrt

class AudioLevelTester {

  private var job: Job? = null

  @SuppressLint("MissingPermission")
  fun start(
    scope: CoroutineScope,
    onLevel: (normalized0to100: Int, db: Int) -> Unit,
    onError: (String) -> Unit
  ) {
    stop()
    job = scope.launch(Dispatchers.IO) {
      val sampleRate = 48000
      val minBuffer = AudioRecord.getMinBufferSize(
        sampleRate,
        AudioFormat.CHANNEL_IN_MONO,
        AudioFormat.ENCODING_PCM_16BIT
      )
      if (minBuffer <= 0) {
        withContext(Dispatchers.Main) { onError("Audio buffer unavailable") }
        return@launch
      }

      val recorder = runCatching {
        AudioRecord(
          MediaRecorder.AudioSource.MIC,
          sampleRate,
          AudioFormat.CHANNEL_IN_MONO,
          AudioFormat.ENCODING_PCM_16BIT,
          minBuffer * 2
        )
      }.getOrNull()

      if (recorder == null || recorder.state != AudioRecord.STATE_INITIALIZED) {
        recorder?.release()
        withContext(Dispatchers.Main) { onError("AudioRecord initialization failed") }
        return@launch
      }

      val buffer = ShortArray(minBuffer / 2)
      try {
        recorder.startRecording()
        while (isActive) {
          val read = recorder.read(buffer, 0, buffer.size)
          if (read > 0) {
            var sum = 0.0
            for (i in 0 until read) {
              val sample = buffer[i].toDouble()
              sum += sample * sample
            }
            val rms = sqrt(sum / read)
            val db = if (rms > 1.0) (20.0 * log10(rms / 32767.0)).toInt() else -60
            val normalized = ((db + 60) * 100 / 60).coerceIn(0, 100)
            withContext(Dispatchers.Main) {
              onLevel(normalized, db.coerceIn(-60, 0))
            }
          }
        }
      } finally {
        runCatching { recorder.stop() }
        runCatching { recorder.release() }
      }
    }
  }

  fun stop() {
    job?.cancel()
    job = null
  }
}
