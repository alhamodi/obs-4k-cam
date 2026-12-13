package com.obscam.srt4k.system

import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.os.BatteryManager
import android.os.Build
import android.os.PowerManager

data class DeviceHealthSnapshot(
  val batteryPercent: Int,
  val temperatureC: Float,
  val isCharging: Boolean,
  val thermalLevel: Int // 0 = normal, 1 = light, 2 = moderate, 3+ = severe/critical
) {
  val isThermalWarning: Boolean
    get() = thermalLevel >= 2 || temperatureC >= 43.0f
}

object DeviceHealthMonitor {

  fun read(context: Context): DeviceHealthSnapshot {
    val batteryIntent = runCatching {
      context.registerReceiver(null, IntentFilter(Intent.ACTION_BATTERY_CHANGED))
    }.getOrNull()

    val level = batteryIntent?.getIntExtra(BatteryManager.EXTRA_LEVEL, -1) ?: -1
    val scale = batteryIntent?.getIntExtra(BatteryManager.EXTRA_SCALE, 100) ?: 100
    val pct = if (level >= 0 && scale > 0) (level * 100 / scale) else 100

    val tempTenths = batteryIntent?.getIntExtra(BatteryManager.EXTRA_TEMPERATURE, 300) ?: 300
    val tempC = tempTenths / 10.0f

    val status = batteryIntent?.getIntExtra(BatteryManager.EXTRA_STATUS, -1) ?: -1
    val charging = status == BatteryManager.BATTERY_STATUS_CHARGING ||
      status == BatteryManager.BATTERY_STATUS_FULL

    val thermal = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
      val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
      when (pm?.currentThermalStatus ?: PowerManager.THERMAL_STATUS_NONE) {
        PowerManager.THERMAL_STATUS_NONE -> 0
        PowerManager.THERMAL_STATUS_LIGHT -> 1
        PowerManager.THERMAL_STATUS_MODERATE -> 2
        else -> 3
      }
    } else {
      if (tempC >= 43.0f) 2 else 0
    }

    return DeviceHealthSnapshot(
      batteryPercent = pct,
      temperatureC = tempC,
      isCharging = charging,
      thermalLevel = thermal
    )
  }
}
