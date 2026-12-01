import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:seznam/data/repository.dart';
import 'package:seznam/models/person.dart';
import 'package:seznam/vault/vault_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:uuid/uuid.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('cleanup removes triplicate chip codes', () async {
    final tmp = await Directory.systemTemp.createTemp('seznam_dedupe_');
    VaultStore.tempDirectoryOverride = () => tmp;
    addTearDown(() async {
      VaultStore.tempDirectoryOverride = null;
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });

    final store = VaultStore();
    await store.createVault(directory: tmp.path, password: 'test-password-123456');
    final repo = Repository(store);
    const uuid = Uuid();
    final person = Person(id: uuid.v4(), name: 'Test User');
    await repo.upsertPerson(person);

    // Bypass dedupe insert check by writing duplicates directly
    for (var i = 0; i < 3; i++) {
      await store.db.insert('access_codes', {
        'id': uuid.v4(),
        'person_id': person.id,
        'type': i == 0 ? 'chip' : (i == 1 ? 'pin' : 'card'),
        'value': '1410-00-1802-3969',
      });
    }

    final before = await store.db.query('access_codes', where: 'person_id = ?', whereArgs: [person.id]);
    expect(before.length, 3);

    final cleaned = await repo.cleanupDuplicates();
    expect(cleaned.codes, 2);

    final after = await store.db.query('access_codes', where: 'person_id = ?', whereArgs: [person.id]);
    expect(after.length, 1);

    // addAccessCode should no-op
    final again = await repo.addAccessCode(AccessCode(
      id: uuid.v4(),
      personId: person.id,
      type: 'chip',
      value: '1410-00-1802-3969',
    ));
    expect(again, isNull);
    await store.lock();
  });
}
