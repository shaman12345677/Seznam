import 'package:material_ui/material_ui.dart';

Future<bool> confirmDelete(
  BuildContext context, {
  required String title,
  String? message,
}) async {
  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: Text(message ?? 'Tuto akci nelze snadno vrátit zpět.'),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx, false),
          child: const Text('Zrušit'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(
            backgroundColor: Theme.of(ctx).colorScheme.error,
          ),
          onPressed: () => Navigator.pop(ctx, true),
          child: const Text('Smazat'),
        ),
      ],
    ),
  );
  return ok == true;
}

/// Confirm delete, run [delete], then offer SnackBar undo via [undo].
Future<bool> deleteWithUndo(
  BuildContext context, {
  required String confirmTitle,
  String? confirmMessage,
  required String undoLabel,
  required Future<void> Function() delete,
  required Future<void> Function() undo,
  required VoidCallback onChanged,
}) async {
  final ok = await confirmDelete(
    context,
    title: confirmTitle,
    message: confirmMessage,
  );
  if (!ok || !context.mounted) return false;
  await delete();
  onChanged();
  if (!context.mounted) return true;
  final messenger = ScaffoldMessenger.of(context);
  messenger.clearSnackBars();
  messenger.showSnackBar(
    SnackBar(
      content: Text(undoLabel),
      action: SnackBarAction(
        label: 'Zpět',
        onPressed: () async {
          await undo();
          onChanged();
        },
      ),
    ),
  );
  return true;
}
