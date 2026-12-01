import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';

import '../data/repository.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'device_detail_screen.dart';
import 'edit_dialogs.dart';
import 'import_screen.dart';
import 'person_detail_screen.dart';
import 'settings_screen.dart';
import 'update_dialogs.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final _search = TextEditingController();
  final _searchFocus = FocusNode();
  late final AppState _appState;

  @override
  void initState() {
    super.initState();
    _appState = context.read<AppState>();
    _appState.addListener(_onAppState);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _appState.checkVaultConflict();
      _offerPendingUpdate();
    });
  }

  void _onAppState() {
    _offerPendingUpdate();
    _offerBiometricSetup();
  }

  void _offerPendingUpdate() {
    if (!mounted) return;
    final pending = _appState.pendingUpdate;
    if (pending == null || !pending.hasUpdate) return;
    _appState.clearPendingUpdate();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      presentUpdateResult(context, pending, silentIfUpToDate: true);
    });
  }

  void _offerBiometricSetup() {
    if (!mounted || !_appState.offerBiometricSetup) return;
    _appState.dismissBiometricOffer();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      final label = await _appState.biometric.label;
      if (!mounted) return;
      final enable = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Zapnout $label?'),
          content: Text(
            'Příště půjde Seznam odemknout přes $label '
            '(iPhone / iPad / Mac / Windows). '
            'Heslo zůstane v Keychainu nebo Windows Hello.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Teď ne'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Zapnout'),
            ),
          ],
        ),
      );
      if (enable == true && mounted) {
        try {
          await _appState.enableBiometricUnlock();
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('$label zapnuto')),
            );
          }
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              SnackBar(content: Text('$e')),
            );
          }
        }
      }
    });
  }

  @override
  void dispose() {
    _appState.removeListener(_onAppState);
    _search.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  Future<void> _addNew(AppState state) async {
    state.touch();
    if (state.searchScope == SearchScope.people) {
      await showEditPersonDialog(context);
    } else {
      await showEditDeviceDialog(context);
    }
    await state.refreshSearch();
  }

  String _fmtTime(DateTime? t) =>
      t == null ? 'neznámé' : DateFormat('d.M. HH:mm').format(t);

  Future<void> _resolveConflict(AppState state) async {
    final local = state.store.lastSavedAt ?? state.store.knownVaultFileMtime;
    final disk = await state.store.vaultFileMtime();
    if (!mounted) return;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Konflikt vaultu'),
        content: Text(
          'Soubor seznam.vault na disku se změnil (typicky OneDrive / Google Drive), '
          'zatímco aplikace měla otevřenou jinou verzi.\n\n'
          'Lokálně uloženo: ${_fmtTime(local)}\n'
          'Soubor na disku: ${_fmtTime(disk)}\n\n'
          '„Uložit moji verzi“ zapíše lokální změny (vedle vaultu vznikne seznam.vault.bak).\n'
          '„Načíst z disku“ zahodí neuložené lokální změny a načte soubor z disku.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Zrušit'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, 'reload'),
            child: const Text('Načíst z disku'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, 'overwrite'),
            child: const Text('Uložit moji verzi'),
          ),
        ],
      ),
    );
    if (!mounted || choice == null) return;
    try {
      if (choice == 'overwrite') {
        await state.forcePersist();
      } else if (choice == 'reload') {
        await state.reloadVaultFromDisk();
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              choice == 'overwrite'
                  ? 'Vault uložen (vzniklo .vault.bak)'
                  : 'Vault načten z disku',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Chyba: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final countsFuture = state.repository?.counts();

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () {
          _searchFocus.requestFocus();
          _search.selection = TextSelection(
            baseOffset: 0,
            extentOffset: _search.text.length,
          );
        },
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
          _searchFocus.requestFocus();
        },
        const SingleActivator(LogicalKeyboardKey.keyN, meta: true): () {
          _addNew(state);
        },
        const SingleActivator(LogicalKeyboardKey.keyN, control: true): () {
          _addNew(state);
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (_search.text.isNotEmpty) {
            _search.clear();
            state.setSearch('');
            setState(() {});
          } else {
            state.lock();
          }
        },
      },
      child: Focus(
        autofocus: true,
        child: Scaffold(
          body: SafeArea(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (state.store.hasUnresolvedConflict)
                  FutureBuilder<DateTime?>(
                    future: state.store.vaultFileMtime(),
                    builder: (context, snap) {
                      final local = state.store.lastSavedAt ??
                          state.store.knownVaultFileMtime;
                      final disk = snap.data;
                      return MaterialBanner(
                        content: Text(
                          'Vault na disku se změnil (sync). '
                          'Lokálně: ${_fmtTime(local)} · na disku: ${_fmtTime(disk)}. '
                          'Uložení vytvoří seznam.vault.bak.',
                        ),
                        leading: Icon(
                          Icons.warning_amber_rounded,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        actions: [
                          TextButton(
                            onPressed: () => _resolveConflict(state),
                            child: const Text('Vyřešit'),
                          ),
                        ],
                      );
                    },
                  ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Seznam',
                              style: Theme.of(context)
                                  .textTheme
                                  .headlineSmall
                                  ?.copyWith(
                                    fontWeight: FontWeight.w800,
                                    color: AppTheme.accent(context),
                                  ),
                            ),
                            FutureBuilder(
                              future: countsFuture,
                              builder: (context, snap) {
                                final c = snap.data;
                                final saved = state.store.lastSavedAt;
                                final savedText = saved == null
                                    ? ''
                                    : ' · uloženo ${DateFormat('HH:mm').format(saved)}';
                                return Text(
                                  c == null
                                      ? 'Načítám…'
                                      : '${c.devices} zařízení · ${c.persons} uživatelů$savedText',
                                  style: TextStyle(
                                    color: AppTheme.muted(context),
                                    fontSize: 13,
                                  ),
                                );
                              },
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Motiv',
                        onPressed: () {
                          final next = switch (state.themeMode) {
                            ThemeMode.system => ThemeMode.light,
                            ThemeMode.light => ThemeMode.dark,
                            ThemeMode.dark => ThemeMode.system,
                          };
                          state.setThemeMode(next);
                        },
                        icon: Icon(switch (state.themeMode) {
                          ThemeMode.light => Icons.light_mode_outlined,
                          ThemeMode.dark => Icons.dark_mode_outlined,
                          ThemeMode.system => Icons.brightness_auto,
                        }),
                      ),
                      IconButton(
                        tooltip: 'Import',
                        onPressed: () {
                          state.touch();
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const ImportScreen(),
                            ),
                          );
                        },
                        icon: const Icon(Icons.upload_file),
                      ),
                      IconButton(
                        tooltip: 'Nastavení',
                        onPressed: () {
                          state.touch();
                          Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => const SettingsScreen(),
                            ),
                          );
                        },
                        icon: const Icon(Icons.settings_outlined),
                      ),
                      IconButton(
                        tooltip: 'Zamknout (Esc)',
                        onPressed: () => state.lock(),
                        icon: const Icon(Icons.lock_outline),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: TextField(
                    controller: _search,
                    focusNode: _searchFocus,
                    decoration: InputDecoration(
                      hintText: 'Hledat počítač, uživatele, IP, pole…  (⌘F)',
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: _search.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: 'Vymazat',
                              icon: const Icon(Icons.clear),
                              onPressed: () {
                                _search.clear();
                                state.setSearch('');
                                setState(() {});
                              },
                            ),
                    ),
                    onChanged: (v) {
                      setState(() {});
                      state.setSearch(v);
                    },
                  ),
                ),
                const SizedBox(height: 10),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: SegmentedButton<SearchScope>(
                    segments: const [
                      ButtonSegment(
                        value: SearchScope.all,
                        label: Text('Vše'),
                        icon: Icon(Icons.apps),
                      ),
                      ButtonSegment(
                        value: SearchScope.devices,
                        label: Text('Počítače'),
                        icon: Icon(Icons.computer),
                      ),
                      ButtonSegment(
                        value: SearchScope.people,
                        label: Text('Uživatelé'),
                        icon: Icon(Icons.person_outline),
                      ),
                    ],
                    selected: {state.searchScope},
                    onSelectionChanged: (s) => state.setScope(s.first),
                  ),
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        if (state.searchScope != SearchScope.devices) ...[
                          FilterChip(
                            label: Text(
                              state.hideInactivePeople
                                  ? 'Skrýt neaktivní'
                                  : 'Včetně neaktivních',
                            ),
                            selected: state.hideInactivePeople,
                            onSelected: (v) => state.setHideInactivePeople(v),
                          ),
                          const SizedBox(width: 8),
                          FilterChip(
                            label: const Text('Jen s čipem'),
                            selected: state.onlyWithAccessCode,
                            onSelected: (v) => state.setOnlyWithAccessCode(v),
                          ),
                        ],
                        if (state.searchScope != SearchScope.people &&
                            state.deviceSites.isNotEmpty) ...[
                          if (state.searchScope != SearchScope.devices)
                            const SizedBox(width: 8),
                          ...state.deviceSites.map((site) {
                            final selected = state.deviceSiteFilter == site;
                            final label =
                                site.isEmpty ? 'Bez areálu' : site;
                            return Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: FilterChip(
                                label: Text(label),
                                selected: selected,
                                onSelected: (on) => state.setDeviceSiteFilter(
                                  on ? site : null,
                                ),
                              ),
                            );
                          }),
                        ],
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: state.results.isEmpty
                      ? _EmptyState(
                          hasQuery: state.searchQuery.isNotEmpty,
                          onImport: () {
                            state.touch();
                            Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => const ImportScreen(),
                              ),
                            );
                          },
                          onAdd: () => _addNew(state),
                          addLabel: state.searchScope == SearchScope.people
                              ? 'Přidat uživatele'
                              : 'Přidat zařízení',
                        )
                      : ListView.separated(
                          padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
                          itemCount: state.results.length,
                          separatorBuilder: (context, index) =>
                              const SizedBox(height: 6),
                          itemBuilder: (context, index) {
                            final hit = state.results[index];
                            final isPerson = hit.kind == SearchScope.people;
                            return Card(
                              child: ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: AppTheme.avatarBg(
                                    context,
                                    person: isPerson,
                                  ),
                                  foregroundColor: AppTheme.accent(context),
                                  child: Icon(
                                    isPerson ? Icons.person : Icons.computer,
                                  ),
                                ),
                                title: Text(
                                  hit.title,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                subtitle: hit.subtitle == null ||
                                        hit.subtitle!.isEmpty
                                    ? null
                                    : Text(hit.subtitle!),
                                trailing: const Icon(Icons.chevron_right),
                                onTap: () {
                                  state.touch();
                                  Navigator.of(context).push(
                                    MaterialPageRoute(
                                      builder: (_) => isPerson
                                          ? PersonDetailScreen(
                                              personId: hit.id,
                                            )
                                          : DeviceDetailScreen(
                                              deviceId: hit.id,
                                            ),
                                    ),
                                  );
                                },
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
          floatingActionButton: FloatingActionButton.extended(
            onPressed: () => _addNew(state),
            icon: const Icon(Icons.add),
            label: Text(
              state.searchScope == SearchScope.people
                  ? 'Uživatel'
                  : 'Zařízení',
            ),
          ),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.hasQuery,
    required this.onImport,
    required this.onAdd,
    required this.addLabel,
  });

  final bool hasQuery;
  final VoidCallback onImport;
  final VoidCallback onAdd;
  final String addLabel;

  @override
  Widget build(BuildContext context) {
    if (hasQuery) {
      return Center(
        child: Text(
          'Nic nenalezeno',
          style: TextStyle(color: AppTheme.muted(context)),
        ),
      );
    }
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.inventory_2_outlined,
              size: 48,
              color: AppTheme.muted(context),
            ),
            const SizedBox(height: 16),
            Text(
              'Zatím žádná data',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
            const SizedBox(height: 8),
            Text(
              'Naimportujte školní soubory, nebo přidejte první záznam ručně.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppTheme.muted(context)),
            ),
            const SizedBox(height: 24),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.icon(
                  onPressed: onImport,
                  icon: const Icon(Icons.upload_file),
                  label: const Text('Import'),
                ),
                OutlinedButton.icon(
                  onPressed: onAdd,
                  icon: const Icon(Icons.add),
                  label: Text(addLabel),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
