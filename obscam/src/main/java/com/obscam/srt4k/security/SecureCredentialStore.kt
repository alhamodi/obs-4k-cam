package com.obscam.srt4k.security

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class SecureCredentialStore(context: Context) {

  private val prefs = context.getSharedPreferences("obs_4k_cam_secrets", Context.MODE_PRIVATE)

  fun savePassphrase(profileId: String, passphrase: String) {
    val clean = passphrase.trim()
    if (clean.isEmpty()) {
      deletePassphrase(profileId)
      return
    }
    val cipher = Cipher.getInstance(TRANSFORMATION)
    cipher.init(Cipher.ENCRYPT_MODE, getOrCreateSecretKey())
    val iv = cipher.iv
    val encrypted = cipher.doFinal(clean.toByteArray(Charsets.UTF_8))
    val payload = Base64.encodeToString(iv, Base64.NO_WRAP) + ":" +
      Base64.encodeToString(encrypted, Base64.NO_WRAP)
    prefs.edit().putString(keyFor(profileId), payload).apply()
  }

  fun getPassphrase(profileId: String): String {
    val raw = prefs.getString(keyFor(profileId), null) ?: return ""
    return runCatching {
      val parts = raw.split(":")
      if (parts.size != 2) return@runCatching ""
      val iv = Base64.decode(parts[0], Base64.NO_WRAP)
      val cipherText = Base64.decode(parts[1], Base64.NO_WRAP)
      val cipher = Cipher.getInstance(TRANSFORMATION)
      cipher.init(Cipher.DECRYPT_MODE, getOrCreateSecretKey(), GCMParameterSpec(128, iv))
      String(cipher.doFinal(cipherText), Charsets.UTF_8)
    }.getOrDefault("")
  }

  fun deletePassphrase(profileId: String) {
    prefs.edit().remove(keyFor(profileId)).apply()
  }

  private fun keyFor(profileId: String): String = "srt_pass_$profileId"

  private fun getOrCreateSecretKey(): SecretKey {
    val keyStore = KeyStore.getInstance(ANDROID_KEYSTORE).apply { load(null) }
    val existing = keyStore.getKey(KEY_ALIAS, null) as? SecretKey
    if (existing != null) return existing

    val keyGen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, ANDROID_KEYSTORE)
    val spec = KeyGenParameterSpec.Builder(
      KEY_ALIAS,
      KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
    )
      .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
      .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
      .setKeySize(256)
      .build()
    keyGen.init(spec)
    return keyGen.generateKey()
  }

  companion object {
    private const val ANDROID_KEYSTORE = "AndroidKeyStore"
    private const val KEY_ALIAS = "obs_4k_cam_srt_key_v2"
    private const val TRANSFORMATION = "AES/GCM/NoPadding"
  }
}
