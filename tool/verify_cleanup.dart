import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:seznam/models/person.dart';
import 'package:seznam/vault/vault_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });
  test('verify', () async {
    final tmp = await Directory.systemTemp.createTemp('v');
    VaultStore.tempDirectoryOverride = () => tmp;
    final store = VaultStore();
    await store.unlock(
      vaultPath: Platform.environment['SEZNAM_VAULT']!,
      password: Platform.environment['SEZNAM_PASSWORD']!,
    );
    final people = (await store.db.query('persons')).map(Person.fromMap).toList();
    final names = people.map((p) => p.name).toList()..sort();
    print('persons=${people.length}');
    print(names.join(', '));
    final fake = names.where((n) =>
        ['Synology','Budova 2','Dveře 8','Routery','O2 Smartbox']
            .map((e) => e.toLowerCase())
            .contains(n.toLowerCase()));
    print('fake left: ${fake.toList()}');
    expect(fake, isEmpty);
    expect(people.length, 40);
    final o2 = await store.db.query('devices', where: 'lower(name) = ?', whereArgs: ['o2 smartbox']);
    print('O2 device rows: ${o2.length}');
    await store.lock();
    await tmp.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 2)));
}
