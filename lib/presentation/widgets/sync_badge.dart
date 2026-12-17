import 'package:flutter/material.dart';

import '../../domain/entities/contact.dart';

/// Small badge for a contact's sync state: green check, amber Pending, red Failed.
class SyncBadge extends StatelessWidget {
  const SyncBadge({super.key, required this.status});

  final SyncStatus status;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    switch (status) {
      case SyncStatus.synced:
        return Tooltip(
          message: 'Synced',
          child: Icon(
            Icons.check_circle,
            size: 18,
            color: Colors.green.shade600,
            semanticLabel: 'Synced',
          ),
        );
      case SyncStatus.pending:
        return _Label(
          text: 'Pending',
          background: Colors.amber.shade100,
          foreground: Colors.amber.shade900,
        );
      case SyncStatus.failed:
        return _Label(
          text: 'Failed',
          background: colors.errorContainer,
          foreground: colors.onErrorContainer,
        );
    }
  }
}

/// Tiny rounded label used for Pending and Failed.
class _Label extends StatelessWidget {
  const _Label({
    required this.text,
    required this.background,
    required this.foreground,
  });

  final String text;
  final Color background;
  final Color foreground;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          color: foreground,
          fontSize: 11,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
