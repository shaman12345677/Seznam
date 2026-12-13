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

  test('číslovací plán imports devices not people (NFD filename)', () async {
    final fixture = Platform.environment['SEZNAM_FIXTURE_NUMBERING_XLSX'];
    if (fixture == null || fixture.isEmpty) return;
    final source = File(fixture);
    if (!await source.exists()) return;

    final tmp = await Directory.systemTemp.createTemp('seznam_plan_');
    VaultStore.tempDirectoryOverride = () => tmp;
    addTearDown(() async {
      VaultStore.tempDirectoryOverride = null;
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    // Simulate macOS NFD filename
    final nfdName = 'číslovací_plán.xlsx'; // decomposed
    final nfdPath = p.join(tmp.path, nfdName);
    await source.copy(nfdPath);

    final store = VaultStore();
    await store.createVault(directory: tmp.path, password: 'test-password-123456');
    final repo = Repository(store);
    final importers = Importers(repo);

    late ImportResult result;
    await repo.runBatch(() async {
      result = await importers.importFile(nfdPath);
    });

    expect(result.devicesAdded, greaterThan(20),
        reason: 'Should import many devices/PCs, got: ${result.summary}');
    expect(result.personsAdded, 0,
        reason: 'Numbering plan must not create persons');

    final pcs = await repo.search('Pc-', SearchScope.devices);
    expect(pcs.length, greaterThan(5), reason: 'Expected PC-* devices');

    await store.lock();
  }, timeout: const Timeout(Duration(minutes: 3)));
}
