import 'dart:io';

import 'package:excel/excel.dart';
import 'package:uuid/uuid.dart';

import '../data/repository.dart';
import '../models/device.dart';
import '../models/person.dart';

String _fold(String input) {
  // macOS paths are often NFD; normalize + strip diacritics for matching
  final nfc = input.toLowerCase().replaceAll('\u0301', '').replaceAll('\u030c', '');
  const from = 'áäčďéěíľĺňóôŕřšťúůýž';
  const to = 'aacdeeillnoorrstuuyz';
  final buf = StringBuffer();
  for (final rune in nfc.runes) {
    final ch = String.fromCharCode(rune);
    final i = from.indexOf(ch);
    buf.write(i >= 0 ? to[i] : ch);
  }
  return buf.toString();
}

class ImportResult {
  ImportResult({
    this.personsAdded = 0,
    this.personsUpdated = 0,
    this.devicesAdded = 0,
    this.devicesUpdated = 0,
    this.codesAdded = 0,
    this.credentialsAdded = 0,
    this.licensesAdded = 0,
    this.locationsAdded = 0,
    this.messages = const [],
  });

  final int personsAdded;
  final int personsUpdated;
  final int devicesAdded;
  final int devicesUpdated;
  final int codesAdded;
  final int credentialsAdded;
  final int licensesAdded;
  final int locationsAdded;
  final List<String> messages;

  ImportResult merge(ImportResult other) => ImportResult(
        personsAdded: personsAdded + other.personsAdded,
        personsUpdated: personsUpdated + other.personsUpdated,
        devicesAdded: devicesAdded + other.devicesAdded,
        devicesUpdated: devicesUpdated + other.devicesUpdated,
        codesAdded: codesAdded + other.codesAdded,
        credentialsAdded: credentialsAdded + other.credentialsAdded,
        licensesAdded: licensesAdded + other.licensesAdded,
        locationsAdded: locationsAdded + other.locationsAdded,
        messages: [...messages, ...other.messages],
      );

  String get summary {
    final parts = <String>[
      if (personsAdded > 0) '+$personsAdded uživatelů',
      if (personsUpdated > 0) '~$personsUpdated uživatelů',
      if (devicesAdded > 0) '+$devicesAdded zařízení',
      if (devicesUpdated > 0) '~$devicesUpdated zařízení',
      if (codesAdded > 0) '+$codesAdded kódů',
      if (credentialsAdded > 0) '+$credentialsAdded hesel',
      if (licensesAdded > 0) '+$licensesAdded licencí',
      if (locationsAdded > 0) '+$locationsAdded místností',
    ];
    return parts.isEmpty ? 'Nic nového' : parts.join(', ');
  }
}

class Importers {
  Importers(this.repo);

  final Repository repo;
  final _uuid = const Uuid();

  Future<ImportResult> importFile(String path) async {
    final rawName = path.split(Platform.pathSeparator).last;
    final name = _fold(rawName);
    if (name.endsWith('.txt') && name.contains('cipu')) {
      return importCipuTxt(path);
    }
    if (name.endsWith('.txt') && name.contains('mac')) {
      return importMacTxt(path);
    }
    if (name.endsWith('.xlsx') || name.endsWith('.xls')) {
      if (name.contains('cislovaci') || name.contains('plan')) {
        return importNumberingPlan(path);
      }
      if (name.contains('admin') ||
          (name.contains('kody') && name.contains('skolka'))) {
        return importAdminPcXlsx(path);
      }
      if (name.contains('office')) {
        return importOfficeXlsx(path);
      }
      if (name.contains('inventura')) {
        return importInventuraXlsx(path);
      }
      // Content sniff — never guess Admin for IP plans
      final kind = await _sniffXlsx(path);
      switch (kind) {
        case _XlsxKind.numberingPlan:
          return importNumberingPlan(path);
        case _XlsxKind.office:
          return importOfficeXlsx(path);
        case _XlsxKind.inventura:
          return importInventuraXlsx(path);
        case _XlsxKind.adminPeople:
          return importAdminPcXlsx(path);
      }
    }
    if (name.endsWith('.csv') && name.contains('skolka')) {
      return importSkolkaCsv(path);
    }
    throw FormatException('Neznámý typ souboru: $rawName');
  }

  Future<_XlsxKind> _sniffXlsx(String path) async {
    final bytes = await File(path).readAsBytes();
    final excel = Excel.decodeBytes(bytes);
    final sheetNames = excel.tables.keys.map(_fold).toList();
    if (sheetNames.any((s) => s.contains('skola') || s.contains('skolka'))) {
      // Likely numbering plan (Škola / Školka sheets)
      for (final sheet in excel.tables.values) {
        var ipCount = 0;
        final rows = sheet.rows.take(8);
        for (final row in rows) {
          for (final cell in row) {
            final v = cell?.value?.toString() ?? '';
            if (RegExp(r'^192\.168\.\d+\.\d+$').hasMatch(v)) ipCount++;
          }
        }
        if (ipCount > 10) return _XlsxKind.numberingPlan;
      }
    }
    for (final sheet in excel.tables.values) {
      if (sheet.rows.isEmpty) continue;
      final header = sheet.rows.first
          .map((c) => _fold(c?.value?.toString() ?? ''))
          .join(' ');
      if (header.contains('office') || header.contains('pc')) {
        return _XlsxKind.office;
      }
      if (header.contains('dvere') || header.contains('ucebna')) {
        return _XlsxKind.inventura;
      }
      var ipCount = 0;
      for (final row in sheet.rows.take(6)) {
        for (final cell in row) {
          final v = cell?.value?.toString() ?? '';
          if (RegExp(r'^192\.168\.\d+\.\d+$').hasMatch(v)) ipCount++;
        }
      }
      if (ipCount > 10) return _XlsxKind.numberingPlan;
    }
    return _XlsxKind.adminPeople;
  }

  /// kody cipu.txt — name then chip code lines
  Future<ImportResult> importCipuTxt(String path) async {
    final text = await File(path).readAsString();
    final lines = text.split(RegExp(r'\r?\n'));
    var personsAdded = 0;
    var personsUpdated = 0;
    var codesAdded = 0;

    String? pendingName;
    // First non-empty block may be admin without name format
    for (final raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) {
        pendingName = null;
        continue;
      }
      final isChip = RegExp(r'^\d{4}-\d{2}-\d{4}-\d{4}$').hasMatch(line) ||
          RegExp(r'^\d{10,}$').hasMatch(line);
      if (isChip) {
        if (pendingName == null || pendingName.isEmpty) {
          // orphan chip for "samekt" style — create/find generic
          continue;
        }
        final existing = await repo.findPersonByName(pendingName);
        final person = existing ??
            Person(id: _uuid.v4(), name: pendingName, role: 'Uživatel');
        if (existing == null) {
          await repo.upsertPerson(person);
          personsAdded++;
        } else {
          personsUpdated++;
        }
        final added = await repo.addAccessCode(AccessCode(
          id: _uuid.v4(),
          personId: person.id,
          type: 'chip',
          value: line,
        ));
        if (added != null) codesAdded++;
        pendingName = null;
      } else if (!RegExp(r'^\d').hasMatch(line)) {
        pendingName = line;
      }
    }

    // Leading admin block: two codes then name (e.g. samekt)
    codesAdded += await _importLeadingCipuBlock(lines);

    return ImportResult(
      personsAdded: personsAdded,
      personsUpdated: personsUpdated,
      codesAdded: codesAdded,
      messages: ['Import čipů z ${path.split(Platform.pathSeparator).last}'],
    );
  }

  Future<int> _importLeadingCipuBlock(List<String> lines) async {
    final nonEmpty =
        lines.map((e) => e.trim()).where((e) => e.isNotEmpty).toList();
    if (nonEmpty.length < 3 ||
        !RegExp(r'^\d').hasMatch(nonEmpty[0]) ||
        !RegExp(r'^\d').hasMatch(nonEmpty[1]) ||
        RegExp(r'^\d').hasMatch(nonEmpty[2])) {
      return 0;
    }
    final name = nonEmpty[2];
    var person = await repo.findPersonByName(name);
    person ??= Person(id: _uuid.v4(), name: name, role: 'Správce');
    await repo.upsertPerson(person);
    var added = 0;
    for (final code in [nonEmpty[0], nonEmpty[1]]) {
      final row = await repo.addAccessCode(AccessCode(
        id: _uuid.v4(),
        personId: person.id,
        type: code.contains('-') ? 'chip' : 'card',
        value: code,
      ));
      if (row != null) added++;
    }
    return added;
  }

  /// kody skolka-Admin-Pc.xlsx
  Future<ImportResult> importAdminPcXlsx(String path) async {
    final bytes = await File(path).readAsBytes();
    final excel = Excel.decodeBytes(bytes);
    var personsAdded = 0;
    var personsUpdated = 0;
    var codesAdded = 0;
    var credentialsAdded = 0;

    for (final sheetName in excel.tables.keys) {
      final sheet = excel.tables[sheetName]!;
      for (var r = 0; r < sheet.maxRows; r++) {
        final row = sheet.rows[r];
        if (row.isEmpty) continue;
        String? cell(int c) {
          if (c >= row.length) return null;
          final v = row[c]?.value;
          if (v == null) return null;
          final s = v.toString().trim();
          return s.isEmpty ? null : s;
        }

        final name = cell(1);
        if (name == null || name.toLowerCase() == 'kody') continue;
        // Skip header-like
        if (!RegExp(r'[A-Za-zÁ-ž]').hasMatch(name)) continue;

        final pin = cell(3);
        final activeRaw = cell(4);
        final role = cell(5) ?? 'Uživatel';
        final pass1 = cell(6);
        final pass2 = cell(7);

        var person = await repo.findPersonByName(name);
        final isNew = person == null;
        person ??= Person(
          id: _uuid.v4(),
          name: name,
          role: role,
          active: activeRaw == null || activeRaw == '1',
        );
        person = person.copyWith(
          role: role,
          active: activeRaw == null || activeRaw == '1',
        );
        await repo.upsertPerson(person);
        if (isNew) {
          personsAdded++;
        } else {
          personsUpdated++;
        }

        if (pin != null) {
          final added = await repo.addAccessCode(AccessCode(
            id: _uuid.v4(),
            personId: person.id,
            type: 'pin',
            value: pin,
          ));
          if (added != null) codesAdded++;
        }
        if (pass1 != null) {
          final added = await repo.addCredential(Credential(
            id: _uuid.v4(),
            personId: person.id,
            label: 'Heslo',
            secret: pass1,
          ));
          if (added != null) credentialsAdded++;
        }
        if (pass2 != null) {
          final added = await repo.addCredential(Credential(
            id: _uuid.v4(),
            personId: person.id,
            label: 'Heslo 2',
            secret: pass2,
          ));
          if (added != null) credentialsAdded++;
        }
      }
    }

    return ImportResult(
      personsAdded: personsAdded,
      personsUpdated: personsUpdated,
      codesAdded: codesAdded,
      credentialsAdded: credentialsAdded,
      messages: ['Import Admin-Pc z ${path.split(Platform.pathSeparator).last}'],
    );
  }

  Future<ImportResult> importSkolkaCsv(String path) async {
    final text = await File(path).readAsBytes();
    // Try utf8 / latin1
    String content;
    try {
      content = String.fromCharCodes(text);
    } catch (_) {
      content = String.fromCharCodes(text);
    }
    final lines = content.split(RegExp(r'\r?\n')).where((l) => l.trim().isNotEmpty);
    var personsAdded = 0;
    var codesAdded = 0;

    for (final line in lines) {
      if (line.contains('Pozice') || line.contains('Jméno')) continue;
      final parts = line.contains(';') ? line.split(';') : _parseCsvLine(line);
      if (parts.length < 2) continue;
      final name = parts.length > 1 ? parts[1].replaceAll('"', '').trim() : '';
      if (name.isEmpty) continue;
      final phone = parts.length > 2 ? parts[2].replaceAll('"', '').trim() : '';
      final code = parts.length > 3 ? parts[3].replaceAll('"', '').trim() : '';
      final role = parts.length > 5 ? parts[5].replaceAll('"', '').trim() : 'Uživatel';

      var person = await repo.findPersonByName(name);
      final isNew = person == null;
      person ??= Person(id: _uuid.v4(), name: name, phone: phone.isEmpty ? null : phone, role: role);
      person = person.copyWith(
        phone: phone.isEmpty ? person.phone : phone,
        role: role.isEmpty ? person.role : role,
      );
      await repo.upsertPerson(person);
      if (isNew) personsAdded++;
      if (code.isNotEmpty && !code.contains('?') && code != '����') {
        final added = await repo.addAccessCode(AccessCode(
          id: _uuid.v4(),
          personId: person.id,
          type: 'pin',
          value: code,
        ));
        if (added != null) codesAdded++;
      }
    }

    return ImportResult(
      personsAdded: personsAdded,
      codesAdded: codesAdded,
      messages: ['Import CSV školka'],
    );
  }

  List<String> _parseCsvLine(String line) {
    final result = <String>[];
    final buf = StringBuffer();
    var inQuotes = false;
    for (var i = 0; i < line.length; i++) {
      final ch = line[i];
      if (ch == '"') {
        inQuotes = !inQuotes;
      } else if (ch == ',' && !inQuotes) {
        result.add(buf.toString());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    result.add(buf.toString());
    return result;
  }

  /// číslovací_plán.xlsx — columnar IP plan (one column = one device)
  Future<ImportResult> importNumberingPlan(String path) async {
    final bytes = await File(path).readAsBytes();
    final excel = Excel.decodeBytes(bytes);
    var devicesAdded = 0;
    var devicesUpdated = 0;
    var credentialsAdded = 0;

    for (final sheetName in excel.tables.keys) {
      final sheet = excel.tables[sheetName]!;
      final foldedSheet = _fold(sheetName);
      final site =
          foldedSheet.contains('skolka') ? 'školka' : 'škola';

      final maxCol = sheet.maxColumns;

      String? cellAt(int r, int c) {
        if (r >= sheet.rows.length) return null;
        final row = sheet.rows[r];
        if (c >= row.length) return null;
        final v = row[c]?.value;
        if (v == null) return null;
        final s = v.toString().trim();
        return s.isEmpty ? null : s;
      }

      var categoryRow = -1;
      var nameRow = -1;
      var userRow = -1;
      var passwordRow = -1;
      var buildingRow = -1;
      var doorRow = -1;
      var ipRow = -1;
      var bestPcRow = -1;
      var bestPcCount = 0;

      for (var r = 0; r < 20 && r < sheet.rows.length; r++) {
        var ipCount = 0;
        var pcCount = 0;
        for (var c = 0; c < maxCol; c++) {
          final raw = cellAt(r, c);
          if (raw == null) continue;
          final v = _fold(raw);
          if (v.contains('routery') ||
              v.contains('tiskarn') ||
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

      if (categoryRow >= 0) {
        nameRow = categoryRow + 1;
        userRow = categoryRow + 2;
        passwordRow = categoryRow + 3;
        buildingRow = categoryRow + 5;
        doorRow = categoryRow + 6;
      } else if (ipRow >= 0) {
        nameRow = ipRow + 2;
      }
      // Prefer the row that actually contains many PC names
      if (bestPcRow >= 0 && bestPcCount >= 3) {
        nameRow = bestPcRow;
        if (categoryRow < 0) categoryRow = bestPcRow - 1;
        userRow = nameRow + 1;
        passwordRow = nameRow + 2;
        buildingRow = nameRow + 4;
        doorRow = nameRow + 5;
      }

      if (nameRow < 0) continue;

      // Categories are sparse headers — fill forward across columns
      final categories = List<String?>.filled(maxCol, null);
      String? lastCat;
      if (categoryRow >= 0) {
        for (var c = 0; c < maxCol; c++) {
          final v = cellAt(categoryRow, c);
          if (v != null) lastCat = v;
          categories[c] = lastCat;
        }
      }

      for (var c = 0; c < maxCol; c++) {
        final ip = ipRow >= 0 ? cellAt(ipRow, c) : null;
        final name = cellAt(nameRow, c);
        final category = categories[c];
        final username = userRow >= 0 ? cellAt(userRow, c) : null;
        final password = passwordRow >= 0 ? cellAt(passwordRow, c) : null;
        final building = buildingRow >= 0 ? cellAt(buildingRow, c) : null;
        final door = doorRow >= 0 ? cellAt(doorRow, c) : null;

        if (name == null) continue;
        if (RegExp(r'^192\.168\.\d+\.\d+$').hasMatch(name)) continue;

        final deviceName = name.replaceAll(RegExp(r':\s*$'), '').trim();
        if (deviceName.isEmpty) continue;
        final foldedName = _fold(deviceName);
        if (foldedName.startsWith('budova') ||
            foldedName == 'admin' ||
            foldedName.contains('dvere')) {
          continue;
        }

        final type = _guessDeviceType(deviceName, category);
        var device = await repo.findDeviceByNameOrIp(name: deviceName, ip: ip);
        final isNew = device == null;
        device ??= Device(
          id: _uuid.v4(),
          name: deviceName,
          type: type,
          ip: ip,
          building: building,
          door: door,
          site: site,
        );
        device = device.copyWith(
          type: type,
          ip: ip ?? device.ip,
          building: building ?? device.building,
          door: door ?? device.door,
          site: site,
        );
        await repo.upsertDevice(device);
        if (isNew) {
          devicesAdded++;
        } else {
          devicesUpdated++;
        }

        if (password != null && password.isNotEmpty) {
          final added = await repo.addCredential(Credential(
            id: _uuid.v4(),
            deviceId: device.id,
            label: 'Přístup',
            username: username,
            secret: password,
          ));
          if (added != null) credentialsAdded++;
        }
      }

      // Školka tablets (MSTAB01…)
      if (site == 'školka') {
        final scanRows = sheet.rows.length < 80 ? sheet.rows.length : 80;
        for (var r = 0; r < scanRows; r++) {
          for (var c = 0; c < maxCol; c++) {
            final tabName = cellAt(r, c);
            if (tabName == null) continue;
            if (!tabName.toUpperCase().startsWith('MSTAB')) continue;
            final email = cellAt(r + 2, c);
            final pass = cellAt(r + 3, c);
            final cleanName = tabName.replaceAll(':', '').trim();
            var device = await repo.findDeviceByNameOrIp(name: cleanName);
            final isNew = device == null;
            device ??= Device(
              id: _uuid.v4(),
              name: cleanName,
              type: 'notebook',
              site: site,
              note: email,
            );
            await repo.upsertDevice(device.copyWith(note: email ?? device.note));
            if (isNew) devicesAdded++;
            if (pass != null) {
              final added = await repo.addCredential(Credential(
                id: _uuid.v4(),
                deviceId: device.id,
                label: 'Google účet',
                username: email,
                secret: pass,
              ));
              if (added != null) credentialsAdded++;
            }
          }
        }
      }
    }

    return ImportResult(
      devicesAdded: devicesAdded,
      devicesUpdated: devicesUpdated,
      credentialsAdded: credentialsAdded,
      messages: ['Import číslovacího plánu → zařízení'],
    );
  }

  String _guessDeviceType(String name, String? category) {
    final n = name.toLowerCase();
    final c = (category ?? '').toLowerCase();
    if (c.contains('router') || n.contains('unifi') && n.contains('dream')) {
      return 'router';
    }
    if (c.contains('tisk') || n.contains('hp-mfp') || n.contains('printer')) {
      return 'printer';
    }
    if (c.contains('wifi') || n.startsWith('unifi') || n.startsWith('unifi')) {
      if (!n.contains('dream') && !n.contains('switch')) return 'wifi';
    }
    if (c.contains('zvonek') || n.contains('stanice')) return 'doorbell';
    if (c.contains('telefon')) return 'phone';
    if (c.contains('kamer') || n == 'nvr') return 'camera';
    if (n.startsWith('pc-') || n.startsWith('pc ') || RegExp(r'^pc\d').hasMatch(n)) {
      return 'pc';
    }
    if (n.contains('switch') || n.startsWith('usw') || n.contains('gs716')) {
      return 'switch';
    }
    if (n.contains('synology') || n.startsWith('hv') || n == 's1' || n == 's2') {
      return 'server';
    }
    if (n.contains('tab')) return 'notebook';
    return 'other';
  }

  Future<ImportResult> importMacTxt(String path) async {
    final text = await File(path).readAsString();
    var devicesAdded = 0;
    var devicesUpdated = 0;

    for (final raw in text.split(RegExp(r'\r?\n'))) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('.')) continue;
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length < 2) continue;
      final mac = parts[0];
      if (!RegExp(r'^[0-9A-Fa-f:-]{8,}').hasMatch(mac)) continue;
      final name = parts[1];
      final note = parts.length > 2 ? parts.sublist(2).join(' ') : null;

      var device = await repo.findDeviceByNameOrIp(name: name);
      final isNew = device == null;
      device ??= Device(
        id: _uuid.v4(),
        name: name,
        type: name.toLowerCase().startsWith('nb') ? 'notebook' : 'pc',
        mac: _normalizeMac(mac),
        note: note,
        site: 'škola',
      );
      device = device.copyWith(mac: _normalizeMac(mac), note: note ?? device.note);
      await repo.upsertDevice(device);
      if (isNew) {
        devicesAdded++;
      } else {
        devicesUpdated++;
      }
    }

    return ImportResult(
      devicesAdded: devicesAdded,
      devicesUpdated: devicesUpdated,
      messages: ['Import MAC adres'],
    );
  }

  String _normalizeMac(String mac) {
    final hex = mac.replaceAll(RegExp(r'[^0-9A-Fa-f]'), '').toUpperCase();
    if (hex.length != 12) return mac;
    return List.generate(6, (i) => hex.substring(i * 2, i * 2 + 2)).join(':');
  }

  Future<ImportResult> importOfficeXlsx(String path) async {
    final bytes = await File(path).readAsBytes();
    final excel = Excel.decodeBytes(bytes);
    var devicesAdded = 0;
    var devicesUpdated = 0;
    var licensesAdded = 0;

    for (final sheet in excel.tables.values) {
      for (var r = 1; r < sheet.maxRows; r++) {
        final row = sheet.rows[r];
        String? cell(int c) {
          if (c >= row.length) return null;
          final v = row[c]?.value?.toString().trim();
          return (v == null || v.isEmpty) ? null : v;
        }

        final name = cell(0);
        if (name == null) continue;
        final door = cell(1);
        final floor = cell(2);
        final key = cell(3);

        var device = await repo.findDeviceByNameOrIp(name: name);
        final isNew = device == null;
        device ??= Device(
          id: _uuid.v4(),
          name: name,
          type: 'pc',
          door: door,
          floor: floor,
          site: 'škola',
        );
        device = device.copyWith(door: door ?? device.door, floor: floor ?? device.floor);
        await repo.upsertDevice(device);
        if (isNew) {
          devicesAdded++;
        } else {
          devicesUpdated++;
        }
        if (key != null) {
          final added = await repo.addLicense(License(
            id: _uuid.v4(),
            deviceId: device.id,
            type: 'office',
            key: key,
          ));
          if (added != null) licensesAdded++;
        }
      }
    }

    return ImportResult(
      devicesAdded: devicesAdded,
      devicesUpdated: devicesUpdated,
      licensesAdded: licensesAdded,
      messages: ['Import Office licencí'],
    );
  }

  Future<ImportResult> importInventuraXlsx(String path) async {
    final bytes = await File(path).readAsBytes();
    final excel = Excel.decodeBytes(bytes);
    var locationsAdded = 0;

    for (final sheet in excel.tables.values) {
      for (var r = 1; r < sheet.maxRows; r++) {
        final row = sheet.rows[r];
        String? cell(int c) {
          if (c >= row.length) return null;
          final v = row[c]?.value?.toString().trim();
          return (v == null || v.isEmpty) ? null : v;
        }

        final door = cell(0);
        final room = cell(1);
        if (door == null) continue;
        final notes = <String>[];
        for (var c = 2; c < row.length; c++) {
          final v = cell(c);
          if (v != null) notes.add(v);
        }
        await repo.upsertLocation(Location(
          id: _uuid.v4(),
          door: door,
          room: room,
          inventoryNote: notes.isEmpty ? null : notes.join(' | '),
          site: 'škola',
        ));
        locationsAdded++;
      }
    }

    return ImportResult(
      locationsAdded: locationsAdded,
      messages: ['Import inventury'],
    );
  }
}

enum _XlsxKind { numberingPlan, adminPeople, office, inventura }
