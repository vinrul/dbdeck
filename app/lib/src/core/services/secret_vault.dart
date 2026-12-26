import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Sensitive credentials for a single database connection.
/// Always stored in the OS-native encrypted vault (iOS/iPadOS/macOS Keychain,
/// Android Keystore, Windows DPAPI, Linux libsecret) — never in plain prefs.
class ConnectionSecrets {
  const ConnectionSecrets({
    this.dbPassword,
    this.sshPassword,
    this.sshPrivateKeyPem,
    this.sshPassphrase,
  });

  final String? dbPassword;
  final String? sshPassword;
  final String? sshPrivateKeyPem;
  final String? sshPassphrase;

  bool get isEmpty =>
      (dbPassword == null || dbPassword!.isEmpty) &&
      (sshPassword == null || sshPassword!.isEmpty) &&
      (sshPrivateKeyPem == null || sshPrivateKeyPem!.isEmpty) &&
      (sshPassphrase == null || sshPassphrase!.isEmpty);

  bool get hasAnySecret => !isEmpty;

  Map<String, dynamic> toJson() => {
    if (dbPassword != null && dbPassword!.isNotEmpty) 'dbPassword': dbPassword,
    if (sshPassword != null && sshPassword!.isNotEmpty)
      'sshPassword': sshPassword,
    if (sshPrivateKeyPem != null && sshPrivateKeyPem!.isNotEmpty)
      'sshPrivateKeyPem': sshPrivateKeyPem,
    if (sshPassphrase != null && sshPassphrase!.isNotEmpty)
      'sshPassphrase': sshPassphrase,
  };

  factory ConnectionSecrets.fromJson(Map<String, dynamic> json) {
    return ConnectionSecrets(
      dbPassword: json['dbPassword'] as String?,
      sshPassword: json['sshPassword'] as String?,
      sshPrivateKeyPem: json['sshPrivateKeyPem'] as String?,
      sshPassphrase: json['sshPassphrase'] as String?,
    );
  }
}

/// Abstract encrypted secret storage so tests can swap in an in-memory vault.
abstract class SecretVault {
  Future<void> writeSecrets(String connectionId, ConnectionSecrets secrets);

  Future<ConnectionSecrets?> readSecrets(String connectionId);

  Future<void> deleteSecrets(String connectionId);
}

/// Production OS-native secure vault powered by `flutter_secure_storage`:
/// - Android Tablet: Android KeyStore (RSA-OAEP + AES-GCM)
/// - iPadOS / iOS: Apple Keychain (first_unlock_this_device)
/// - macOS Desktop: Data Protection Keychain
/// - Windows Desktop: Win32 DPAPI encrypted store
/// - Linux Desktop: libsecret keyring
class OsKeychainSecretVault implements SecretVault {
  OsKeychainSecretVault({FlutterSecureStorage? storage})
    : _storage =
          storage ??
          const FlutterSecureStorage(
            aOptions: AndroidOptions(),
            iOptions: IOSOptions(
              accountName: 'dbdeck_vault',
              accessibility: KeychainAccessibility.first_unlock_this_device,
            ),
            mOptions: MacOsOptions(
              accountName: 'dbdeck_vault',
              accessibility: KeychainAccessibility.first_unlock_this_device,
              usesDataProtectionKeychain: true,
            ),
            wOptions: WindowsOptions(),
            lOptions: LinuxOptions(),
          );

  final FlutterSecureStorage _storage;

  String _keyFor(String connectionId) {
    // Restrict key chars to safe cross-platform identifier set.
    final safeId = connectionId.replaceAll(RegExp(r'[^a-zA-Z0-9_-]'), '_');
    return 'dbdeck_conn_secret_$safeId';
  }

  @override
  Future<void> writeSecrets(
    String connectionId,
    ConnectionSecrets secrets,
  ) async {
    final key = _keyFor(connectionId);
    if (secrets.isEmpty) {
      await _storage.delete(key: key);
      return;
    }
    await _storage.write(key: key, value: jsonEncode(secrets.toJson()));
  }

  @override
  Future<ConnectionSecrets?> readSecrets(String connectionId) async {
    final raw = await _storage.read(key: _keyFor(connectionId));
    if (raw == null || raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      final parsed = ConnectionSecrets.fromJson(map);
      return parsed.isEmpty ? null : parsed;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> deleteSecrets(String connectionId) async {
    await _storage.delete(key: _keyFor(connectionId));
  }
}

/// In-memory SecretVault for deterministic unit and widget tests.
class InMemorySecretVault implements SecretVault {
  final Map<String, ConnectionSecrets> _data = {};

  @override
  Future<void> writeSecrets(
    String connectionId,
    ConnectionSecrets secrets,
  ) async {
    if (secrets.isEmpty) {
      _data.remove(connectionId);
    } else {
      _data[connectionId] = secrets;
    }
  }

  @override
  Future<ConnectionSecrets?> readSecrets(String connectionId) async {
    return _data[connectionId];
  }

  @override
  Future<void> deleteSecrets(String connectionId) async {
    _data.remove(connectionId);
  }
}
