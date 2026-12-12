import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../data/repository.dart';
import '../models/device.dart';
import '../models/person.dart';

bool personDetailHasSecrets(PersonDetail d) {
  if (d.credentials.any((c) => c.secret.trim().isNotEmpty)) return true;
  return d.sections.any((s) => s.fields.any((f) => f.isSecret && f.value.trim().isNotEmpty));
}

bool deviceDetailHasSecrets(DeviceDetail d) {
  if (d.credentials.any((c) => c.secret.trim().isNotEmpty)) return true;
  return d.sections.any((s) => s.fields.any((f) => f.isSecret && f.value.trim().isNotEmpty));
}

String formatPersonShare(PersonDetail d, {required bool includeSecrets}) {
  final b = StringBuffer();
  final p = d.person;
  b.writeln('Uživatel: ${p.name}');
  _line(b, 'Telefon', p.phone);
  _line(b, 'E-mail', p.email);
  _line(b, 'Login', p.login);
  _line(b, 'Oddělení', p.department);
  _line(b, 'Pracoviště', p.workplace);
  _line(b, 'Role', p.role);
  _line(b, 'Poznámka', p.note);
  if (!p.active) b.writeln('Stav: neaktivní');

  if (d.codes.isNotEmpty) {
    b.writeln();
    b.writeln('Kódy a čipy:');
    for (final c in d.codes) {
      b.writeln('- ${c.typeLabel}: ${c.value}');
    }
  }

  _appendCredentials(b, d.credentials, includeSecrets: includeSecrets);
  _appendSections(b, d.sections, includeSecrets: includeSecrets);

  if (d.devices.isNotEmpty) {
    b.writeln();
    b.writeln('Zařízení:');
    for (final dev in d.devices) {
      final type = Device.typeLabels[dev.type] ?? dev.type;
      final extras = <String>[
        if (dev.ip != null && dev.ip!.trim().isNotEmpty) 'IP ${dev.ip}',
        if (dev.mac != null && dev.mac!.trim().isNotEmpty) 'MAC ${dev.mac}',
      ];
      b.writeln(
        extras.isEmpty
            ? '- ${dev.name} ($type)'
            : '- ${dev.name} ($type) — ${extras.join(', ')}',
      );
    }
  }

  return b.toString().trimRight();
}

String formatDeviceShare(DeviceDetail d, {required bool includeSecrets}) {
  final b = StringBuffer();
  final device = d.device;
  final type = Device.typeLabels[device.type] ?? device.type;
  b.writeln('Zařízení: ${device.name}');
  b.writeln('Typ: $type');
  _line(b, 'IP', device.ip);
  _line(b, 'MAC', device.mac);
  _line(b, 'Site', device.site);
  _line(b, 'Budova', device.building);
  _line(b, 'Dveře', device.door);
  _line(b, 'Patro', device.floor);
  _line(b, 'Poznámka', device.note);

  final loc = d.location;
  if (loc != null) {
    _line(b, 'Místnost', loc.room);
    _line(b, 'Inventura', loc.inventoryNote);
  }

  _appendCredentials(b, d.credentials, includeSecrets: includeSecrets);

  if (d.licenses.isNotEmpty) {
    b.writeln();
    b.writeln('Licence:');
    for (final lic in d.licenses) {
      final key = lic.key.trim();
      b.writeln(
        key.isEmpty ? '- ${lic.type}' : '- ${lic.type}: $key',
      );
    }
  }

  _appendSections(b, d.sections, includeSecrets: includeSecrets);

  if (d.people.isNotEmpty) {
    b.writeln();
    b.writeln('Uživatelé:');
    for (final p in d.people) {
      b.writeln('- ${p.name}');
    }
  }

  return b.toString().trimRight();
}

Future<void> shareRecordText(
  BuildContext context, {
  required String text,
  required String subject,
}) async {
  // Plain text alone often omits AirDrop on macOS; a .txt file enables it.
  final dir = await getTemporaryDirectory();
  final shareDir = Directory(p.join(dir.path, 'seznam_share'));
  await shareDir.create(recursive: true);
  final fileName = '${_safeFileName(subject)}.txt';
  final file = File(p.join(shareDir.path, fileName));
  await file.writeAsString(text, flush: true);
  if (!Platform.isWindows) {
    try {
      await Process.run('chmod', ['600', file.path]);
    } catch (_) {}
  }
  try {
    await SharePlus.instance.share(
      ShareParams(
        files: [XFile(file.path, mimeType: 'text/plain', name: fileName)],
        subject: subject,
        title: subject,
      ),
    );
  } finally {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }
}

String _safeFileName(String subject) {
  final cleaned = subject
      .replaceAll(RegExp(r'[\\/:*?"<>|]'), '-')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (cleaned.isEmpty) return 'seznam';
  return cleaned.length > 80 ? cleaned.substring(0, 80).trim() : cleaned;
}

/// Returns null if cancelled, otherwise whether secrets should be included.
Future<bool?> askIncludeSecrets(BuildContext context) {
  return showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Sdílet včetně hesel?'),
      content: const Text(
        'Záznam obsahuje hesla nebo tajná pole. '
        'Bez hesel zůstanou uživatelská jména a ostatní údaje.',
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Zrušit'),
        ),
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Ne (bez hesel)'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Ano'),
        ),
      ],
    ),
  );
}

Future<void> sharePersonDetail(BuildContext context, PersonDetail detail) async {
  var includeSecrets = false;
  if (personDetailHasSecrets(detail)) {
    final choice = await askIncludeSecrets(context);
    if (choice == null) return;
    includeSecrets = choice;
  }
  if (!context.mounted) return;
  final text = formatPersonShare(detail, includeSecrets: includeSecrets);
  await shareRecordText(
    context,
    text: text,
    subject: 'Uživatel: ${detail.person.name}',
  );
}

Future<void> shareDeviceDetail(BuildContext context, DeviceDetail detail) async {
  var includeSecrets = false;
  if (deviceDetailHasSecrets(detail)) {
    final choice = await askIncludeSecrets(context);
    if (choice == null) return;
    includeSecrets = choice;
  }
  if (!context.mounted) return;
  final text = formatDeviceShare(detail, includeSecrets: includeSecrets);
  await shareRecordText(
    context,
    text: text,
    subject: 'Zařízení: ${detail.device.name}',
  );
}

void _line(StringBuffer b, String label, String? value) {
  final v = value?.trim();
  if (v == null || v.isEmpty) return;
  b.writeln('$label: $v');
}

void _appendCredentials(
  StringBuffer b,
  List<Credential> credentials, {
  required bool includeSecrets,
}) {
  if (credentials.isEmpty) return;
  b.writeln();
  b.writeln('Přihlášení:');
  for (final c in credentials) {
    final user = c.username?.trim();
    if (user != null && user.isNotEmpty) {
      b.writeln('- ${c.label}: $user');
    } else {
      b.writeln('- ${c.label}');
    }
    final secret = c.secret.trim();
    if (secret.isEmpty) continue;
    if (includeSecrets) {
      b.writeln('  Heslo: $secret');
    } else {
      b.writeln('  (heslo vynecháno)');
    }
  }
}

void _appendSections(
  StringBuffer b,
  List<CustomSectionDetail> sections, {
  required bool includeSecrets,
}) {
  for (final sec in sections) {
    if (sec.fields.isEmpty) continue;
    b.writeln();
    b.writeln('${sec.section.title}:');
    for (final f in sec.fields) {
      final value = f.value.trim();
      if (f.isSecret) {
        if (value.isEmpty) {
          b.writeln('- ${f.label}');
        } else if (includeSecrets) {
          b.writeln('- ${f.label}: $value');
        } else {
          b.writeln('- ${f.label}: (vynecháno)');
        }
      } else if (value.isNotEmpty) {
        b.writeln('- ${f.label}: $value');
      } else {
        b.writeln('- ${f.label}');
      }
    }
  }
}
