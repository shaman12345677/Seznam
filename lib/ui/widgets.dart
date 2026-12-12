import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/app_theme.dart';

Timer? _clipboardClearTimer;

/// Kopíruje text a u citlivých hodnot po [clearAfter] schránku vymaže.
Future<void> copyToClipboard(
  BuildContext context,
  String text, {
  bool sensitive = false,
  Duration clearAfter = const Duration(seconds: 45),
}) async {
  final value = text.trim();
  if (value.isEmpty) return;
  await Clipboard.setData(ClipboardData(text: value));
  _clipboardClearTimer?.cancel();
  if (sensitive) {
    _clipboardClearTimer = Timer(clearAfter, () async {
      final current = await Clipboard.getData(Clipboard.kTextPlain);
      if (current?.text == value) {
        await Clipboard.setData(const ClipboardData(text: ''));
      }
    });
  }
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          sensitive
              ? 'Zkopírováno (schránka se vymaže za ${clearAfter.inSeconds}s)'
              : 'Zkopírováno',
        ),
      ),
    );
  }
}

class SecretRow extends StatefulWidget {
  const SecretRow({
    super.key,
    required this.label,
    this.username,
    required this.secret,
    this.onEdit,
    this.onDelete,
  });

  final String label;
  final String? username;
  final String secret;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  @override
  State<SecretRow> createState() => _SecretRowState();
}

class _SecretRowState extends State<SecretRow> {
  bool _visible = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(widget.label),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.username != null && widget.username!.isNotEmpty)
            Text(
              widget.username!,
              style: TextStyle(color: scheme.primary),
            ),
          Text(
            _visible ? widget.secret : '••••••••',
            style: const TextStyle(fontFamily: 'Menlo', fontSize: 13),
          ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: _visible ? 'Skrýt' : 'Zobrazit',
            onPressed: () => setState(() => _visible = !_visible),
            icon: Icon(_visible ? Icons.visibility_off : Icons.visibility),
          ),
          if (widget.username != null && widget.username!.isNotEmpty)
            IconButton(
              tooltip: 'Kopírovat uživatele',
              onPressed: () => copyToClipboard(context, widget.username!),
              icon: const Icon(Icons.person_outline),
            ),
          IconButton(
            tooltip: 'Kopírovat',
            onPressed: () =>
                copyToClipboard(context, widget.secret, sensitive: true),
            icon: const Icon(Icons.copy),
          ),
          if (widget.onEdit != null)
            IconButton(
              tooltip: 'Upravit',
              onPressed: widget.onEdit,
              icon: const Icon(Icons.edit_outlined),
            ),
          if (widget.onDelete != null)
            IconButton(
              tooltip: 'Smazat',
              onPressed: widget.onDelete,
              icon: const Icon(Icons.delete_outline),
            ),
        ],
      ),
    );
  }
}

class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
    this.leading,
  });

  final String title;
  final Widget child;
  final Widget? trailing;
  final Widget? leading;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                ?leading,
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          color: AppTheme.accent(context),
                        ),
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 8),
            child,
          ],
        ),
      ),
    );
  }
}

class InfoLine extends StatelessWidget {
  const InfoLine(this.label, this.value, {super.key, this.copyable = true});

  final String label;
  final String? value;
  final bool copyable;

  @override
  Widget build(BuildContext context) {
    if (value == null || value!.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 110,
            child: Text(
              label,
              style: TextStyle(color: AppTheme.muted(context)),
            ),
          ),
          Expanded(
            child: SelectableText(
              value!,
              style: const TextStyle(fontWeight: FontWeight.w500),
            ),
          ),
          if (copyable)
            IconButton(
              tooltip: 'Kopírovat',
              visualDensity: VisualDensity.compact,
              onPressed: () => copyToClipboard(context, value!),
              icon: const Icon(Icons.copy, size: 18),
            ),
        ],
      ),
    );
  }
}

class MutedText extends StatelessWidget {
  const MutedText(this.text, {super.key});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(text, style: TextStyle(color: AppTheme.muted(context)));
  }
}
