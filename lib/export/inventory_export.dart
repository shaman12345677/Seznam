import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:excel/excel.dart';

import '../data/repository.dart';
import '../models/device.dart';
import '../models/person.dart';

class ExportFile {
  ExportFile({required this.fileName, required this.bytes, required this.mimeType});

  final String fileName;
  final Uint8List bytes;
  final String mimeType;
}

class InventoryExport {
  InventoryExport(this.repo);

  final Repository repo;

  static String stamp() =>
      DateTime.now().toIso8601String().replaceAll(':', '-');

  /// Excel with sheets Uživatelé + Zařízení.
  Future<ExportFile> buildExcel() async {
    final excel = Excel.createExcel();
    final defaultSheet = excel.getDefaultSheet();
    if (defaultSheet != null) {
      excel.rename(defaultSheet, 'Uživatelé');
    }

    final peopleSheet = excel['Uživatelé'];
    _writeHeader(peopleSheet, const [
      'Jméno',
      'Role',
      'Telefon',
      'E-mail',
      'Login',
      'Oddělení',
      'Pracoviště',
      'Aktivní',
      'Poznámka',
      'Zařízení',
    ]);

    final people = await repo.store.db.query(
      'persons',
      orderBy: 'name COLLATE NOCASE',
    );
    var row = 1;
    for (final map in people) {
      final person = Person.fromMap(map);
      final devices = await repo.store.db.rawQuery('''
SELECT d.name FROM devices d
JOIN person_devices pd ON pd.device_id = d.id
WHERE pd.person_id = ?
ORDER BY d.name COLLATE NOCASE
''', [person.id]);
      _writeRow(peopleSheet, row, [
        person.name,
        person.role ?? '',
        person.phone ?? '',
        person.email ?? '',
        person.login ?? '',
        person.department ?? '',
        person.workplace ?? '',
        person.active ? 'ano' : 'ne',
        person.note ?? '',
        devices.map((d) => d['name']).join(', '),
      ]);
      row++;
    }

    final deviceSheet = excel['Zařízení'];
    _writeHeader(deviceSheet, const [
      'Název',
      'Typ',
      'IP',
      'MAC',
      'Budova',
      'Dveře',
      'Patro',
      'Areál',
      'Poznámka',
      'Uživatelé',
    ]);

    final devices = await repo.store.db.query(
      'devices',
      orderBy: 'name COLLATE NOCASE',
    );
    row = 1;
    for (final map in devices) {
      final device = Device.fromMap(map);
      final linked = await repo.store.db.rawQuery('''
SELECT p.name FROM persons p
JOIN person_devices pd ON pd.person_id = p.id
WHERE pd.device_id = ?
ORDER BY p.name COLLATE NOCASE
''', [device.id]);
      _writeRow(deviceSheet, row, [
        device.name,
        Device.typeLabels[device.type] ?? device.type,
        device.ip ?? '',
        device.mac ?? '',
        device.building ?? '',
        device.door ?? '',
        device.floor ?? '',
        device.site ?? '',
        device.note ?? '',
        linked.map((p) => p['name']).join(', '),
      ]);
      row++;
    }

    final bytes = excel.encode();
    if (bytes == null) {
      throw StateError('Nepodařilo se vytvořit Excel.');
    }
    return ExportFile(
      fileName: 'seznam-data-${stamp()}.xlsx',
      bytes: Uint8List.fromList(bytes),
      mimeType:
          'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    );
  }

  /// UTF-8 CSV (with BOM) for people and devices.
  Future<List<ExportFile>> buildCsv() async {
    final s = stamp();
    final people = await repo.store.db.query(
      'persons',
      orderBy: 'name COLLATE NOCASE',
    );
    final peopleBuf = StringBuffer()
      ..writeln(_csvRow([
        'Jméno',
        'Role',
        'Telefon',
        'E-mail',
        'Login',
        'Oddělení',
        'Pracoviště',
        'Aktivní',
        'Poznámka',
      ]));
    for (final map in people) {
      final person = Person.fromMap(map);
      peopleBuf.writeln(_csvRow([
        person.name,
        person.role ?? '',
        person.phone ?? '',
        person.email ?? '',
        person.login ?? '',
        person.department ?? '',
        person.workplace ?? '',
        person.active ? 'ano' : 'ne',
        person.note ?? '',
      ]));
    }

    final devices = await repo.store.db.query(
      'devices',
      orderBy: 'name COLLATE NOCASE',
    );
    final devicesBuf = StringBuffer()
      ..writeln(_csvRow([
        'Název',
        'Typ',
        'IP',
        'MAC',
        'Budova',
        'Dveře',
        'Patro',
        'Areál',
        'Poznámka',
      ]));
    for (final map in devices) {
      final device = Device.fromMap(map);
      devicesBuf.writeln(_csvRow([
        device.name,
        Device.typeLabels[device.type] ?? device.type,
        device.ip ?? '',
        device.mac ?? '',
        device.building ?? '',
        device.door ?? '',
        device.floor ?? '',
        device.site ?? '',
        device.note ?? '',
      ]));
    }

    Uint8List withBom(String text) => Uint8List.fromList([
          ...utf8.encode('\uFEFF'),
          ...utf8.encode(text),
        ]);

    return [
      ExportFile(
        fileName: 'seznam-uzivatele-$s.csv',
        bytes: withBom(peopleBuf.toString()),
        mimeType: 'text/csv',
      ),
      ExportFile(
        fileName: 'seznam-zarizeni-$s.csv',
        bytes: withBom(devicesBuf.toString()),
        mimeType: 'text/csv',
      ),
    ];
  }

  /// One ZIP with both CSV files.
  Future<ExportFile> buildCsvZip() async {
    final files = await buildCsv();
    final archive = Archive();
    for (final f in files) {
      archive.addFile(ArchiveFile(f.fileName, f.bytes.length, f.bytes));
    }
    final encoded = ZipEncoder().encode(archive);
    if (encoded == null) {
      throw StateError('Nepodařilo se vytvořit ZIP.');
    }
    return ExportFile(
      fileName: 'seznam-data-${stamp()}.zip',
      bytes: Uint8List.fromList(encoded),
      mimeType: 'application/zip',
    );
  }

  void _writeHeader(Sheet sheet, List<String> headers) {
    _writeRow(sheet, 0, headers);
  }

  void _writeRow(Sheet sheet, int row, List<String> values) {
    for (var col = 0; col < values.length; col++) {
      sheet
          .cell(CellIndex.indexByColumnRow(columnIndex: col, rowIndex: row))
          .value = TextCellValue(values[col]);
    }
  }

  String _csvRow(List<String> cells) => cells.map(_csvEscape).join(';');

  String _csvEscape(String value) {
    final needsQuotes =
        value.contains(';') || value.contains('"') || value.contains('\n');
    final escaped = value.replaceAll('"', '""');
    return needsQuotes ? '"$escaped"' : escaped;
  }
}
