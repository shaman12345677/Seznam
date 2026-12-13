import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:seznam/data/repository.dart';
import 'package:seznam/import/importers.dart';
import 'package:seznam/vault/vault_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('create vault, import admin xlsx, search person', () async {
    final tmp = await Directory.systemTemp.createTemp('seznam_test_');
    VaultStore.tempDirectoryOverride = () => tmp;
    addTearDown(() async {
      VaultStore.tempDirectoryOverride = null;
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    final store = VaultStore();
    await store.createVault(
      directory: tmp.path,
      password: 'test-password-123456',
    );
    final repo = Repository(store);
    final importers = Importers(repo);

    // Volitelný lokální fixture přes env (necommitujte absolutní cesty).
    final fixture = Platform.environment['SEZNAM_FIXTURE_ADMIN_XLSX'];
    if (fixture == null || fixture.isEmpty) {
      await store.lock();
      return;
    }
    final source = File(fixture);
    if (!await source.exists()) {
      await store.lock();
      return;
    }

    await repo.runBatch(() async {
      await importers.importAdminPcXlsx(source.path);
    });

    final hits = await repo.search('Weihsová', SearchScope.people);
    expect(hits, isNotEmpty);
    expect(hits.first.title, contains('Weihsová'));

    final vaultFile = File(p.join(tmp.path, vaultFileName));
    expect(await vaultFile.exists(), isTrue);

    await store.lock();
  }, timeout: const Timeout(Duration(minutes: 2)));
}
