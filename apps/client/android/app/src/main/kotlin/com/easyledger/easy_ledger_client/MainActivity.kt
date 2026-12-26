package com.easyledger.easy_ledger_client

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.easyledger/platform"
        private const val KEYSTORE_PROVIDER = "AndroidKeyStore"
        private const val KEY_ALIAS = "easy_ledger_secure_aes_key"
        private const val PREFS_NAME = "easy_ledger_secure_prefs"
        private const val REQ_OPEN_FILE = 4101
        private const val REQ_CREATE_FILE = 4102
    }

    private var pendingResult: MethodChannel.Result? = null
    private var pendingExportSourcePath: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "isSecureStorageAvailable" -> result.success(true)
                    "secureRead" -> {
                        val key = call.argument<String>("key") ?: ""
                        result.success(secureRead(key))
                    }
                    "secureWrite" -> {
                        val key = call.argument<String>("key") ?: ""
                        val value = call.argument<String>("value") ?: ""
                        result.success(secureWrite(key, value))
                    }
                    "secureDelete" -> {
                        val key = call.argument<String>("key") ?: ""
                        secureDelete(key)
                        result.success(null)
                    }
                    "pickOpenFile" -> {
                        if (pendingResult != null) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        pendingResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        startActivityForResult(intent, REQ_OPEN_FILE)
                    }
                    "exportFileToUser" -> {
                        if (pendingResult != null) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val sourcePath = call.argument<String>("sourcePath") ?: ""
                        val suggestedName = call.argument<String>("suggestedName") ?: "export.bin"
                        val mimeType = call.argument<String>("mimeType") ?: "application/octet-stream"
                        pendingResult = result
                        pendingExportSourcePath = sourcePath
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = mimeType
                            putExtra(Intent.EXTRA_TITLE, suggestedName)
                        }
                        startActivityForResult(intent, REQ_CREATE_FILE)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        val callback = pendingResult ?: return
        pendingResult = null
        val uri: Uri? = data?.data
        if (requestCode == REQ_OPEN_FILE) {
            if (resultCode != Activity.RESULT_OK || uri == null) {
                callback.success(null)
                return
            }
            try {
                val copied = copyUriToCache(uri)
                callback.success(copied.absolutePath)
            } catch (_: Exception) {
                callback.success(null)
            }
        } else if (requestCode == REQ_CREATE_FILE) {
            val srcPath = pendingExportSourcePath
            pendingExportSourcePath = null
            if (resultCode != Activity.RESULT_OK || uri == null || srcPath.isNullOrEmpty()) {
                callback.success(false)
                return
            }
            try {
                val srcFile = File(srcPath)
                contentResolver.openOutputStream(uri)?.use { out ->
                    srcFile.inputStream().use { inp -> inp.copyTo(out) }
                }
                callback.success(true)
            } catch (_: Exception) {
                callback.success(false)
            }
        }
    }

    private fun copyUriToCache(uri: Uri): File {
        var displayName = "picked_${System.currentTimeMillis()}"
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)
            ?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (idx >= 0) {
                        val raw = cursor.getString(idx)
                        if (!raw.isNullOrBlank()) {
                            displayName = raw.replace(Regex("[\\\\/:*?\"<>|]"), "_")
                        }
                    }
                }
            }
        val dir = File(cacheDir, "picked").apply { mkdirs() }
        val outFile = File(dir, "${System.currentTimeMillis()}_$displayName")
        contentResolver.openInputStream(uri)?.use { inp ->
            outFile.outputStream().use { out -> inp.copyTo(out) }
        }
        return outFile
    }

    private fun getOrCreateKey(): SecretKey {
        val ks = KeyStore.getInstance(KEYSTORE_PROVIDER).apply { load(null) }
        val existing = ks.getEntry(KEY_ALIAS, null) as? KeyStore.SecretKeyEntry
        if (existing != null) return existing.secretKey
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, KEYSTORE_PROVIDER)
        val spec = KeyGenParameterSpec.Builder(
            KEY_ALIAS,
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT
        )
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE)
            .setKeySize(256)
            .build()
        gen.init(spec)
        return gen.generateKey()
    }

    private fun secureWrite(key: String, value: String): Boolean {
        return try {
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.ENCRYPT_MODE, getOrCreateKey())
            val iv = cipher.iv
            val ciphertext = cipher.doFinal(value.toByteArray(Charsets.UTF_8))
            val combined = ByteArray(iv.size + ciphertext.size)
            System.arraycopy(iv, 0, combined, 0, iv.size)
            System.arraycopy(ciphertext, 0, combined, iv.size, ciphertext.size)
            val encoded = Base64.encodeToString(combined, Base64.NO_WRAP)
            getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString(key, encoded)
                .apply()
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun secureRead(key: String): String? {
        return try {
            val encoded = getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
                .getString(key, null) ?: return null
            val combined = Base64.decode(encoded, Base64.NO_WRAP)
            if (combined.size <= 12) return null
            val iv = combined.copyOfRange(0, 12)
            val ciphertext = combined.copyOfRange(12, combined.size)
            val cipher = Cipher.getInstance("AES/GCM/NoPadding")
            cipher.init(Cipher.DECRYPT_MODE, getOrCreateKey(), GCMParameterSpec(128, iv))
            String(cipher.doFinal(ciphertext), Charsets.UTF_8)
        } catch (_: Exception) {
            null
        }
    }

    private fun secureDelete(key: String) {
        getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .remove(key)
            .apply()
    }
}
