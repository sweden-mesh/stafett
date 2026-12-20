package se.telamon.stafett

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * A few values kept encrypted on this phone only (a repeater's admin password, when its owner asks
 * for it to be remembered). Each is sealed with AES-GCM under a key that Android's keystore makes
 * and never hands out, and written to the app's no-backup folder, one file per name. Nothing here
 * needs a library beyond Android itself.
 */
class Secrets(private val context: Context, messenger: BinaryMessenger) {
    companion object {
        private const val KEY_ALIAS = "stafett.secrets"
        private const val STORE = "AndroidKeyStore"
        private const val IV_BYTES = 12
    }

    init {
        MethodChannel(messenger, "stafett/secrets").setMethodCallHandler { call, result ->
            val name = call.argument<String>("name").orEmpty()
            try {
                when (call.method) {
                    "read" -> result.success(read(name))
                    "write" -> {
                        write(name, call.argument<String>("value").orEmpty())
                        result.success(null)
                    }
                    "delete" -> {
                        file(name).delete()
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            } catch (e: Exception) {
                result.error("secrets", e.javaClass.simpleName, null)
            }
        }
    }

    private fun folder(): File = File(context.noBackupFilesDir, "secrets").apply { mkdirs() }

    /** The file of [name]: its SHA-256, so that a name is never a path. */
    private fun file(name: String): File {
        val digest = MessageDigest.getInstance("SHA-256").digest(name.toByteArray(Charsets.UTF_8))
        return File(folder(), digest.joinToString("") { "%02x".format(it) })
    }

    private fun key(): SecretKey {
        val store = KeyStore.getInstance(STORE).apply { load(null) }
        (store.getKey(KEY_ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, STORE)
        generator.init(
            KeyGenParameterSpec.Builder(KEY_ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build()
        )
        return generator.generateKey()
    }

    private fun write(name: String, value: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, key())
        val sealed = cipher.iv + cipher.doFinal(value.toByteArray(Charsets.UTF_8))
        file(name).writeText(Base64.encodeToString(sealed, Base64.NO_WRAP))
    }

    private fun read(name: String): String? {
        val file = file(name)
        if (!file.exists()) return null
        val sealed = Base64.decode(file.readText(), Base64.NO_WRAP)
        if (sealed.size <= IV_BYTES) return null
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, key(), GCMParameterSpec(128, sealed, 0, IV_BYTES))
        return String(cipher.doFinal(sealed, IV_BYTES, sealed.size - IV_BYTES), Charsets.UTF_8)
    }
}
