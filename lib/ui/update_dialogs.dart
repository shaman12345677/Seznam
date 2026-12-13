import 'package:material_ui/material_ui.dart';
import 'package:provider/provider.dart';

import '../state/app_state.dart';
import '../update/update_checker.dart';

Future<void> showUpdateCheckDialog(BuildContext context) async {
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => const AlertDialog(
      content: Row(
        children: [
          SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: 16),
          Expanded(child: Text('Kontroluji aktualizace…')),
        ],
      ),
    ),
  );

  final result = await UpdateChecker.check();
  if (!context.mounted) return;
  Navigator.of(context, rootNavigator: true).pop();

  await presentUpdateResult(context, result, silentIfUpToDate: false);
}

Future<void> presentUpdateResult(
  BuildContext context,
  UpdateCheckResult result, {
  required bool silentIfUpToDate,
}) async {
  if (result.skippedReason != null) {
    if (silentIfUpToDate) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Aktualizace'),
        content: Text(result.skippedReason!),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    return;
  }

  if (result.error != null) {
    if (silentIfUpToDate) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Aktualizace'),
        content: Text(result.error!),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    return;
  }

  final info = result.update!;
  if (!info.isNewer) {
    if (silentIfUpToDate) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Aktualizace'),
        content: Text('Máte aktuální verzi (${info.currentVersion}).'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('OK'),
          ),
        ],
      ),
    );
    return;
  }

  final canApply = info.canAutoApply;
  final open = await showDialog<bool>(
    context: context,
    barrierDismissible: !info.mandatory,
    builder: (ctx) => AlertDialog(
      title: Text(
        info.mandatory
            ? 'Povinná aktualizace ${info.latestVersion}'
            : 'Nová verze ${info.latestVersion}',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Nainstalovaná: ${info.currentVersion}'),
          if (info.mandatory) ...[
            const SizedBox(height: 8),
            const Text('Tuto verzi je potřeba nainstalovat pro další práci.'),
          ],
          if (canApply) ...[
            const SizedBox(height: 8),
            const Text(
              'Aplikace stáhne ZIP anonymně z veřejných GitHub Releases, '
              'ověří povinný SHA256SUMS (a na macOS codesign), nahradí se '
              'a znovu spustí. Vault se předtím uloží.',
            ),
          ] else ...[
            const SizedBox(height: 8),
            const Text(
              'Automatická instalace není dostupná (chybí ZIP/SHA256SUMS '
              'nebo platforma nepodporuje). Otevřeme stránku release.',
            ),
          ],
          if (info.notes != null && info.notes!.trim().isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(info.notes!),
          ],
        ],
      ),
      actions: [
        if (!info.mandatory)
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Později'),
          ),
        FilledButton(
          onPressed: () => Navigator.pop(ctx, true),
          child: Text(canApply ? 'Aktualizovat teď' : 'Stáhnout'),
        ),
      ],
    ),
  );

  if (open != true && !info.mandatory) return;
  if (!context.mounted) return;

  if (!canApply) {
    final url = info.releasePageUrl ?? info.downloadUrl;
    await UpdateChecker.openDownload(url);
    if (context.mounted) {
      context.read<AppState>().clearPendingUpdate();
    }
    return;
  }

  await _applyUpdate(context, info);
}

Future<void> _applyUpdate(BuildContext context, UpdateInfo info) async {
  showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => const AlertDialog(
      content: Row(
        children: [
          SizedBox(
            width: 28,
            height: 28,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          SizedBox(width: 16),
          Expanded(child: Text('Stahuji a připravuji aktualizaci…')),
        ],
      ),
    ),
  );

  final state = context.read<AppState>();
  try {
    if (state.unlocked) {
      await state.forcePersist();
    }
    await UpdateChecker.downloadAndApply(info);
    // Normally exits the process.
  } catch (e) {
    if (context.mounted) {
      Navigator.of(context, rootNavigator: true).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Aktualizace selhala: $e')),
      );
    }
  }
}
