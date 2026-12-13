import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

const _biometricEnabledKey = 'biometric_unlock_enabled';
const _biometricVaultPathKey = 'biometric_vault_path';
const _passwordStorageKey = 'seznam_vault_password';

/// Face ID / Touch ID / Windows Hello — password in platform Keychain.
class BiometricUnlock {
  BiometricUnlock({
    LocalAuthentication? auth,
    FlutterSecureStorage? storage,
  })  : _auth = auth ?? LocalAuthentication(),
        _storage = storage ?? _defaultStorage();

  final LocalAuthentication _auth;
  final FlutterSecureStorage _storage;

  static FlutterSecureStorage _defaultStorage() {
    // iOS/macOS: heslo jen na tomto zařízení, po prvním unlocku.
    // usesDataProtectionKeychain: false — dřívější true + strict accessibility
    // způsobovalo prázdné čtení po úspěšném Touch ID.
    return const FlutterSecureStorage(
      iOptions: IOSOptions(
        accessibility: KeychainAccessibility.first_unlock_this_device,
        synchronizable: false,
      ),
      mOptions: MacOsOptions(
        usesDataProtectionKeychain: false,
        accessibility: KeychainAccessibility.first_unlock_this_device,
        synchronizable: false,
      ),
    );
  }

  Future<bool> get isSupported async {
    try {
      if (!Platform.isMacOS &&
          !Platform.isWindows &&
          !Platform.isIOS &&
          !Platform.isAndroid) {
        return false;
      }
      return await _auth.isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  Future<bool> get canCheckBiometrics async {
    try {
      return await _auth.canCheckBiometrics;
    } catch (_) {
      return false;
    }
  }

  Future<String> get label async {
    try {
      final types = await _auth.getAvailableBiometrics();
      if (Platform.isIOS || Platform.isMacOS) {
        if (types.contains(BiometricType.face)) return 'Face ID';
        if (types.contains(BiometricType.fingerprint) ||
            types.contains(BiometricType.strong) ||
            types.contains(BiometricType.weak)) {
          return 'Touch ID';
        }
        if (Platform.isIOS) return 'Face ID';
        return 'Touch ID';
      }
      if (Platform.isWindows) return 'Windows Hello';
      if (Platform.isAndroid) {
        if (types.contains(BiometricType.face)) return 'Obličej';
        return 'Otisk prstu';
      }
    } catch (_) {}
    return 'Biometrie';
  }

  Future<bool> isEnabled() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getBool(_biometricEnabledKey) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<String?> enabledVaultPath() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_biometricVaultPathKey);
    } catch (_) {
      return null;
    }
  }

  bool _sameVaultPath(String? a, String? b) {
    if (a == null || b == null) return true;
    return p.normalize(a) == p.normalize(b);
  }

  Future<bool> authenticate({required String reason}) async {
    try {
      // Na Apple platformách preferuj čistou biometrii (bez PIN fallbacku).
      // Windows Hello často vyžaduje možnost device credential.
      final biometricOnly = Platform.isIOS || Platform.isMacOS;
      return await _auth.authenticate(
        localizedReason: reason,
        biometricOnly: biometricOnly,
      );
    } catch (_) {
      return false;
    }
  }

  /// Stores vault password after successful password unlock / settings enable.
  Future<void> enable({
    required String vaultPath,
    required String password,
  }) async {
    final label = await this.label;
    final ok = await authenticate(
      reason: 'Potvrďte zapnutí odemčení přes $label',
    );
    if (!ok) {
      throw BiometricException('$label nebyla potvrzena.');
    }
    await _storage.write(key: _passwordStorageKey, value: password);
    final stored = await _storage.read(key: _passwordStorageKey);
    if (stored == null || stored != password) {
      throw const BiometricException(
        'Heslo se nepodařilo uložit do Keychainu. Zkuste to znovu.',
      );
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_biometricEnabledKey, true);
    await prefs.setString(_biometricVaultPathKey, vaultPath);
  }

  Future<void> disable() async {
    await _storage.delete(key: _passwordStorageKey);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_biometricEnabledKey, false);
      await prefs.remove(_biometricVaultPathKey);
    } catch (_) {}
  }

  /// Returns password after biometric success, or null if cancelled / disabled.
  Future<String?> unlockPassword({String? expectedVaultPath}) async {
    if (!await isEnabled()) return null;
    final savedPath = await enabledVaultPath();
    if (!_sameVaultPath(expectedVaultPath, savedPath)) {
      return null;
    }
    final label = await this.label;
    final ok = await authenticate(
      reason: 'Odemkněte Seznam přes $label',
    );
    if (!ok) return null;
    final password = await _storage.read(key: _passwordStorageKey);
    if (password == null || password.isEmpty) {
      // Flag was on but Keychain entry is missing — clear broken state.
      await disable();
      throw const BiometricException(
        'V Keychainu není uložené heslo. Přihlaste se heslem a biometrii znovu zapněte.',
      );
    }
    return password;
  }

  /// Keep stored password in sync after password change.
  Future<void> updateStoredPassword(String password) async {
    if (!await isEnabled()) return;
    await _storage.write(key: _passwordStorageKey, value: password);
  }
}

class BiometricException implements Exception {
  const BiometricException(this.message);
  final String message;

  @override
  String toString() => message;
}
