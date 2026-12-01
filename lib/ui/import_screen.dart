import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../import/importers.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';

class ImportScreen extends StatefulWidget {
  const ImportScreen({super.key});

  @override
  State<ImportScreen> createState() => _ImportScreenState();
}

class _ImportScreenState extends State<ImportScreen> {
  final _files = <String>[];
  String? _status;
  ImportResult? _preview;
  bool _busy = false;

  Future<void> _runPreview() async {
    if (_files.isEmpty) return;
    setState(() {
      _busy = true;
      _preview = null;
      _status = 'Počítám náhled…';
    });
    try {
      final preview =
          await context.read<AppState>().previewImport(_files);
      setState(() {
        _preview = preview;
        _status = null;
      });
    } catch (e) {
      setState(() {
        _preview = null;
        _status = 'Náhled selhal: $e';
      });
    } finally {
      setState(() => _busy = false);
    }
  }

  Future<void> _confirmAndImport() async {
    if (_files.isEmpty) return;
    final state = context.read<AppState>();

    setState(() {
      _busy = true;
      _status = 'Počítám náhled…';
    });
    ImportResult? preview;
    try {
      preview = await state.previewImport(_files);
    } catch (e) {
      setState(() {
        _busy = false;
        _status = 'Náhled selhal: $e';
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _busy = false;
      _preview = preview;
      _status = null;
    });

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Spustit import?'),
        content: SizedBox(
          width: 420,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                preview!.summary,
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              if (preview.messages.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text(
                  preview.messages.join('\n'),
                  style: TextStyle(color: AppTheme.muted(ctx), fontSize: 13),
                ),
              ],
              const SizedBox(height: 12),
              Text(
                'Změny se zapíší do vaultu. Duplicity se po importu vyčistí.',
                style: TextStyle(color: AppTheme.muted(ctx), fontSize: 13),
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
            child: const Text('Importovat'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;

    setState(() {
      _busy = true;
      _status = 'Importuji…';
    });
    try {
      final result = await state.importFiles(_files);
      setState(() {
        _preview = null;
        _status = result.summary;
        if (result.messages.isNotEmpty) {
          _status = '${result.summary}\n${result.messages.join('\n')}';
        }
      });
    } catch (e) {
      setState(() => _status = 'Chyba: $e');
    } finally {
      setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Import dat')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          const Text(
            'Vyberte zdrojové soubory (TXT/XLSX/CSV). Podporováno: kody cipu.txt, '
            'kody skolka-Admin-Pc.xlsx, číslovací_plán.xlsx, mac.txt, Office - Pc.xlsx, inventura.',
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _busy
                ? null
                : () async {
                    final result = await FilePicker.pickFiles(
                      type: FileType.custom,
                      allowedExtensions: ['txt', 'xlsx', 'xls', 'csv'],
                    );
                    setState(() {
                      for (final f in result) {
                        if (f.path != null && !_files.contains(f.path)) {
                          _files.add(f.path!);
                        }
                      }
                      _preview = null;
                    });
                    if (_files.isNotEmpty) await _runPreview();
                  },
            icon: const Icon(Icons.attach_file),
            label: const Text('Přidat soubory'),
          ),
          const SizedBox(height: 16),
          ..._files.map(
            (f) => Card(
              child: ListTile(
                title: Text(f.split('/').last),
                subtitle: Text(f, maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: _busy
                      ? null
                      : () async {
                          setState(() {
                            _files.remove(f);
                            _preview = null;
                          });
                          if (_files.isNotEmpty) await _runPreview();
                        },
                ),
              ),
            ),
          ),
          if (_preview != null) ...[
            const SizedBox(height: 16),
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Náhled (zatím neuloženo)',
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _preview!.summary,
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    if (_preview!.messages.isNotEmpty) ...[
                      const SizedBox(height: 8),
                      Text(
                        _preview!.messages.join('\n'),
                        style: TextStyle(
                          color: AppTheme.muted(context),
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 20),
          FilledButton(
            onPressed: _busy || _files.isEmpty ? null : _confirmAndImport,
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Text('Spustit import'),
          ),
          if (_status != null) ...[
            const SizedBox(height: 16),
            Card(
              color: Theme.of(context).colorScheme.primaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(_status!),
              ),
            ),
          ],
        ],
      ),
    );
  }
}
