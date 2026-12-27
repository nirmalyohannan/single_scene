package com.example.single_scene

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * Keeps short secrets, such as an API key. The files are encrypted with a key that stays in the
 * phone's own key store, so a copy of them is of no use.
 */
class Secrets(context: Context) {
    private val folder = File(context.noBackupFilesDir, "secrets")

    private fun file(name: String): File {
        require(Regex("[a-z-]+").matches(name)) { "Not a name" }
        return File(folder, name)
    }

    private fun key(): SecretKey {
        val store = KeyStore.getInstance(STORE).apply { load(null) }
        (store.getKey(ALIAS, null) as SecretKey?)?.let { return it }
        val purposes = KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        return KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE).apply {
            init(
                KeyGenParameterSpec.Builder(ALIAS, purposes)
                    .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                    .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                    .setKeySize(256)
                    .build(),
            )
        }.generateKey()
    }

    fun save(name: String, text: String) {
        val cipher = Cipher.getInstance(CIPHER).apply { init(Cipher.ENCRYPT_MODE, key()) }
        folder.mkdirs()
        val next = File(folder, "$name.new")
        next.writeBytes(byteArrayOf(cipher.iv.size.toByte()) + cipher.iv + cipher.doFinal(text.toByteArray()))
        check(next.renameTo(file(name))) { "Cannot save" }
    }

    /** Null if there is none, or if the phone can no longer read it. */
    fun load(name: String): String? = runCatching {
        val data = file(name).takeIf { it.exists() }?.readBytes() ?: return null
        val start = 1 + data[0]
        val cipher = Cipher.getInstance(CIPHER)
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, data, 1, data[0].toInt()))
        String(cipher.doFinal(data, start, data.size - start))
    }.getOrNull()

    fun delete(name: String) {
        file(name).delete()
    }

    private companion object {
        const val STORE = "AndroidKeyStore"
        const val ALIAS = "single-scene-secrets"
        const val CIPHER = "AES/GCM/NoPadding"
    }
}

class SecretChannel(context: Context, messenger: BinaryMessenger) {
    private val secrets = Secrets(context)

    init {
        MethodChannel(messenger, "single_scene/secrets").setMethodCallHandler { call, result ->
            val name = call.argument<String>("name")!!
            runCatching {
                when (call.method) {
                    "save" -> secrets.save(name, call.argument<String>("text")!!)
                    "load" -> secrets.load(name)
                    "delete" -> secrets.delete(name)
                    else -> return@setMethodCallHandler result.notImplemented()
                }
            }.fold(
                { result.success(it as? String) },
                // The message of the error could hold what was to be saved.
                { result.error("failed", "This phone cannot keep it safely", null) },
            )
        }
    }
}
