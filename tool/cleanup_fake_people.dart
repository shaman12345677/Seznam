import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:seznam/data/repository.dart';
import 'package:seznam/models/device.dart';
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

  test('cleanup fake people', () async {
    final password = Platform.environment['SEZNAM_PASSWORD']!;
    final vaultPath = Platform.environment['SEZNAM_VAULT']!;
    final tmp = await Directory.systemTemp.createTemp('seznam_fix_');
    VaultStore.tempDirectoryOverride = () => tmp;

    final store = VaultStore();
    await store.unlock(vaultPath: vaultPath, password: password);
    final repo = Repository(store);

    const fakeNames = {
      'budova 2',
      'dveře 8',
      'dvere 8',
      'o2 smartbox',
      'routery',
      'synology',
    };

    final people = (await store.db.query('persons'))
        .map(Person.fromMap)
        .toList();
    final toDelete = people
        .where((p) => fakeNames.contains(p.name.trim().toLowerCase()))
        .toList();

    print('Ke smazání: ${toDelete.map((p) => p.name).join(", ")}');

    // If O2 Smartbox was only a fake person, recreate as device
    final hadO2 = toDelete.any((p) => p.name.toLowerCase() == 'o2 smartbox');
    final devices = (await store.db.query('devices')).map(Device.fromMap);
    final hasO2Device = devices.any(
      (d) => d.name.toLowerCase().replaceAll(' ', '') == 'o2smartbox',
    );

    for (final p in toDelete) {
      await repo.deletePerson(p.id);
      print('Smazáno: ${p.name}');
    }

    if (hadO2 && !hasO2Device) {
      await repo.upsertDevice(Device(
        id: const Uuid().v4(),
        name: 'O2 Smartbox',
        type: 'router',
        ip: '192.168.1.1',
        site: 'školka',
      ));
      print('Přidáno zařízení: O2 Smartbox (192.168.1.1)');
    }

    final left = (await store.db.query('persons')).map(Person.fromMap).toList();
    final stillFake = left
        .where((p) => fakeNames.contains(p.name.trim().toLowerCase()))
        .toList();
    print('Zbývá osob: ${left.length}, falešných: ${stillFake.length}');
    expect(stillFake, isEmpty);

    await store.persist();
    await store.lock();
    await tmp.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 3)));
}
