import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:seznam/data/repository.dart';
import 'package:seznam/models/device.dart';
import 'package:seznam/vault/vault_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('pc9 finds Pc-9', () async {
    final tmp = await Directory.systemTemp.createTemp('seznam_search_');
    VaultStore.tempDirectoryOverride = () => tmp;
    addTearDown(() async {
      VaultStore.tempDirectoryOverride = null;
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });
    final store = VaultStore();
    await store.createVault(directory: tmp.path, password: 'test-password-123456');
    final repo = Repository(store);
    await repo.upsertDevice(Device(
      id: const Uuid().v4(),
      name: 'Pc-9',
      type: 'pc',
      ip: '192.168.1.50',
    ));
    final hits = await repo.search('pc9', SearchScope.devices);
    expect(hits.any((h) => h.title == 'Pc-9'), isTrue);
    final hits2 = await repo.search('PC 9', SearchScope.devices);
    expect(hits2.any((h) => h.title == 'Pc-9'), isTrue);
    await store.lock();
  });
}
