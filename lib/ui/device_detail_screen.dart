import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/repository.dart';
import '../export/record_share.dart';
import '../models/device.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'confirm_dialogs.dart';
import 'edit_dialogs.dart';
import 'person_detail_screen.dart';
import 'widgets.dart';

class DeviceDetailScreen extends StatefulWidget {
  const DeviceDetailScreen({super.key, required this.deviceId});

  final String deviceId;

  @override
  State<DeviceDetailScreen> createState() => _DeviceDetailScreenState();
}

class _DeviceDetailScreenState extends State<DeviceDetailScreen> {
  late Future<DeviceDetail> _future;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    final repo = context.read<AppState>().repository!;
    _future = repo.getDeviceDetail(widget.deviceId);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Zařízení'),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          tooltip: 'Zpět na hlavní stránku',
          onPressed: () =>
              Navigator.of(context).popUntil((route) => route.isFirst),
        ),
        actions: [
          IconButton(
            tooltip: 'Sdílet',
            icon: const Icon(Icons.share),
            onPressed: () async {
              final detail = await _future;
              if (!context.mounted) return;
              await shareDeviceDetail(context, detail);
            },
          ),
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            onPressed: () async {
              final detail = await _future;
              if (!context.mounted) return;
              await showEditDeviceDialog(context, device: detail.device);
              setState(_reload);
              await state.refreshSearch();
            },
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline),
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Smazat zařízení?'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Ne')),
                    FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Smazat')),
                  ],
                ),
              );
              if (ok == true) {
                await state.repository!.deleteDevice(widget.deviceId);
                await state.refreshSearch();
                if (context.mounted) Navigator.pop(context);
              }
            },
          ),
        ],
      ),
      body: FutureBuilder<DeviceDetail>(
        future: _future,
        builder: (context, snap) {
          if (!snap.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final d = snap.data!;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      d.device.name,
                      style:
                          Theme.of(context).textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: AppTheme.accent(context),
                              ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Kopírovat název',
                    onPressed: () => copyToClipboard(context, d.device.name),
                    icon: const Icon(Icons.copy, size: 18),
                  ),
                ],
              ),
              Text(
                Device.typeLabels[d.device.type] ?? d.device.type,
                style: TextStyle(color: AppTheme.accent(context)),
              ),
              const SizedBox(height: 12),
              SectionCard(
                title: 'Síť a umístění',
                child: Column(
                  children: [
                    InfoLine('IP', d.device.ip),
                    InfoLine('MAC', d.device.mac),
                    InfoLine('Site', d.device.site),
                    InfoLine('Budova', d.device.building),
                    InfoLine('Dveře', d.device.door),
                    InfoLine('Patro', d.device.floor),
                    InfoLine('Poznámka', d.device.note),
                    const Divider(),
                    InfoLine('Místnost', d.location?.room),
                    InfoLine('Inventura', d.location?.inventoryNote),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: () async {
                          final ok = await showLocationDialog(
                            context,
                            doorHint: d.device.door ?? d.device.name,
                            existing: d.location,
                          );
                          if (ok) setState(_reload);
                        },
                        icon: const Icon(Icons.meeting_room_outlined, size: 18),
                        label: Text(
                          d.location == null
                              ? 'Přidat lokaci'
                              : 'Upravit lokaci',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              SectionCard(
                title: 'Přístupy',
                trailing: IconButton(
                  icon: const Icon(Icons.add),
                  onPressed: () async {
                    await showAddCredentialDialog(context, deviceId: d.device.id);
                    setState(_reload);
                  },
                ),
                child: d.credentials.isEmpty
                    ? Text('Žádná hesla', style: TextStyle(color: AppTheme.muted(context)))
                    : Column(
                        children: d.credentials
                            .map(
                              (c) => SecretRow(
                                label: c.label,
                                username: c.username,
                                secret: c.secret,
                                onEdit: () async {
                                  final ok = await showCredentialDialog(
                                    context,
                                    existing: c,
                                  );
                                  if (ok) setState(_reload);
                                },
                                onDelete: () async {
                                  await deleteWithUndo(
                                    context,
                                    confirmTitle: 'Smazat heslo?',
                                    confirmMessage: c.label,
                                    undoLabel: 'Heslo smazáno',
                                    delete: () => state.repository!
                                        .deleteCredential(c.id),
                                    undo: () =>
                                        state.repository!.addCredential(c),
                                    onChanged: () => setState(_reload),
                                  );
                                },
                              ),
                            )
                            .toList(),
                      ),
              ),
              SectionCard(
                title: 'Licence',
                trailing: IconButton(
                  icon: const Icon(Icons.add),
                  onPressed: () async {
                    await showAddLicenseDialog(context, d.device.id);
                    setState(_reload);
                  },
                ),
                child: d.licenses.isEmpty
                    ? Text('Žádné licence', style: TextStyle(color: AppTheme.muted(context)))
                    : Column(
                        children: d.licenses
                            .map(
                              (l) => SecretRow(
                                label: l.type,
                                secret: l.key,
                                onEdit: () async {
                                  final ok = await showLicenseDialog(
                                    context,
                                    deviceId: d.device.id,
                                    existing: l,
                                  );
                                  if (ok) setState(_reload);
                                },
                                onDelete: () async {
                                  await deleteWithUndo(
                                    context,
                                    confirmTitle: 'Smazat licenci?',
                                    confirmMessage: l.type,
                                    undoLabel: 'Licence smazána',
                                    delete: () =>
                                        state.repository!.deleteLicense(l.id),
                                    undo: () =>
                                        state.repository!.addLicense(l),
                                    onChanged: () => setState(_reload),
                                  );
                                },
                              ),
                            )
                            .toList(),
                      ),
              ),
              SectionCard(
                title: 'Uživatelé',
                trailing: IconButton(
                  tooltip: 'Přiřadit uživatele',
                  icon: const Icon(Icons.add),
                  onPressed: () async {
                    final linked =
                        await showLinkPersonDialog(context, d.device.id);
                    if (linked) setState(_reload);
                  },
                ),
                child: d.people.isEmpty
                    ? Text(
                        'Žádní přiřazení uživatelé',
                        style: TextStyle(color: AppTheme.muted(context)),
                      )
                    : Column(
                        children: d.people
                            .map(
                              (p) => ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.person_outline),
                                title: Text(p.name),
                                subtitle: Text(p.role ?? ''),
                                trailing: IconButton(
                                  tooltip: 'Odebrat',
                                  icon: const Icon(Icons.link_off),
                                  onPressed: () async {
                                    final ok = await confirmDelete(
                                      context,
                                      title: 'Odebrat uživatele?',
                                      message: p.name,
                                    );
                                    if (!ok) return;
                                    await state.repository!.unlinkPersonDevice(
                                      p.id,
                                      d.device.id,
                                    );
                                    setState(_reload);
                                  },
                                ),
                                onTap: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) =>
                                          PersonDetailScreen(personId: p.id),
                                    ),
                                  );
                                },
                              ),
                            )
                            .toList(),
                      ),
              ),
              if (d.sections.isNotEmpty)
                ReorderableListView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  buildDefaultDragHandles: false,
                  itemCount: d.sections.length,
                  onReorderItem: (oldIndex, newIndex) async {
                    final ids = d.sections.map((s) => s.section.id).toList();
                    final moved = ids.removeAt(oldIndex);
                    ids.insert(newIndex, moved);
                    await state.repository!.reorderCustomSections(ids);
                    setState(_reload);
                  },
                  itemBuilder: (context, index) {
                    final sec = d.sections[index];
                    return SectionCard(
                      key: ValueKey(sec.section.id),
                      title: sec.section.title,
                      leading: ReorderableDragStartListener(
                        index: index,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Icon(
                            Icons.drag_handle,
                            color: AppTheme.muted(context),
                          ),
                        ),
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'Přidat pole',
                            icon: const Icon(Icons.add),
                            onPressed: () async {
                              final added = await showAddCustomFieldDialog(
                                context,
                                sec.section.id,
                              );
                              if (added) setState(_reload);
                            },
                          ),
                          IconButton(
                            tooltip: 'Přejmenovat sekci',
                            icon: const Icon(Icons.edit_outlined),
                            onPressed: () async {
                              final ok = await showRenameCustomSectionDialog(
                                context,
                                sec.section,
                              );
                              if (ok) setState(_reload);
                            },
                          ),
                          IconButton(
                            tooltip: 'Smazat sekci',
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () async {
                              final ok = await confirmDelete(
                                context,
                                title: 'Smazat sekci?',
                                message:
                                    '„${sec.section.title}“ včetně všech polí',
                              );
                              if (!ok) return;
                              await state.repository!
                                  .deleteCustomSection(sec.section.id);
                              setState(_reload);
                            },
                          ),
                        ],
                      ),
                      child: sec.fields.isEmpty
                          ? Text(
                              'Žádná pole — přidejte +',
                              style: TextStyle(color: AppTheme.muted(context)),
                            )
                          : Column(
                              children: sec.fields.map((f) {
                                Future<void> removeField() async {
                                  await deleteWithUndo(
                                    context,
                                    confirmTitle: 'Smazat pole?',
                                    confirmMessage: f.label,
                                    undoLabel: 'Pole smazáno',
                                    delete: () => state.repository!
                                        .deleteCustomField(f.id),
                                    undo: () =>
                                        state.repository!.addCustomField(f),
                                    onChanged: () => setState(_reload),
                                  );
                                }

                                if (f.isSecret) {
                                  return SecretRow(
                                    label: f.label,
                                    secret: f.value,
                                    onEdit: () async {
                                      final ok = await showCustomFieldDialog(
                                        context,
                                        sectionId: sec.section.id,
                                        existing: f,
                                      );
                                      if (ok) setState(_reload);
                                    },
                                    onDelete: removeField,
                                  );
                                }
                                return ListTile(
                                  contentPadding: EdgeInsets.zero,
                                  title: Text(f.label),
                                  subtitle: SelectableText(f.value),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      IconButton(
                                        tooltip: 'Kopírovat',
                                        icon: const Icon(Icons.copy),
                                        onPressed: () =>
                                            copyToClipboard(context, f.value),
                                      ),
                                      IconButton(
                                        tooltip: 'Upravit',
                                        icon: const Icon(Icons.edit_outlined),
                                        onPressed: () async {
                                          final ok =
                                              await showCustomFieldDialog(
                                            context,
                                            sectionId: sec.section.id,
                                            existing: f,
                                          );
                                          if (ok) setState(_reload);
                                        },
                                      ),
                                      IconButton(
                                        tooltip: 'Smazat',
                                        icon: const Icon(Icons.delete_outline),
                                        onPressed: removeField,
                                      ),
                                    ],
                                  ),
                                );
                              }).toList(),
                            ),
                    );
                  },
                ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  OutlinedButton.icon(
                    onPressed: () async {
                      final added = await showAddCustomSectionDialog(
                        context,
                        deviceId: d.device.id,
                      );
                      if (added) setState(_reload);
                    },
                    icon: const Icon(Icons.playlist_add),
                    label: const Text('Přidat vlastní sekci'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final added = await showCopySectionTemplateDialog(
                        context,
                        deviceId: d.device.id,
                      );
                      if (added) setState(_reload);
                    },
                    icon: const Icon(Icons.copy_all_outlined),
                    label: const Text('Ze šablony'),
                  ),
                ],
              ),
              const SizedBox(height: 24),
            ],
          );
        },
      ),
    );
  }
}
