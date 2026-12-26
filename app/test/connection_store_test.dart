import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:dbdeck/src/core/services/connection_store.dart';
import 'package:dbdeck/src/core/services/secret_vault.dart';
import 'package:dbdeck/src/features/workspace/models/workspace_models.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test(
    'ConnectionStore separates secrets into SecretVault and hydrates full profile on reload',
    () async {
      final vault = InMemorySecretVault();
      final store = ConnectionStore(secretVault: vault);

      const profile = ConnectionProfile(
        id: 'prod_pg_1',
        name: 'Prod Analytics PG',
        engine: DbEngineKind.postgres,
        environment: DbEnvironmentTag.production,
        host: '10.0.1.20',
        port: 5432,
        database: 'analytics',
        username: 'analyst',
        password: 'super-secret-db-password',
        sslMode: DbSslMode.require,
        accessMode: DbAccessMode.readWrite,
        sshTunnel: SshTunnelProfile(
          host: 'bastion.example.com',
          port: 2222,
          username: 'ubuntu',
          usePrivateKey: true,
          privateKeyPem: '-----BEGIN OPENSSH PRIVATE KEY-----\nSECRET_KEY_BODY',
          privateKeyFileName: 'prod_bastion.pem',
          passphrase: 'key-passphrase-123',
          expectedHostFingerprint: 'SHA256:abcdef123456',
          keepaliveSecs: 30,
        ),
      );

      await store.saveProfileWithSecrets(profile, const [profile]);

      // Verify plaintext SharedPreferences NEVER stores secrets.
      final prefs = await SharedPreferences.getInstance();
      final rawPrefs = prefs.getString('dbdeck.saved_connections.v1') ?? '';
      expect(rawPrefs, contains('Prod Analytics PG'));
      expect(rawPrefs, contains('prod_bastion.pem'));
      expect(rawPrefs, isNot(contains('super-secret-db-password')));
      expect(rawPrefs, isNot(contains('SECRET_KEY_BODY')));
      expect(rawPrefs, isNot(contains('key-passphrase-123')));

      // Simulate app restart with a fresh ConnectionStore backed by the same OS vault.
      final freshStore = ConnectionStore(secretVault: vault);
      final reloaded = await freshStore.loadProfiles();
      expect(reloaded, hasLength(1));

      final p = reloaded.first;
      expect(p.id, 'prod_pg_1');
      expect(p.name, 'Prod Analytics PG');
      expect(p.engine, DbEngineKind.postgres);
      expect(p.environment, DbEnvironmentTag.production);
      expect(p.host, '10.0.1.20');
      expect(p.port, 5432);
      expect(p.database, 'analytics');
      expect(p.username, 'analyst');
      expect(p.password, 'super-secret-db-password');
      expect(p.accessMode, DbAccessMode.readWrite);
      expect(p.hasStoredCredentials, isTrue);

      expect(p.sshTunnel, isNotNull);
      expect(p.sshTunnel!.host, 'bastion.example.com');
      expect(p.sshTunnel!.port, 2222);
      expect(p.sshTunnel!.username, 'ubuntu');
      expect(p.sshTunnel!.usePrivateKey, isTrue);
      expect(p.sshTunnel!.privateKeyFileName, 'prod_bastion.pem');
      expect(
        p.sshTunnel!.privateKeyPem,
        '-----BEGIN OPENSSH PRIVATE KEY-----\nSECRET_KEY_BODY',
      );
      expect(p.sshTunnel!.passphrase, 'key-passphrase-123');
      expect(p.sshTunnel!.expectedHostFingerprint, 'SHA256:abcdef123456');

      // Delete must purge both metadata and OS vault entry.
      await freshStore.deleteProfileWithSecrets(profile.id, const []);
      expect(await freshStore.loadProfiles(), isEmpty);
      expect(await vault.readSecrets(profile.id), isNull);
    },
  );
}
