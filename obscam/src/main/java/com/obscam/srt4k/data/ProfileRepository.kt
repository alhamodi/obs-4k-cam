package com.obscam.srt4k.data

import android.content.Context
import com.obscam.srt4k.model.AppLanguage
import com.obscam.srt4k.model.StreamConfigValidator
import com.obscam.srt4k.model.StreamProfile
import com.obscam.srt4k.model.StreamSessionRecord
import com.obscam.srt4k.model.ThemeMode
import com.obscam.srt4k.security.SecureCredentialStore
import org.json.JSONArray
import org.json.JSONObject

class ProfileRepository(context: Context) {

  private val prefs = context.getSharedPreferences("obs_4k_cam_v2_prefs", Context.MODE_PRIVATE)
  private val credentialStore = SecureCredentialStore(context)

  var themeMode: ThemeMode
    get() = ThemeMode.fromId(prefs.getString(KEY_THEME, ThemeMode.DARK.id))
    set(value) = prefs.edit().putString(KEY_THEME, value.id).apply()

  var appLanguage: AppLanguage
    get() = AppLanguage.fromTag(prefs.getString(KEY_LANG, AppLanguage.ARABIC.tag))
    set(value) = prefs.edit().putString(KEY_LANG, value.tag).apply()

  var activeProfileId: String
    get() {
      val saved = prefs.getString(KEY_ACTIVE_PROFILE_ID, null)
      val all = getProfiles()
      return if (saved != null && all.any { it.id == saved }) saved else all.first().id
    }
    set(value) = prefs.edit().putString(KEY_ACTIVE_PROFILE_ID, value).apply()

  fun getActiveProfile(): StreamProfile {
    val all = getProfiles()
    val id = activeProfileId
    return all.firstOrNull { it.id == id } ?: all.first()
  }

  fun getProfiles(): List<StreamProfile> {
    val raw = prefs.getString(KEY_PROFILES, null)
    if (raw.isNullOrBlank()) {
      val defaults = StreamProfile.builtInPresets()
      saveProfiles(defaults)
      return defaults
    }
    val parsed = runCatching {
      val array = JSONArray(raw)
      buildList {
        for (i in 0 until array.length()) {
          val obj = array.optJSONObject(i) ?: continue
          add(StreamProfile.fromJson(obj))
        }
      }
    }.getOrDefault(emptyList())

    if (parsed.isEmpty()) {
      val defaults = StreamProfile.builtInPresets()
      saveProfiles(defaults)
      return defaults
    }
    return parsed
  }

  fun upsertProfile(profile: StreamProfile, passphrase: String? = null) {
    val list = getProfiles().toMutableList()
    val idx = list.indexOfFirst { it.id == profile.id }
    if (idx >= 0) {
      list[idx] = profile
    } else {
      list.add(0, profile)
    }
    saveProfiles(list)
    activeProfileId = profile.id
    if (passphrase != null) {
      credentialStore.savePassphrase(profile.id, passphrase)
    }
  }

  fun deleteProfile(profileId: String): Boolean {
    val list = getProfiles().toMutableList()
    if (list.size <= 1) return false
    val removed = list.removeAll { it.id == profileId }
    if (!removed) return false
    saveProfiles(list)
    credentialStore.deletePassphrase(profileId)
    if (activeProfileId == profileId) {
      activeProfileId = list.first().id
    }
    return true
  }

  fun getPassphrase(profileId: String): String = credentialStore.getPassphrase(profileId)

  fun exportProfilesJson(): String = StreamConfigValidator.exportProfilesToJson(getProfiles())

  fun importProfilesJson(rawJson: String): Int {
    val imported = StreamConfigValidator.importProfilesFromJson(rawJson)
    if (imported.isEmpty()) return 0
    val current = getProfiles().toMutableList()
    for (p in imported) {
      val idx = current.indexOfFirst { it.id == p.id }
      if (idx >= 0) current[idx] = p else current.add(p)
    }
    saveProfiles(current)
    return imported.size
  }

  fun getHistory(): List<StreamSessionRecord> {
    val raw = prefs.getString(KEY_HISTORY, null) ?: return emptyList()
    return runCatching {
      val arr = JSONArray(raw)
      buildList {
        for (i in 0 until arr.length()) {
          val obj = arr.optJSONObject(i) ?: continue
          add(StreamSessionRecord.fromJson(obj))
        }
      }
    }.getOrDefault(emptyList())
  }

  fun addHistoryRecord(record: StreamSessionRecord) {
    val list = getHistory().toMutableList()
    list.add(0, record)
    val trimmed = list.take(30)
    val arr = JSONArray()
    trimmed.forEach { arr.put(it.toJson()) }
    prefs.edit().putString(KEY_HISTORY, arr.toString()).apply()
  }

  fun clearHistory() {
    prefs.edit().remove(KEY_HISTORY).apply()
  }

  private fun saveProfiles(profiles: List<StreamProfile>) {
    val arr = JSONArray()
    profiles.forEach { arr.put(it.toSafeJson()) }
    prefs.edit().putString(KEY_PROFILES, arr.toString()).apply()
  }

  companion object {
    private const val KEY_PROFILES = "profiles_json_v2"
    private const val KEY_ACTIVE_PROFILE_ID = "active_profile_id"
    private const val KEY_HISTORY = "stream_history_v2"
    private const val KEY_THEME = "theme_mode"
    private const val KEY_LANG = "app_language"
  }
}
