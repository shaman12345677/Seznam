import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../data/repository.dart';
import '../export/record_share.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'device_detail_screen.dart';
import 'confirm_dialogs.dart';
import 'edit_dialogs.dart';
import 'widgets.dart';

class PersonDetailScreen extends StatefulWidget {
  const PersonDetailScreen({super.key, required this.personId});

  final String personId;

  @override
  State<PersonDetailScreen> createState() => _PersonDetailScreenState();
}

class _PersonDetailScreenState extends State<PersonDetailScreen> {
  late Future<PersonDetail> _future;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    final repo = context.read<AppState>().repository!;
    _future = repo.getPersonDetail(widget.personId);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Uživatel'),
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
              await sharePersonDetail(context, detail);
            },
          ),
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            onPressed: () async {
              final detail = await _future;
              if (!context.mounted) return;
              await showEditPersonDialog(context, person: detail.person);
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
                  title: const Text('Smazat uživatele?'),
                  actions: [
                    TextButton(
                      onPressed: () => Navigator.pop(ctx, false),
                      child: const Text('Ne'),
                    ),
                    FilledButton(
                      onPressed: () => Navigator.pop(ctx, true),
                      child: const Text('Smazat'),
                    ),
                  ],
                ),
              );
              if (ok == true) {
                await state.repository!.deletePerson(widget.personId);
                await state.refreshSearch();
                if (context.mounted) Navigator.pop(context);
              }
            },
          ),
        ],
      ),
      body: FutureBuilder<PersonDetail>(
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
                      d.person.name,
                      style:
                          Theme.of(context).textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: AppTheme.accent(context),
                              ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Kopírovat jméno',
                    onPressed: () => copyToClipboard(context, d.person.name),
                    icon: const Icon(Icons.copy, size: 18),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SectionCard(
                title: 'Základní údaje',
                child: Column(
                  children: [
                    InfoLine('Role', d.person.role),
                    InfoLine('Telefon', d.person.phone),
                    InfoLine('E-mail', d.person.email),
                    InfoLine('Login', d.person.login),
                    InfoLine('Oddělení', d.person.department),
                    InfoLine('Pracoviště', d.person.workplace),
                    InfoLine('Aktivní', d.person.active ? 'Ano' : 'Ne'),
                    InfoLine('Poznámka', d.person.note),
                  ],
                ),
              ),
              SectionCard(
                title: 'Kódy a čipy',
                trailing: IconButton(
                  icon: const Icon(Icons.add),
                  onPressed: () async {
                    await showAddAccessCodeDialog(context, d.person.id);
                    setState(_reload);
                  },
                ),
                child: d.codes.isEmpty
                    ? Text(
                        'Žádné kódy',
                        style: TextStyle(color: AppTheme.muted(context)),
                      )
                    : Column(
                        children: d.codes.map((c) {
                          Future<void> edit() async {
                            final ok = await showAccessCodeDialog(
                              context,
                              personId: d.person.id,
                              existing: c,
                            );
                            if (ok) setState(_reload);
                          }

                          Future<void> remove() async {
                            await deleteWithUndo(
                              context,
                              confirmTitle: 'Smazat kód?',
                              confirmMessage: '${c.typeLabel}: ${c.value}',
                              undoLabel: 'Kód smazán',
                              delete: () =>
                                  state.repository!.deleteAccessCode(c.id),
                              undo: () => state.repository!.addAccessCode(c),
                              onChanged: () => setState(_reload),
                            );
                          }

                          if (c.isSensitive) {
                            return SecretRow(
                              label: c.typeLabel,
                              secret: c.value,
                              onEdit: edit,
                              onDelete: remove,
                            );
                          }
                          return ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(
                              c.value,
                              style: const TextStyle(fontFamily: 'Menlo'),
                            ),
                            subtitle: Text(c.typeLabel),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  tooltip: 'Kopírovat',
                                  icon: const Icon(Icons.copy),
                                  onPressed: () =>
                                      copyToClipboard(context, c.value),
                                ),
                                IconButton(
                                  tooltip: 'Upravit',
                                  icon: const Icon(Icons.edit_outlined),
                                  onPressed: edit,
                                ),
                                IconButton(
                                  tooltip: 'Smazat',
                                  icon: const Icon(Icons.delete_outline),
                                  onPressed: remove,
                                ),
                              ],
                            ),
                          );
                        }).toList(),
                      ),
              ),
              SectionCard(
                title: 'Hesla',
                trailing: IconButton(
                  icon: const Icon(Icons.add),
                  onPressed: () async {
                    await showAddCredentialDialog(
                      context,
                      personId: d.person.id,
                    );
                    setState(_reload);
                  },
                ),
                child: d.credentials.isEmpty
                    ? Text(
                        'Žádná hesla',
                        style: TextStyle(color: AppTheme.muted(context)),
                      )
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
                title: 'Zařízení',
                trailing: IconButton(
                  tooltip: 'Přiřadit zařízení',
                  icon: const Icon(Icons.add),
                  onPressed: () async {
                    final linked =
                        await showLinkDeviceDialog(context, d.person.id);
                    if (linked) setState(_reload);
                  },
                ),
                child: d.devices.isEmpty
                    ? Text(
                        'Žádná přiřazená zařízení',
                        style: TextStyle(color: AppTheme.muted(context)),
                      )
                    : Column(
                        children: d.devices
                            .map(
                              (dev) => ListTile(
                                contentPadding: EdgeInsets.zero,
                                leading: const Icon(Icons.computer),
                                title: Text(dev.name),
                                subtitle: Text(dev.ip ?? ''),
                                trailing: IconButton(
                                  tooltip: 'Odebrat',
                                  icon: const Icon(Icons.link_off),
                                  onPressed: () async {
                                    final ok = await confirmDelete(
                                      context,
                                      title: 'Odebrat zařízení?',
                                      message: dev.name,
                                    );
                                    if (!ok) return;
                                    await state.repository!.unlinkPersonDevice(
                                      d.person.id,
                                      dev.id,
                                    );
                                    setState(_reload);
                                  },
                                ),
                                onTap: () {
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => DeviceDetailScreen(
                                        deviceId: dev.id,
                                      ),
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
                        personId: d.person.id,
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
                        personId: d.person.id,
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
