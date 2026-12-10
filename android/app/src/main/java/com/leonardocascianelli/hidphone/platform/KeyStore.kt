package com.leonardocascianelli.hidphone.platform

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.leonardocascianelli.hidphone.agentkit.ModelRole
import java.security.GeneralSecurityException
import java.security.KeyStore as JavaKeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/**
 * The model keys, the Keychain's job on iOS (AGENTS.md rule 16). One AES-GCM key in the Android Keystore, which never
 * leaves it, encrypts each role's key into app-private preferences as `IV:ciphertext` in Base64. Backups are off for
 * the app, and a Keystore key does not move to another phone anyway, so a key stays on this phone.
 *
 * Nothing here logs a key or puts one into an error text.
 */
class KeyStore(context: Context) {
    private val prefs = context.getSharedPreferences("model_keys", Context.MODE_PRIVATE)

    /** The stored key; empty when there is none or it does not decrypt. */
    fun key(role: ModelRole): String {
        val stored = prefs.getString(role.wire, null) ?: return ""
        return try {
            val (iv, data) = stored.split(":").map { Base64.decode(it, Base64.NO_WRAP) }
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.DECRYPT_MODE, secret(), GCMParameterSpec(TAG_BITS, iv))
            cipher.doFinal(data).decodeToString()
        } catch (_: GeneralSecurityException) {
            ""
        } catch (_: IllegalArgumentException) {
            ""
        } catch (_: IndexOutOfBoundsException) {
            ""
        }
    }

    /** Stores [key], or deletes the role's entry for an empty key. False when the Keystore or the write refuses. */
    fun set(role: ModelRole, key: String): Boolean {
        if (key.isEmpty()) return prefs.edit().remove(role.wire).commit()
        return try {
            val cipher = Cipher.getInstance(TRANSFORMATION)
            cipher.init(Cipher.ENCRYPT_MODE, secret())
            val data = cipher.doFinal(key.encodeToByteArray())
            val stored = Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + ":" +
                Base64.encodeToString(data, Base64.NO_WRAP)
            prefs.edit().putString(role.wire, stored).commit()
        } catch (_: GeneralSecurityException) {
            false
        } catch (_: IllegalStateException) {
            false
        }
    }

    /** The Keystore's key, created at the first use. */
    private fun secret(): SecretKey {
        val store = JavaKeyStore.getInstance(PROVIDER).apply { load(null) }
        (store.getKey(ALIAS, null) as? SecretKey)?.let { return it }
        val generator = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, PROVIDER)
        generator.init(
            KeyGenParameterSpec.Builder(ALIAS, KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
                .setKeySize(256)
                .build(),
        )
        return generator.generateKey()
    }

    private companion object {
        const val PROVIDER = "AndroidKeyStore"
        const val ALIAS = "model-keys"
        const val TRANSFORMATION = "AES/GCM/NoPadding"
        const val TAG_BITS = 128
    }
}
