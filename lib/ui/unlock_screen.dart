import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../vault/vault_store.dart';

class UnlockScreen extends StatefulWidget {
  const UnlockScreen({super.key});

  @override
  State<UnlockScreen> createState() => _UnlockScreenState();
}

class _UnlockScreenState extends State<UnlockScreen> {
  final _password = TextEditingController();
  final _confirm = TextEditingController();
  bool _createMode = false;
  bool _obscure = true;
  String? _selectedDir;
  String? _selectedVault;
  String? _localError;
  bool _biometricAvailable = false;
  bool _biometricEnabled = false;
  String? _biometricVaultPath;
  String _biometricLabel = 'Biometrie';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _prepareBiometrics());
  }

  Future<void> _prepareBiometrics() async {
    final state = context.read<AppState>();
    final supported = await state.biometric.isSupported;
    final enabled = supported && await state.biometric.isEnabled();
    final label = supported ? await state.biometric.label : 'Biometrie';
    final bioPath = await state.biometric.enabledVaultPath();
    if (!mounted) return;
    setState(() {
      _biometricAvailable = supported;
      _biometricEnabled = enabled;
      _biometricVaultPath = bioPath;
      _biometricLabel = label;
    });
    final path = state.savedVaultPath;
    final pathOk = path != null && File(path).existsSync();
    final sameVault = bioPath == null ||
        path == null ||
        p.normalize(bioPath) == p.normalize(path);
    if (enabled &&
        sameVault &&
        !_createMode &&
        !state.biometricAutoTried &&
        (pathOk || Platform.isIOS)) {
      await state.unlockWithBiometrics();
    }
  }

  bool _biometricsMatch(AppState state) {
    if (!_biometricEnabled) return false;
    final path = _selectedVault ?? state.savedVaultPath;
    final saved = _biometricVaultPath;
    if (path == null || saved == null) return path != null;
    return p.normalize(path) == p.normalize(saved);
  }

  Future<void> _pickExistingVault() async {
    final file = await FilePicker.pickFile(
      dialogTitle: 'Vybrat seznam.vault',
      type: FileType.any,
    );
    if (file?.path == null || !mounted) return;
    final picked = file!.path!;
    setState(() {
      _selectedVault = picked;
      _localError = null;
      _createMode = false;
    });
    await context.read<AppState>().setVaultPath(picked);
  }

  @override
  void dispose() {
    _password.dispose();
    _confirm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final hasSaved = state.savedVaultPath != null &&
        File(state.savedVaultPath!).existsSync();

    final brightness = Theme.of(context).brightness;
    return Scaffold(
      body: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: AppTheme.unlockGradient(brightness),
          ),
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 440),
            child: Card(
              margin: const EdgeInsets.all(24),
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      'Seznam',
                      style:
                          Theme.of(context).textTheme.headlineMedium?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: AppTheme.accent(context),
                              ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _createMode
                          ? (Platform.isIOS
                              ? 'Vault dejte do OneDrive přes Files — jen tak funguje sync s Macem'
                              : 'Vytvořte šifrovaný vault ve složce OneDrive / Google Drive')
                          : 'Odemkněte databázi počítačů a uživatelů',
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                            color: AppTheme.muted(context),
                          ),
                    ),
                    const SizedBox(height: 24),
                    if (_createMode) ...[
                      OutlinedButton.icon(
                        onPressed: () async {
                          final uri = await FilePicker.pickDirectory(
                            dialogTitle:
                                'Složka OneDrive / iCloud pro seznam.vault',
                          );
                          if (uri != null) {
                            setState(() => _selectedDir = uri.toFilePath());
                            return;
                          }
                        },
                        icon: const Icon(Icons.cloud_outlined),
                        label: Text(
                          _selectedDir ??
                              (Platform.isIOS
                                  ? 'Vybrat OneDrive ve Files'
                                  : 'Vybrat složku pro vault'),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      if (Platform.isIOS) ...[
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: () async {
                            final ok = await showDialog<bool>(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                title: const Text('Bez cloud sync?'),
                                content: const Text(
                                  'Úložiště aplikace OneDrive nesynchronizuje. '
                                  'Vault zůstane jen v telefonu. '
                                  'Pro sync s Macem vyberte složku OneDrive ve Files.',
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx, false),
                                    child: const Text('Zrušit'),
                                  ),
                                  FilledButton(
                                    onPressed: () => Navigator.pop(ctx, true),
                                    child: const Text('Jen v telefonu'),
                                  ),
                                ],
                              ),
                            );
                            if (ok != true || !mounted) return;
                            final docs =
                                await getApplicationDocumentsDirectory();
                            final dir = Directory(p.join(docs.path, 'seznam'));
                            await dir.create(recursive: true);
                            if (!mounted) return;
                            setState(() => _selectedDir = dir.path);
                          },
                          child: const Text('Jen v telefonu (bez sync)'),
                        ),
                      ],
                    ] else ...[
                      if (hasSaved) ...[
                        Text(
                          _selectedVault ?? state.savedVaultPath!,
                          style: TextStyle(
                            fontSize: 12,
                            color: AppTheme.muted(context),
                          ),
                        ),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: TextButton(
                            onPressed:
                                state.loading ? null : _pickExistingVault,
                            child: const Text('Změnit vault'),
                          ),
                        ),
                      ] else
                        OutlinedButton.icon(
                          onPressed: state.loading ? null : _pickExistingVault,
                          icon: const Icon(Icons.file_open),
                          label: Text(
                            _selectedVault ?? 'Vybrat existující vault',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                    const SizedBox(height: 16),
                    TextField(
                      controller: _password,
                      obscureText: _obscure,
                      autofocus: !(_biometricEnabled && hasSaved),
                      decoration: InputDecoration(
                        labelText: 'Hlavní heslo',
                        suffixIcon: IconButton(
                          onPressed: () =>
                              setState(() => _obscure = !_obscure),
                          icon: Icon(
                            _obscure ? Icons.visibility : Icons.visibility_off,
                          ),
                        ),
                      ),
                      onSubmitted: (_) => _submit(state),
                    ),
                    if (_createMode) ...[
                      const SizedBox(height: 12),
                      TextField(
                        controller: _confirm,
                        obscureText: _obscure,
                        decoration: const InputDecoration(
                          labelText: 'Potvrzení hesla',
                        ),
                        onSubmitted: (_) => _submit(state),
                      ),
                    ],
                    if ((_localError ?? state.error) != null) ...[
                      const SizedBox(height: 12),
                      Text(
                        _localError ?? state.error!,
                        style: const TextStyle(color: Colors.red),
                      ),
                    ],
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: state.loading ? null : () => _submit(state),
                      child: state.loading
                          ? const SizedBox(
                              height: 18,
                              width: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : Text(
                              _createMode ? 'Vytvořit vault' : 'Odemknout',
                            ),
                    ),
                    if (!_createMode &&
                        _biometricAvailable &&
                        _biometricsMatch(state) &&
                        hasSaved) ...[
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: state.loading
                            ? null
                            : () async {
                                setState(() => _localError = null);
                                await state.unlockWithBiometrics();
                              },
                        icon: const Icon(Icons.fingerprint),
                        label: Text('Odemknout přes $_biometricLabel'),
                      ),
                    ],
                    const SizedBox(height: 12),
                    TextButton(
                      onPressed: () => setState(() {
                        _createMode = !_createMode;
                        _localError = null;
                      }),
                      child: Text(
                        _createMode
                            ? 'Mám už vault — odemknout'
                            : 'Vytvořit nový vault',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _submit(AppState state) async {
    final password = _password.text;
    if (password.isEmpty) {
      setState(() => _localError = 'Zadejte heslo');
      return;
    }
    if (_createMode) {
      if (_selectedDir == null) {
        setState(() =>
            _localError = 'Vyberte složku (např. OneDrive/Google Drive)');
        return;
      }
      if (password != _confirm.text) {
        setState(() => _localError = 'Hesla se neshodují');
        return;
      }
      if (password.length < 8) {
        setState(() => _localError = 'Heslo musí mít alespoň 8 znaků');
        return;
      }
      setState(() => _localError = null);
      await state.createVault(_selectedDir!, password);
    } else {
      final path = _selectedVault ?? state.savedVaultPath;
      if (path == null) {
        setState(() => _localError = 'Vyberte vault soubor');
        return;
      }
      var vaultPath = path;
      if (await FileSystemEntity.isDirectory(path)) {
        vaultPath = '$path${Platform.pathSeparator}$vaultFileName';
      }
      setState(() => _localError = null);
      await state.unlock(password, vaultPath: vaultPath);
    }
  }
}
