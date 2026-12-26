import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../../features/workspace/models/workspace_models.dart';
import 'secret_vault.dart';

/// Persists connection profiles cleanly using defense-in-depth:
/// - Non-secret connection settings -> SharedPreferences
/// - Sensitive credentials (DB password, SSH password, SSH private key PEM,
///   SSH passphrase) -> OS-native SecretVault (Keychain / Keystore / DPAPI / libsecret)
class ConnectionStore {
  ConnectionStore({SecretVault? secretVault})
    : _vault = secretVault ?? OsKeychainSecretVault();

  static const _profilesKey = 'dbdeck.saved_connections.v1';
  static const _themeModeKey = 'dbdeck.theme_mode.v1';
  static const _defaultPageSizeKey = 'dbdeck.default_page_size.v1';
  static const _tablePageSizesKey = 'dbdeck.table_page_sizes.v1';
  static const _savedQueriesKey = 'dbdeck.saved_queries.v1';

  final SecretVault _vault;

  /// Loads all saved profiles and hydrates their encrypted secrets from the OS vault
  /// so users can reconnect or edit without re-entering passwords or SSH keys.
  Future<List<ConnectionProfile>> loadProfiles() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_profilesKey);
    if (raw == null || raw.isEmpty) return [];

    try {
      final list = jsonDecode(raw) as List<dynamic>;
      final metadataProfiles =
          list
              .whereType<Map<String, dynamic>>()
              .map(ConnectionProfile.fromJson)
              .toList();

      final hydrated = <ConnectionProfile>[];
      for (final profile in metadataProfiles) {
        final secrets = await _safeReadSecrets(profile.id);
        if (secrets == null) {
          hydrated.add(profile);
        } else {
          hydrated.add(_mergeSecrets(profile, secrets));
        }
      }
      return hydrated;
    } catch (_) {
      return [];
    }
  }

  /// Persists the full profile list's non-secret metadata AND writes the target
  /// profile's secrets into the OS Keychain / Keystore.
  Future<void> saveProfileWithSecrets(
    ConnectionProfile profile,
    List<ConnectionProfile> allProfiles,
  ) async {
    await _saveMetadataOnly(allProfiles);
    await _vault.writeSecrets(profile.id, _extractSecrets(profile));
  }

  /// Removes the profile from metadata storage and purges its credentials
  /// from the OS Keychain / Keystore.
  Future<void> deleteProfileWithSecrets(
    String connectionId,
    List<ConnectionProfile> remainingProfiles,
  ) async {
    await _saveMetadataOnly(remainingProfiles);
    await _vault.deleteSecrets(connectionId);
  }

  Future<String?> loadThemeMode() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_themeModeKey);
  }

  Future<void> saveThemeMode(String mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_themeModeKey, mode);
  }

  Future<int> loadDefaultPageSize() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getInt(_defaultPageSizeKey) ?? 100;
  }

  Future<void> saveDefaultPageSize(int pageSize) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_defaultPageSizeKey, pageSize);
  }

  Future<Map<String, int>> loadTablePageSizes() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_tablePageSizesKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      return decoded.map((k, v) => MapEntry(k, (v as num).toInt()));
    } catch (_) {
      return {};
    }
  }

  Future<void> saveTablePageSize(String tableKey, int pageSize) async {
    final current = await loadTablePageSizes();
    current[tableKey] = pageSize;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_tablePageSizesKey, jsonEncode(current));
  }

  Future<List<SavedQueryModel>> loadSavedQueries() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_savedQueriesKey);
    if (raw == null || raw.isEmpty) return [];
    try {
      final list = jsonDecode(raw) as List<dynamic>;
      return list
          .whereType<Map<String, dynamic>>()
          .map(SavedQueryModel.fromJson)
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<void> saveSavedQueries(List<SavedQueryModel> queries) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      _savedQueriesKey,
      jsonEncode(queries.map((q) => q.toJson()).toList()),
    );
  }

  Future<void> _saveMetadataOnly(List<ConnectionProfile> profiles) async {
    final prefs = await SharedPreferences.getInstance();
    final encoded = jsonEncode(
      profiles.map((p) => p.toSafeMetadataJson()).toList(),
    );
    await prefs.setString(_profilesKey, encoded);
  }

  Future<ConnectionSecrets?> _safeReadSecrets(String connectionId) async {
    try {
      return await _vault.readSecrets(connectionId);
    } catch (_) {
      return null;
    }
  }

  ConnectionSecrets _extractSecrets(ConnectionProfile profile) {
    return ConnectionSecrets(
      dbPassword: profile.password,
      sshPassword: profile.sshTunnel?.password,
      sshPrivateKeyPem: profile.sshTunnel?.privateKeyPem,
      sshPassphrase: profile.sshTunnel?.passphrase,
    );
  }

  ConnectionProfile _mergeSecrets(
    ConnectionProfile profile,
    ConnectionSecrets secrets,
  ) {
    final mergedSsh = profile.sshTunnel?.copyWith(
      password: secrets.sshPassword,
      privateKeyPem: secrets.sshPrivateKeyPem,
      passphrase: secrets.sshPassphrase,
    );
    return profile.copyWith(
      password: secrets.dbPassword,
      sshTunnel: mergedSsh,
    );
  }
}
