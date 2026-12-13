import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';

import '../export/inventory_export.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../theme/color_palette.dart';
import '../update/app_meta.dart';
import '../update/update_checker.dart';
import '../vault/vault_store.dart';
import 'update_dialogs.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _pass = TextEditingController();
  final _confirm = TextEditingController();
  final _githubRepo = TextEditingController();
  PackageInfo? _packageInfo;
  bool _bioSupported = false;
  bool _bioEnabled = false;
  bool _autoUpdate = true;
  String _bioLabel = 'Biometrie';

  @override
  void initState() {
    super.initState();
    _loadAbout();
  }

  Future<void> _loadAbout() async {
    final state = context.read<AppState>();
    final info = await PackageInfo.fromPlatform();
    final repo = await UpdateChecker.resolveGithubRepo();
    final auto = await UpdateChecker.isAutoUpdateEnabled();
    await UpdateChecker.clearLegacyFeedUrl();
    final supported = await state.biometric.isSupported;
    final enabled = supported && await state.biometric.isEnabled();
    final label = supported ? await state.biometric.label : 'Biometrie';
    if (!mounted) return;
    setState(() {
      _packageInfo = info;
      _githubRepo.text = repo ?? '';
      _autoUpdate = auto;
      _bioSupported = supported;
      _bioEnabled = enabled;
      _bioLabel = label;
    });
  }

  Future<void> _changeVault(AppState state) async {
    final file = await FilePicker.pickFile(
      dialogTitle: 'Vybrat seznam.vault',
      type: FileType.any,
    );
    if (file?.path == null || !mounted) return;
    await state.setVaultPath(file!.path!);
    await state.lock();
    if (mounted) Navigator.pop(context);
  }

  @override
  void dispose() {
    _pass.dispose();
    _confirm.dispose();
    _githubRepo.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Nastavení')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text('Vzhled', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          SegmentedButton<ThemeMode>(
            segments: const [
              ButtonSegment(
                value: ThemeMode.light,
                label: Text('Světlý'),
                icon: Icon(Icons.light_mode_outlined),
              ),
              ButtonSegment(
                value: ThemeMode.dark,
                label: Text('Tmavý'),
                icon: Icon(Icons.dark_mode_outlined),
              ),
              ButtonSegment(
                value: ThemeMode.system,
                label: Text('Auto'),
                icon: Icon(Icons.brightness_auto),
              ),
            ],
            selected: {state.themeMode},
            onSelectionChanged: (s) => state.setThemeMode(s.first),
          ),
          Text(
            'Automaticky sleduje nastavení systému macOS / iOS / Windows.',
            style: TextStyle(color: AppTheme.muted(context), fontSize: 13),
          ),
          const SizedBox(height: 20),
          const Text('Barva', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: ColorPalette.values.map((palette) {
              final selected = state.colorPalette == palette;
              return InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: () => state.setColorPalette(palette),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: selected
                          ? palette.swatch
                          : Theme.of(context).dividerColor,
                      width: selected ? 2 : 1,
                    ),
                    color: selected
                        ? palette.swatch.withValues(alpha: 0.08)
                        : null,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: palette.swatch,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: palette.colors.secondary
                                  .withValues(alpha: 0.55),
                              blurRadius: 0,
                              spreadRadius: 3,
                              offset: const Offset(6, 0),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 14),
                      Text(
                        palette.label,
                        style: TextStyle(
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                      if (selected) ...[
                        const SizedBox(width: 8),
                        Icon(Icons.check, size: 18, color: palette.swatch),
                      ],
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
          const Divider(height: 36),
          const Text('Cesta k vaultu', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          SelectableText(state.savedVaultPath ?? '—'),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              final uri = await FilePicker.pickDirectory(
                dialogTitle: 'Složka OneDrive / Google Drive',
              );
              if (uri == null) return;
              final dir = uri.toFilePath();
              final newPath = p.join(dir, vaultFileName);
              final current = state.store.vaultPath;
              if (current != null && await File(current).exists()) {
                await File(current).copy(newPath);
              }
              await state.setVaultPath(newPath);
              if (state.unlocked) {
                await state.store.persist(force: true);
              }
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Vault: $newPath')),
                );
              }
            },
            icon: const Icon(Icons.folder_outlined),
            label: const Text('Přesunout / nastavit složku sync'),
          ),
          const Divider(height: 36),
          const Text('Změna hesla', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          TextField(
            controller: _pass,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Nové heslo'),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _confirm,
            obscureText: true,
            decoration: const InputDecoration(labelText: 'Potvrzení'),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () async {
              if (_pass.text.length < 8) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Heslo musí mít alespoň 8 znaků')),
                );
                return;
              }
              if (_pass.text != _confirm.text) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Hesla se neshodují')),
                );
                return;
              }
              await state.changePassword(_pass.text);
              _pass.clear();
              _confirm.clear();
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Heslo změněno')),
                );
              }
            },
            child: const Text('Uložit nové heslo'),
          ),
          const Divider(height: 36),
          const Text('Údržba', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              final cleaned = await state.cleanupDuplicates();
              if (!context.mounted) return;
              final total =
                  cleaned.codes + cleaned.credentials + cleaned.licenses;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    total == 0
                        ? 'Žádné duplicity'
                        : 'Smazáno: ${cleaned.codes} kódů, '
                            '${cleaned.credentials} hesel, '
                            '${cleaned.licenses} licencí',
                  ),
                ),
              );
            },
            icon: const Icon(Icons.cleaning_services_outlined),
            label: const Text('Vyčistit duplicitní kódy a hesla'),
          ),
          const SizedBox(height: 16),
          const Text('Export dat a záloha', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: !state.unlocked
                ? null
                : () async {
                    try {
                      final file = await InventoryExport(state.repository!)
                          .buildExcel();
                      final uri = await FilePicker.saveFile(
                        dialogTitle: 'Uložit export dat (Excel)',
                        fileName: file.fileName,
                        bytes: file.bytes,
                        mimeType: file.mimeType,
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            uri == null
                                ? 'Export zrušen'
                                : 'Uloženo: ${uri.path}',
                          ),
                        ),
                      );
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Export selhal: $e')),
                        );
                      }
                    }
                  },
            icon: const Icon(Icons.table_view_outlined),
            label: const Text('Export dat (Excel)'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: !state.unlocked
                ? null
                : () async {
                    try {
                      final file = await InventoryExport(state.repository!)
                          .buildCsvZip();
                      final uri = await FilePicker.saveFile(
                        dialogTitle: 'Uložit export dat (CSV ZIP)',
                        fileName: file.fileName,
                        bytes: file.bytes,
                        mimeType: file.mimeType,
                      );
                      if (!context.mounted) return;
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            uri == null
                                ? 'Export zrušen'
                                : 'Uloženo: ${uri.path}',
                          ),
                        ),
                      );
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(content: Text('Export selhal: $e')),
                        );
                      }
                    }
                  },
            icon: const Icon(Icons.folder_zip_outlined),
            label: const Text('Export dat (CSV ZIP)'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              final vault = state.store.vaultPath;
              if (vault == null || !await File(vault).exists()) return;
              final stamp =
                  DateTime.now().toIso8601String().replaceAll(':', '-');
              final bytes = await File(vault).readAsBytes();
              final uri = await FilePicker.saveFile(
                dialogTitle: 'Uložit zálohu vaultu',
                fileName: 'seznam-backup-$stamp.vault',
                bytes: Uint8List.fromList(bytes),
                mimeType: 'application/octet-stream',
              );
              if (!context.mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                    uri == null ? 'Záloha zrušena' : 'Záloha: ${uri.path}',
                  ),
                ),
              );
            },
            icon: const Icon(Icons.save_alt),
            label: const Text('Uložit kopii vaultu'),
          ),
          const Divider(height: 36),
          const Text('Zabezpečení a hledání', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          ListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Automatický zámek'),
            subtitle: Text(
              'Po nečinnosti: ${state.idleLockMinutes} min',
              style: TextStyle(color: AppTheme.muted(context), fontSize: 13),
            ),
            trailing: DropdownButton<int>(
              value: const [5, 10, 15, 30, 60, 120]
                      .contains(state.idleLockMinutes)
                  ? state.idleLockMinutes
                  : 15,
              underline: const SizedBox.shrink(),
              items: const [
                DropdownMenuItem(value: 5, child: Text('5 min')),
                DropdownMenuItem(value: 10, child: Text('10 min')),
                DropdownMenuItem(value: 15, child: Text('15 min')),
                DropdownMenuItem(value: 30, child: Text('30 min')),
                DropdownMenuItem(value: 60, child: Text('60 min')),
                DropdownMenuItem(value: 120, child: Text('2 hod')),
              ],
              onChanged: (v) {
                if (v != null) state.setIdleLockMinutes(v);
              },
            ),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Hledat i v heslech a tajných polích'),
            subtitle: Text(
              'Pomalejší a citlivější — ve výchozím stavu vypnuto',
              style: TextStyle(color: AppTheme.muted(context), fontSize: 13),
            ),
            value: state.searchSecrets,
            onChanged: !state.unlocked
                ? null
                : (v) => state.setSearchSecrets(v),
          ),
          if (_bioSupported)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text('Odemčení přes $_bioLabel'),
              subtitle: Text(
                _bioEnabled
                    ? 'Heslo je v Keychainu (iOS/macOS) nebo Windows Hello'
                    : 'Face ID / Touch ID / Windows Hello',
                style: TextStyle(color: AppTheme.muted(context), fontSize: 13),
              ),
              value: _bioEnabled,
              onChanged: !state.unlocked
                  ? null
                  : (value) async {
                      final messenger = ScaffoldMessenger.of(context);
                      try {
                        if (value) {
                          await state.enableBiometricUnlock();
                        } else {
                          await state.disableBiometricUnlock();
                        }
                        if (!mounted) return;
                        setState(() => _bioEnabled = value);
                        messenger.showSnackBar(
                          SnackBar(
                            content: Text(
                              value
                                  ? '$_bioLabel zapnuto'
                                  : '$_bioLabel vypnuto',
                            ),
                          ),
                        );
                      } catch (e) {
                        if (!mounted) return;
                        messenger.showSnackBar(
                          SnackBar(content: Text('$e')),
                        );
                      }
                    },
            ),
          const Divider(height: 36),
          const Text('O aplikaci', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(
            _packageInfo == null
                ? 'Seznam'
                : 'Seznam ${_packageInfo!.version} (${_packageInfo!.buildNumber})',
          ),
          const SizedBox(height: 4),
          Text(
            AppMeta.copyright,
            style: TextStyle(color: AppTheme.muted(context), fontSize: 13),
          ),
          const SizedBox(height: 16),
          const Text('Aktualizace', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(
            'macOS a Windows stahují ZIP anonymně z veřejných GitHub Releases '
            '(povinný SHA256SUMS), ověří integritu a nainstalují se. '
            'Repo musí být veřejné a owner shodný s výchozím builde. '
            'iOS jen otevře stránku release.',
            style: TextStyle(color: AppTheme.muted(context), fontSize: 13),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _githubRepo,
            decoration: const InputDecoration(
              labelText: 'GitHub repo',
              hintText: 'owner/seznam',
              helperText: 'Jen stejný GitHub owner jako u výchozího buildu',
            ),
          ),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Kontrolovat aktualizace automaticky'),
            subtitle: Text(
              'Po odemčení vaultu, nejvýše 1× za 24 hodin',
              style: TextStyle(color: AppTheme.muted(context), fontSize: 13),
            ),
            value: _autoUpdate,
            onChanged: (v) async {
              await UpdateChecker.setAutoUpdateEnabled(v);
              if (!mounted) return;
              setState(() => _autoUpdate = v);
            },
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              OutlinedButton(
                onPressed: () async {
                  try {
                    await UpdateChecker.setGithubRepo(_githubRepo.text);
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Repo uloženo')),
                    );
                  } catch (e) {
                    if (!context.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('$e')),
                    );
                  }
                },
                child: const Text('Uložit repo'),
              ),
              const SizedBox(width: 12),
              FilledButton.icon(
                onPressed: () => showUpdateCheckDialog(context),
                icon: const Icon(Icons.system_update_alt),
                label: const Text('Zkontrolovat'),
              ),
            ],
          ),
          const SizedBox(height: 24),
          const Text('Vault', style: TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Text(
            state.savedVaultPath ?? 'Není vybraný',
            style: TextStyle(color: AppTheme.muted(context), fontSize: 13),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () => _changeVault(state),
            icon: const Icon(Icons.folder_open),
            label: const Text('Změnit vault'),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: () async {
              await state.lock();
              if (context.mounted) Navigator.pop(context);
            },
            icon: const Icon(Icons.lock_outline),
            label: const Text('Zamknout vault'),
          ),
        ],
      ),
    );
  }
}
