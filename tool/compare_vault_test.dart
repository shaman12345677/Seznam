import 'dart:io';

import 'package:excel/excel.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:seznam/data/repository.dart';
import 'package:seznam/models/device.dart';
import 'package:seznam/models/person.dart';
import 'package:seznam/vault/vault_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

String fold(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  test('compare vault vs sources', () async {
    final password = Platform.environment['SEZNAM_PASSWORD'] ?? '';
    expect(password, isNotEmpty);

    final tmp = await Directory.systemTemp.createTemp('seznam_cmp_');
    VaultStore.tempDirectoryOverride = () => tmp;

    const vaultPath = '/tmp/seznam_src/seznam.vault';
    final store = VaultStore();
    await store.unlock(vaultPath: vaultPath, password: password);
    final db = store.db;

    final persons = (await db.query('persons')).map(Person.fromMap).toList();
    final devices = (await db.query('devices')).map(Device.fromMap).toList();
    final codes = await db.query('access_codes');
    final creds = await db.query('credentials');
    final licenses = await db.query('licenses');
    final links = await db.query('person_devices');

    print('=== VAULT ===');
    print('persons: ${persons.length}');
    print('devices: ${devices.length}');
    print('access_codes: ${codes.length}');
    print('credentials: ${creds.length}');
    print('licenses: ${licenses.length}');
    print('person_device links: ${links.length}');

    final personByName = {
      for (final p in persons) p.name.trim().toLowerCase(): p,
    };
    final deviceByCompact = <String, List<Device>>{};
    for (final d in devices) {
      deviceByCompact.putIfAbsent(fold(d.name), () => []).add(d);
    }
    final deviceByIp = {
      for (final d in devices)
        if (d.ip != null && d.ip!.isNotEmpty) d.ip!: d,
    };

    // --- kody cipu ---
    final cipuPath = '/tmp/seznam_src/cipu.txt';
    final text = File(cipuPath).readAsStringSync();
    final lines = text.split(RegExp(r'\r?\n'));
    String? pending;
    final chipPairs = <String, String>{};
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) {
        pending = null;
        continue;
      }
      final isChip = RegExp(r'^\d{4}-\d{2}-\d{4}-\d{4}$').hasMatch(line) ||
          RegExp(r'^\d{10,}$').hasMatch(line);
      if (isChip && pending != null) {
        chipPairs[pending] = line;
        pending = null;
      } else if (!RegExp(r'^\d').hasMatch(line)) {
        pending = line;
      }
    }
    // leading samekt block
    final nonEmpty =
        lines.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (nonEmpty.length >= 3 &&
        RegExp(r'^\d').hasMatch(nonEmpty[0]) &&
        RegExp(r'^\d').hasMatch(nonEmpty[1]) &&
        !RegExp(r'^\d').hasMatch(nonEmpty[2])) {
      chipPairs.putIfAbsent(nonEmpty[2], () => nonEmpty[0]);
    }

    print('\n=== KODY CIPU ===');
    print('páry jméno+čip: ${chipPairs.length}');
    var chipOk = 0;
    final chipMissing = <String>[];
    final peopleMissing = <String>[];
    for (final e in chipPairs.entries) {
      final person = personByName[e.key.toLowerCase()];
      if (person == null) {
        peopleMissing.add(e.key);
        continue;
      }
      final has = codes.any((c) =>
          c['person_id'] == person.id && c['value']?.toString() == e.value);
      if (has) {
        chipOk++;
      } else {
        chipMissing.add('${e.key} → ${e.value}');
      }
    }
    print('osoby z čipů ve vaultu: ${chipPairs.length - peopleMissing.length}/${chipPairs.length}');
    if (peopleMissing.isNotEmpty) {
      print('chybí osoby: ${peopleMissing.join(", ")}');
    }
    print('čipy OK: $chipOk');
    if (chipMissing.isNotEmpty) {
      print('chybí čipy: ${chipMissing.join("; ")}');
    }

    // --- numbering plan ---
    final planBytes = File('/tmp/seznam_src/plan.xlsx').readAsBytesSync();
    final planExcel = Excel.decodeBytes(planBytes);
    final planNames = <String>{};
    final planIps = <String, String>{};

    for (final sheet in planExcel.tables.values) {
      final maxCol = sheet.maxColumns;
      String? cellAt(int r, int c) {
        if (r >= sheet.rows.length || c >= sheet.rows[r].length) return null;
        final v = sheet.rows[r][c]?.value;
        if (v == null) return null;
        final s = v.toString().trim();
        return s.isEmpty ? null : s;
      }

      var categoryRow = -1;
      var ipRow = -1;
      var bestPcRow = -1;
      var bestPcCount = 0;
      for (var r = 0; r < 20 && r < sheet.rows.length; r++) {
        var ipCount = 0;
        var pcCount = 0;
        for (var c = 0; c < maxCol; c++) {
          final raw = cellAt(r, c);
          if (raw == null) continue;
          final v = raw.toLowerCase();
          if (v.contains('routery') ||
              v.contains('tiskár') ||
              v.contains('wifi') ||
              v.contains('zvonek') ||
              v.contains('telefon') ||
              v.contains('kamer')) {
            categoryRow = r;
          }
          if (RegExp(r'^192\.168\.\d+\.\d+$').hasMatch(raw)) ipCount++;
          if (RegExp(r'^pc[-\s]?\d', caseSensitive: false).hasMatch(raw) ||
              raw.toLowerCase().startsWith('pc-')) {
            pcCount++;
          }
        }
        if (ipCount > 5) ipRow = r;
        if (pcCount > bestPcCount) {
          bestPcCount = pcCount;
          bestPcRow = r;
        }
      }
      var nameRow =
          categoryRow >= 0 ? categoryRow + 1 : (ipRow >= 0 ? ipRow + 2 : -1);
      if (bestPcRow >= 0 && bestPcCount >= 3) nameRow = bestPcRow;
      if (nameRow < 0) continue;

      for (var c = 0; c < maxCol; c++) {
        final name = cellAt(nameRow, c);
        if (name == null) continue;
        if (RegExp(r'^192\.168\.\d+\.\d+$').hasMatch(name)) continue;
        final n = name.replaceAll(RegExp(r':\s*$'), '').trim();
        final fl = fold(n);
        if (fl.startsWith('budova') || fl == 'admin' || fl.contains('dvere')) {
          continue;
        }
        planNames.add(n);
        final ip = ipRow >= 0 ? cellAt(ipRow, c) : null;
        if (ip != null) planIps[n] = ip;
      }
      for (var r = 0; r < sheet.rows.length && r < 80; r++) {
        for (var c = 0; c < maxCol; c++) {
          final name = cellAt(r, c);
          if (name != null && name.toUpperCase().startsWith('MSTAB')) {
            planNames.add(name.replaceAll(':', '').trim());
          }
        }
      }
    }

    final missingDevices = <String>[];
    var present = 0;
    for (final name in planNames) {
      final byName = deviceByCompact[fold(name)];
      final ip = planIps[name];
      final byIp = ip != null ? deviceByIp[ip] : null;
      if ((byName != null && byName.isNotEmpty) || byIp != null) {
        present++;
      } else {
        missingDevices.add(name);
      }
    }
    missingDevices.sort();

    final planPcs =
        planNames.where((n) => fold(n).startsWith('pc')).toList()..sort();
    final missingPcs = planPcs.where((n) {
      final byName = deviceByCompact[fold(n)];
      final ip = planIps[n];
      final byIp = ip != null ? deviceByIp[ip] : null;
      return (byName == null || byName.isEmpty) && byIp == null;
    }).toList();

    // IP mismatches for matched names
    final ipMismatch = <String>[];
    for (final name in planNames) {
      final ip = planIps[name];
      if (ip == null) continue;
      final byName = deviceByCompact[fold(name)];
      if (byName == null || byName.isEmpty) continue;
      final ok = byName.any((d) => d.ip == ip || d.ip == null || d.ip!.isEmpty);
      // if device has different IP, flag it
      if (byName.every((d) => d.ip != null && d.ip!.isNotEmpty && d.ip != ip)) {
        ipMismatch.add('$name: plán=$ip vault=${byName.map((d) => d.ip).join("|")}');
      } else if (!ok && byName.every((d) => d.ip != ip)) {
        // ignore
      }
      if (byName.isNotEmpty &&
          byName.first.ip != null &&
          byName.first.ip!.isNotEmpty &&
          byName.first.ip != ip &&
          !byName.any((d) => d.ip == ip)) {
        if (!ipMismatch.contains(
            '$name: plán=$ip vault=${byName.map((d) => d.ip).join("|")}')) {
          // already handled
        }
      }
    }
    // cleaner IP check
    ipMismatch.clear();
    for (final name in planNames) {
      final expectedIp = planIps[name];
      if (expectedIp == null) continue;
      final byName = deviceByCompact[fold(name)];
      if (byName == null || byName.isEmpty) continue;
      if (!byName.any((d) => d.ip == expectedIp)) {
        final actual = byName.map((d) => d.ip ?? '—').join('|');
        ipMismatch.add('$name plán=$expectedIp vault=$actual');
      }
    }

    print('\n=== ČÍSLOVACÍ PLÁN ===');
    print('zařízení ve zdroji: ${planNames.length}');
    print('nalezeno ve vaultu: $present');
    print('chybí: ${missingDevices.length}');
    for (final n in missingDevices.take(30)) {
      print('  - $n${planIps[n] != null ? " (${planIps[n]})" : ""}');
    }
    if (missingDevices.length > 30) {
      print('  … +${missingDevices.length - 30}');
    }
    print('PC ve zdroji: ${planPcs.length}, chybí PC: ${missingPcs.length}');
    if (missingPcs.isNotEmpty) print('chybějící PC: ${missingPcs.join(", ")}');
    print('IP neshody u nalezených: ${ipMismatch.length}');
    for (final m in ipMismatch.take(15)) {
      print('  - $m');
    }

    final planFold = planNames.map(fold).toSet();
    final vaultOnly = devices
        .where((d) => !planFold.contains(fold(d.name)))
        .map((d) => '${d.name}${d.ip != null ? " (${d.ip})" : ""}')
        .toList()
      ..sort();
    print(
        've vaultu mimo plán: ${vaultOnly.length} → ${vaultOnly.take(20).join(", ")}${vaultOnly.length > 20 ? "…" : ""}');

    // quality
    final dupCodes = await db.rawQuery('''
SELECT person_id, value, COUNT(*) AS cnt FROM access_codes
GROUP BY person_id, value HAVING cnt > 1
''');
    final personsWithoutCodes = persons.where((p) {
      return !codes.any((c) => c['person_id'] == p.id);
    }).length;
    final devicesWithoutIp =
        devices.where((d) => d.ip == null || d.ip!.isEmpty).length;

    print('\n=== KVALITA VAULTU ===');
    print('duplicitní kódy: ${dupCodes.length}');
    print('osoby bez kódu: $personsWithoutCodes / ${persons.length}');
    print('zařízení bez IP: $devicesWithoutIp / ${devices.length}');
    print('Office licence ve vaultu: ${licenses.length} (soubor Office teď z OneDrive nepřešel)');
    print('MAC/Admin-Pc: OneDrive soubory momentálně offline — neporovnáno');

    // Sample person list
    print('\n=== OSOBY VE VAULTU ===');
    final names = persons.map((p) => p.name).toList()..sort();
    print(names.join(', '));

    await store.lock();
    await tmp.delete(recursive: true);
  }, timeout: const Timeout(Duration(minutes: 5)));
}
