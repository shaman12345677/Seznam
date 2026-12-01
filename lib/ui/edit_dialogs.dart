import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';

import '../models/device.dart';
import '../models/person.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';

const _uuid = Uuid();

Future<void> showEditPersonDialog(BuildContext context, {Person? person}) async {
  final name = TextEditingController(text: person?.name ?? '');
  final phone = TextEditingController(text: person?.phone ?? '');
  final email = TextEditingController(text: person?.email ?? '');
  final login = TextEditingController(text: person?.login ?? '');
  final department = TextEditingController(text: person?.department ?? '');
  final workplace = TextEditingController(text: person?.workplace ?? '');
  final role = TextEditingController(text: person?.role ?? '');
  final note = TextEditingController(text: person?.note ?? '');
  var active = person?.active ?? true;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(person == null ? 'Nový uživatel' : 'Upravit uživatele'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: name, decoration: const InputDecoration(labelText: 'Jméno')),
                TextField(controller: phone, decoration: const InputDecoration(labelText: 'Telefon')),
                TextField(controller: email, decoration: const InputDecoration(labelText: 'E-mail')),
                TextField(controller: login, decoration: const InputDecoration(labelText: 'Login / účet')),
                TextField(controller: role, decoration: const InputDecoration(labelText: 'Role')),
                TextField(
                  controller: department,
                  decoration: const InputDecoration(labelText: 'Oddělení'),
                ),
                TextField(
                  controller: workplace,
                  decoration: const InputDecoration(labelText: 'Pracoviště'),
                ),
                TextField(controller: note, decoration: const InputDecoration(labelText: 'Poznámka')),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Aktivní'),
                  value: active,
                  onChanged: (v) => setLocal(() => active = v),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Zrušit')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Uložit')),
        ],
      ),
    ),
  );

  if (ok == true && context.mounted && name.text.trim().isNotEmpty) {
    final repo = context.read<AppState>().repository!;
    String? emptyToNull(TextEditingController c) =>
        c.text.trim().isEmpty ? null : c.text.trim();
    await repo.upsertPerson(Person(
      id: person?.id ?? _uuid.v4(),
      name: name.text.trim(),
      phone: emptyToNull(phone),
      email: emptyToNull(email),
      login: emptyToNull(login),
      department: emptyToNull(department),
      workplace: emptyToNull(workplace),
      role: emptyToNull(role),
      note: emptyToNull(note),
      active: active,
    ));
  }
}

Future<void> showEditDeviceDialog(BuildContext context, {Device? device}) async {
  final name = TextEditingController(text: device?.name ?? '');
  final ip = TextEditingController(text: device?.ip ?? '');
  final mac = TextEditingController(text: device?.mac ?? '');
  final building = TextEditingController(text: device?.building ?? '');
  final door = TextEditingController(text: device?.door ?? '');
  final floor = TextEditingController(text: device?.floor ?? '');
  final site = TextEditingController(text: device?.site ?? 'škola');
  final note = TextEditingController(text: device?.note ?? '');
  var type = device?.type ?? 'pc';

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(device == null ? 'Nové zařízení' : 'Upravit zařízení'),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: name, decoration: const InputDecoration(labelText: 'Název')),
                DropdownButtonFormField<String>(
                  initialValue: type,
                  decoration: const InputDecoration(labelText: 'Typ'),
                  items: Device.typeLabels.entries
                      .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
                      .toList(),
                  onChanged: (v) => setLocal(() => type = v ?? 'pc'),
                ),
                TextField(controller: ip, decoration: const InputDecoration(labelText: 'IP')),
                TextField(controller: mac, decoration: const InputDecoration(labelText: 'MAC')),
                TextField(controller: site, decoration: const InputDecoration(labelText: 'Site')),
                TextField(controller: building, decoration: const InputDecoration(labelText: 'Budova')),
                TextField(controller: door, decoration: const InputDecoration(labelText: 'Dveře')),
                TextField(controller: floor, decoration: const InputDecoration(labelText: 'Patro')),
                TextField(controller: note, decoration: const InputDecoration(labelText: 'Poznámka')),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Zrušit')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Uložit')),
        ],
      ),
    ),
  );

  if (ok == true && context.mounted && name.text.trim().isNotEmpty) {
    final repo = context.read<AppState>().repository!;
    await repo.upsertDevice(Device(
      id: device?.id ?? _uuid.v4(),
      name: name.text.trim(),
      type: type,
      ip: ip.text.trim().isEmpty ? null : ip.text.trim(),
      mac: mac.text.trim().isEmpty ? null : mac.text.trim(),
      building: building.text.trim().isEmpty ? null : building.text.trim(),
      door: door.text.trim().isEmpty ? null : door.text.trim(),
      floor: floor.text.trim().isEmpty ? null : floor.text.trim(),
      site: site.text.trim().isEmpty ? null : site.text.trim(),
      note: note.text.trim().isEmpty ? null : note.text.trim(),
    ));
  }
}

Future<bool> showAccessCodeDialog(
  BuildContext context, {
  required String personId,
  AccessCode? existing,
}) async {
  final editing = existing != null;
  final value = TextEditingController(text: existing?.value ?? '');
  var type = existing?.type ?? 'pin';
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(editing ? 'Upravit kód' : 'Přidat kód'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DropdownButtonFormField<String>(
              initialValue: type,
              items: const [
                DropdownMenuItem(value: 'pin', child: Text('PIN')),
                DropdownMenuItem(value: 'chip', child: Text('Čip')),
                DropdownMenuItem(value: 'card', child: Text('Karta')),
              ],
              onChanged: (v) => setLocal(() => type = v ?? 'pin'),
              decoration: const InputDecoration(labelText: 'Typ'),
            ),
            TextField(
              controller: value,
              decoration: const InputDecoration(labelText: 'Hodnota'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Zrušit'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(editing ? 'Uložit' : 'Přidat'),
          ),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted || value.text.trim().isEmpty) return false;
  final repo = context.read<AppState>().repository!;
  final next = AccessCode(
    id: existing?.id ?? _uuid.v4(),
    personId: existing?.personId ?? personId,
    type: type,
    value: value.text.trim(),
  );
  if (editing) {
    await repo.updateAccessCode(next);
  } else {
    await repo.addAccessCode(next);
  }
  return true;
}

Future<void> showAddAccessCodeDialog(BuildContext context, String personId) =>
    showAccessCodeDialog(context, personId: personId);

Future<bool> showLocationDialog(
  BuildContext context, {
  required String doorHint,
  Location? existing,
}) async {
  final door = TextEditingController(text: existing?.door ?? doorHint);
  final room = TextEditingController(text: existing?.room ?? '');
  final building = TextEditingController(text: existing?.building ?? '');
  final site = TextEditingController(text: existing?.site ?? '');
  final note = TextEditingController(text: existing?.inventoryNote ?? '');
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(existing == null ? 'Přidat lokaci' : 'Upravit lokaci'),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: door,
                decoration: const InputDecoration(labelText: 'Dveře / číslo'),
              ),
              TextField(
                controller: room,
                decoration: const InputDecoration(labelText: 'Místnost'),
              ),
              TextField(
                controller: building,
                decoration: const InputDecoration(labelText: 'Budova'),
              ),
              TextField(
                controller: site,
                decoration: const InputDecoration(labelText: 'Areál'),
              ),
              TextField(
                controller: note,
                decoration: const InputDecoration(labelText: 'Inventura / poznámka'),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Zrušit'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Uložit'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted || door.text.trim().isEmpty) return false;
  await context.read<AppState>().repository!.upsertLocation(Location(
        id: existing?.id ?? _uuid.v4(),
        door: door.text.trim(),
        room: room.text.trim().isEmpty ? null : room.text.trim(),
        building: building.text.trim().isEmpty ? null : building.text.trim(),
        site: site.text.trim().isEmpty ? null : site.text.trim(),
        inventoryNote: note.text.trim().isEmpty ? null : note.text.trim(),
      ));
  return true;
}

Future<bool> showCopySectionTemplateDialog(
  BuildContext context, {
  String? personId,
  String? deviceId,
}) async {
  final forDevice = deviceId != null;
  final repo = context.read<AppState>().repository!;
  final templates = await repo.listSectionTemplates(forDevice: forDevice);
  if (!context.mounted) return false;

  final choice = await showDialog<_TemplateChoice>(
    context: context,
    builder: (ctx) => _SectionTemplatePickerDialog(
      vaultTemplates: templates,
      presets: SectionPresets.specs(forDevice: forDevice),
    ),
  );
  if (choice == null || !context.mounted) return false;

  if (choice.vaultSectionId != null) {
    await repo.copySectionTemplate(
      fromSectionId: choice.vaultSectionId!,
      toPersonId: personId,
      toDeviceId: deviceId,
    );
  } else if (choice.preset != null) {
    await repo.addSectionFromPreset(
      preset: choice.preset!,
      toPersonId: personId,
      toDeviceId: deviceId,
    );
  }
  return true;
}

class _TemplateChoice {
  const _TemplateChoice.vault(this.vaultSectionId) : preset = null;
  const _TemplateChoice.preset(this.preset) : vaultSectionId = null;

  final String? vaultSectionId;
  final SectionPresetSpec? preset;
}

class _SectionTemplatePickerDialog extends StatefulWidget {
  const _SectionTemplatePickerDialog({
    required this.vaultTemplates,
    required this.presets,
  });

  final List<CustomSectionDetail> vaultTemplates;
  final List<SectionPresetSpec> presets;

  @override
  State<_SectionTemplatePickerDialog> createState() =>
      _SectionTemplatePickerDialogState();
}

class _SectionTemplatePickerDialogState
    extends State<_SectionTemplatePickerDialog> {
  String _query = '';

  bool _matches(String title, String fieldsSummary) {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return title.toLowerCase().contains(q) ||
        fieldsSummary.toLowerCase().contains(q);
  }

  @override
  Widget build(BuildContext context) {
    final vault = widget.vaultTemplates.where((t) {
      final fields = t.fields.map((f) => f.label).join(', ');
      return _matches(t.section.title, fields);
    }).toList();
    final presets = widget.presets.where((p) {
      final fields = p.fields.map((f) => f.label).join(', ');
      return _matches(p.title, fields);
    }).toList();

    return AlertDialog(
      title: const Text('Šablona sekce'),
      content: SizedBox(
        width: 440,
        height: 420,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Hledat',
                prefixIcon: Icon(Icons.search),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: ListView(
                children: [
                  if (vault.isNotEmpty) ...[
                    Text(
                      'Z vaultu',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: AppTheme.muted(context),
                      ),
                    ),
                    const SizedBox(height: 4),
                    ...vault.map(
                      (t) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(t.section.title),
                        subtitle: Text(
                          t.fields.isEmpty
                              ? 'Bez polí'
                              : t.fields.map((f) => f.label).join(', '),
                        ),
                        onTap: () => Navigator.pop(
                          context,
                          _TemplateChoice.vault(t.section.id),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  Text(
                    'Předpřipravené',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.muted(context),
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (presets.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Text(
                        'Nic nenalezeno',
                        style: TextStyle(color: AppTheme.muted(context)),
                      ),
                    )
                  else
                    ...presets.map(
                      (p) => ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(p.title),
                        subtitle: Text(
                          p.fields.isEmpty
                              ? 'Bez polí'
                              : p.fields.map((f) => f.label).join(', '),
                        ),
                        onTap: () => Navigator.pop(
                          context,
                          _TemplateChoice.preset(p),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Zrušit'),
        ),
      ],
    );
  }
}

Future<bool> showCredentialDialog(
  BuildContext context, {
  Credential? existing,
  String? personId,
  String? deviceId,
}) async {
  final editing = existing != null;
  final label = TextEditingController(text: existing?.label ?? 'Heslo');
  final username = TextEditingController(text: existing?.username ?? '');
  final secret = TextEditingController(text: existing?.secret ?? '');
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(editing ? 'Upravit heslo' : 'Přidat heslo'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: label,
              decoration: const InputDecoration(labelText: 'Popisek'),
            ),
            TextField(
              controller: username,
              decoration: const InputDecoration(labelText: 'Uživatel'),
            ),
            TextField(
              controller: secret,
              autofocus: !editing,
              decoration: const InputDecoration(labelText: 'Heslo'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Zrušit'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(editing ? 'Uložit' : 'Přidat'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted || secret.text.isEmpty) return false;
  final repo = context.read<AppState>().repository!;
  final next = Credential(
    id: existing?.id ?? _uuid.v4(),
    personId: existing?.personId ?? personId,
    deviceId: existing?.deviceId ?? deviceId,
    label: label.text.trim().isEmpty ? 'Heslo' : label.text.trim(),
    username: username.text.trim().isEmpty ? null : username.text.trim(),
    secret: secret.text,
  );
  if (editing) {
    await repo.updateCredential(next);
  } else {
    await repo.addCredential(next);
  }
  return true;
}

/// Back-compat alias used by detail screens.
Future<void> showAddCredentialDialog(
  BuildContext context, {
  String? personId,
  String? deviceId,
}) =>
    showCredentialDialog(
      context,
      personId: personId,
      deviceId: deviceId,
    );

Future<bool> showLicenseDialog(
  BuildContext context, {
  required String deviceId,
  License? existing,
}) async {
  final editing = existing != null;
  final type = TextEditingController(text: existing?.type ?? 'office');
  final key = TextEditingController(text: existing?.key ?? '');
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(editing ? 'Upravit licenci' : 'Přidat licenci'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: type,
              decoration: const InputDecoration(labelText: 'Typ'),
            ),
            TextField(
              controller: key,
              autofocus: !editing,
              decoration: const InputDecoration(labelText: 'Klíč'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Zrušit'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(editing ? 'Uložit' : 'Přidat'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted || key.text.trim().isEmpty) return false;
  final repo = context.read<AppState>().repository!;
  final next = License(
    id: existing?.id ?? _uuid.v4(),
    deviceId: existing?.deviceId ?? deviceId,
    type: type.text.trim().isEmpty ? 'office' : type.text.trim(),
    key: key.text.trim(),
  );
  if (editing) {
    await repo.updateLicense(next);
  } else {
    await repo.addLicense(next);
  }
  return true;
}

Future<void> showAddLicenseDialog(BuildContext context, String deviceId) =>
    showLicenseDialog(context, deviceId: deviceId);

Future<bool> showAddCustomSectionDialog(
  BuildContext context, {
  String? personId,
  String? deviceId,
}) async {
  final forDevice = deviceId != null;
  final repo = context.read<AppState>().repository!;
  final known = await repo.knownSectionTitles(forDevice: forDevice);
  if (!context.mounted) return false;

  final presets = forDevice ? SectionPresets.forDevice : SectionPresets.forPerson;
  final presetSet = presets.map((e) => e.toLowerCase()).toSet();
  final fromVault = known
      .where((t) => !presetSet.contains(t.toLowerCase()))
      .toList();

  final title = TextEditingController();
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) {
        void pick(String name) {
          title.text = name;
          title.selection = TextSelection.collapsed(offset: name.length);
          setLocal(() {});
        }

        Widget chipGroup(String heading, List<String> items) {
          if (items.isEmpty) return const SizedBox.shrink();
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                heading,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppTheme.muted(ctx),
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: items.map((name) {
                  final selected =
                      title.text.trim().toLowerCase() == name.toLowerCase();
                  return FilterChip(
                    label: Text(name),
                    selected: selected,
                    onSelected: (_) => pick(name),
                  );
                }).toList(),
              ),
              const SizedBox(height: 14),
            ],
          );
        }

        return AlertDialog(
          title: const Text('Nová sekce'),
          content: SizedBox(
            width: 420,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: title,
                    autofocus: true,
                    decoration: const InputDecoration(
                      labelText: 'Název sekce',
                      hintText: 'nebo vyberte níže…',
                    ),
                    onChanged: (_) => setLocal(() {}),
                  ),
                  const SizedBox(height: 16),
                  chipGroup('Známé sekce', presets),
                  chipGroup('Už použité ve vaultu', fromVault),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Zrušit'),
            ),
            FilledButton(
              onPressed: title.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop(ctx, true),
              child: const Text('Přidat'),
            ),
          ],
        );
      },
    ),
  );
  if (ok != true || !context.mounted || title.text.trim().isEmpty) return false;
  await repo.addCustomSection(CustomSection(
        id: _uuid.v4(),
        personId: personId,
        deviceId: deviceId,
        title: title.text.trim(),
      ));
  return true;
}

Future<bool> showRenameCustomSectionDialog(
  BuildContext context,
  CustomSection section,
) async {
  final title = TextEditingController(text: section.title);
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Přejmenovat sekci'),
      content: TextField(
        controller: title,
        autofocus: true,
        decoration: const InputDecoration(labelText: 'Název sekce'),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Zrušit'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Uložit'),
        ),
      ],
    ),
  );
  if (ok != true || !context.mounted || title.text.trim().isEmpty) return false;
  await context.read<AppState>().repository!.updateCustomSection(
        section.copyWith(title: title.text.trim()),
      );
  return true;
}

Future<bool> showCustomFieldDialog(
  BuildContext context, {
  required String sectionId,
  CustomField? existing,
}) async {
  final editing = existing != null;
  final label = TextEditingController(text: existing?.label ?? '');
  final value = TextEditingController(text: existing?.value ?? '');
  var isSecret = existing?.isSecret ?? false;
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setLocal) => AlertDialog(
        title: Text(editing ? 'Upravit pole' : 'Nové pole'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: label,
                autofocus: !editing,
                decoration: const InputDecoration(labelText: 'Popisek'),
              ),
              TextField(
                controller: value,
                decoration: const InputDecoration(labelText: 'Hodnota'),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Skrýt jako heslo'),
                value: isSecret,
                onChanged: (v) => setLocal(() => isSecret = v),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Zrušit'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(editing ? 'Uložit' : 'Přidat'),
          ),
        ],
      ),
    ),
  );
  if (ok != true || !context.mounted || label.text.trim().isEmpty) return false;
  final repo = context.read<AppState>().repository!;
  final next = CustomField(
    id: existing?.id ?? _uuid.v4(),
    sectionId: existing?.sectionId ?? sectionId,
    label: label.text.trim(),
    value: value.text,
    isSecret: isSecret,
  );
  if (editing) {
    await repo.updateCustomField(next);
  } else {
    await repo.addCustomField(next);
  }
  return true;
}

Future<bool> showAddCustomFieldDialog(
  BuildContext context,
  String sectionId,
) =>
    showCustomFieldDialog(context, sectionId: sectionId);

/// Pick an existing device and link it to [personId].
Future<bool> showLinkDeviceDialog(BuildContext context, String personId) async {
  final repo = context.read<AppState>().repository!;
  final selected = await showDialog<Device>(
    context: context,
    builder: (ctx) => _LinkPickerDialog<Device>(
      title: 'Přiřadit zařízení',
      hint: 'Hledat PC, IP, dveře…',
      emptyLabel: 'Žádná volná zařízení',
      load: (q) => repo.devicesForLinking(personId, query: q),
      titleOf: (d) => d.name,
      subtitleOf: (d) => [
        Device.typeLabels[d.type] ?? d.type,
        if (d.ip != null && d.ip!.isNotEmpty) d.ip!,
        if (d.door != null && d.door!.isNotEmpty) 'Dveře ${d.door}',
      ].join(' · '),
      icon: Icons.computer,
    ),
  );
  if (selected == null || !context.mounted) return false;
  await repo.linkPersonDevice(personId, selected.id);
  return true;
}

/// Pick an existing person and link them to [deviceId].
Future<bool> showLinkPersonDialog(BuildContext context, String deviceId) async {
  final repo = context.read<AppState>().repository!;
  final selected = await showDialog<Person>(
    context: context,
    builder: (ctx) => _LinkPickerDialog<Person>(
      title: 'Přiřadit uživatele',
      hint: 'Hledat jméno, roli…',
      emptyLabel: 'Žádní volní uživatelé',
      load: (q) => repo.peopleForLinking(deviceId, query: q),
      titleOf: (p) => p.name,
      subtitleOf: (p) => [
        if (p.role != null && p.role!.isNotEmpty) p.role!,
        if (p.phone != null && p.phone!.isNotEmpty) p.phone!,
      ].join(' · '),
      icon: Icons.person_outline,
    ),
  );
  if (selected == null || !context.mounted) return false;
  await repo.linkPersonDevice(selected.id, deviceId);
  return true;
}

class _LinkPickerDialog<T> extends StatefulWidget {
  const _LinkPickerDialog({
    required this.title,
    required this.hint,
    required this.emptyLabel,
    required this.load,
    required this.titleOf,
    required this.subtitleOf,
    required this.icon,
  });

  final String title;
  final String hint;
  final String emptyLabel;
  final Future<List<T>> Function(String query) load;
  final String Function(T item) titleOf;
  final String Function(T item) subtitleOf;
  final IconData icon;

  @override
  State<_LinkPickerDialog<T>> createState() => _LinkPickerDialogState<T>();
}

class _LinkPickerDialogState<T> extends State<_LinkPickerDialog<T>> {
  final _search = TextEditingController();
  List<T> _items = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload('');
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _reload(String q) async {
    setState(() => _loading = true);
    final items = await widget.load(q);
    if (!mounted) return;
    setState(() {
      _items = items;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 460,
        height: 420,
        child: Column(
          children: [
            TextField(
              controller: _search,
              autofocus: true,
              decoration: InputDecoration(
                hintText: widget.hint,
                prefixIcon: const Icon(Icons.search),
              ),
              onChanged: _reload,
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _items.isEmpty
                      ? Center(
                          child: Text(
                            widget.emptyLabel,
                            style: TextStyle(color: AppTheme.muted(context)),
                          ),
                        )
                      : ListView.builder(
                          itemCount: _items.length,
                          itemBuilder: (context, index) {
                            final item = _items[index];
                            final subtitle = widget.subtitleOf(item);
                            return ListTile(
                              leading: Icon(widget.icon),
                              title: Text(widget.titleOf(item)),
                              subtitle: subtitle.isEmpty ? null : Text(subtitle),
                              onTap: () => Navigator.pop(context, item),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Zrušit'),
        ),
      ],
    );
  }
}
