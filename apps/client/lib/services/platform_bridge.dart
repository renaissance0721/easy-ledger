import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/services.dart';

/// Native OS bridge for Windows (Win32 DPAPI + GetOpenFileNameW/GetSaveFileNameW)
/// and Android (AndroidKeyStore AES-256-GCM + Storage Access Framework).
///
/// Keeps zero third-party native plugin symlink dependencies so Windows builds
/// cleanly even with Developer Mode disabled.
class PlatformBridge {
  PlatformBridge._();

  static const MethodChannel _channel =
      MethodChannel('com.easyledger/platform');

  static const String webdavCredentialStorageKey = 'webdav_credential_key_v1';

  /// Generates a 256-bit cryptographically random device credential key.
  static String generateCredentialKey() {
    final rng = Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    return base64UrlEncode(bytes);
  }

  /// Returns whether OS-backed secure storage is available on this runtime.
  static Future<bool> isSecureStorageAvailable() async {
    try {
      final ok = await _channel.invokeMethod<bool>('isSecureStorageAvailable');
      return ok == true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Reads a secret string from OS secure storage (returns null if missing/unavailable).
  static Future<String?> secureRead(String key) async {
    try {
      return await _channel.invokeMethod<String>('secureRead', {'key': key});
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Writes a secret string into OS secure storage.
  static Future<bool> secureWrite(String key, String value) async {
    try {
      final ok = await _channel.invokeMethod<bool>('secureWrite', {
        'key': key,
        'value': value,
      });
      return ok == true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }

  /// Deletes a secret string from OS secure storage.
  static Future<void> secureDelete(String key) async {
    try {
      await _channel.invokeMethod<void>('secureDelete', {'key': key});
    } catch (_) {}
  }

  /// Reads or creates the persistent device credential key for WebDAV password encryption.
  static Future<String?> getOrCreateWebdavCredentialKey() async {
    final existing = await secureRead(webdavCredentialStorageKey);
    if (existing != null && existing.isNotEmpty) return existing;
    final created = generateCredentialKey();
    final saved = await secureWrite(webdavCredentialStorageKey, created);
    return saved ? created : null;
  }

  /// Opens native OS file picker and returns a readable local filesystem path.
  /// On Android, the chosen SAF document is copied to app cache so SDK receives a real path.
  static Future<String?> pickOpenFile({
    required List<String> extensions,
    String title = '选择文件',
  }) async {
    try {
      return await _channel.invokeMethod<String>('pickOpenFile', {
        'extensions': extensions,
        'title': title,
      });
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// Opens native Save dialog on Windows (returns chosen path).
  /// On Android returns null (use [exportFileToUser] after writing to app private directory).
  static Future<String?> pickSaveFile({
    required String suggestedName,
    required String extension,
    String title = '保存文件',
  }) async {
    if (!Platform.isWindows) return null;
    try {
      return await _channel.invokeMethod<String>('pickSaveFile', {
        'suggestedName': suggestedName,
        'extension': extension,
        'title': title,
      });
    } on MissingPluginException {
      return null;
    } catch (_) {
      return null;
    }
  }

  /// On Android, launches ACTION_CREATE_DOCUMENT and copies [sourcePath] to user's chosen URI.
  /// Returns true if user saved the copy.
  static Future<bool> exportFileToUser({
    required String sourcePath,
    required String suggestedName,
    required String mimeType,
  }) async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('exportFileToUser', {
        'sourcePath': sourcePath,
        'suggestedName': suggestedName,
        'mimeType': mimeType,
      });
      return ok == true;
    } on MissingPluginException {
      return false;
    } catch (_) {
      return false;
    }
  }
}
