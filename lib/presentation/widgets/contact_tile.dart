import 'package:flutter/material.dart';

import '../../domain/entities/contact.dart';
import 'sync_badge.dart';

/// One row in the contacts list: avatar, full name, email and phone.
class ContactTile extends StatelessWidget {
  const ContactTile({super.key, required this.contact, required this.onTap});

  final Contact contact;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      leading: _buildAvatar(context),
      title: Text(
        _orDash(contact.name),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            _orDash(contact.email),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          Text(
            _orDash(contact.phone),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
      isThreeLine: true,
      trailing: SyncBadge(status: contact.syncStatus),
    );
  }

  /// Network avatar with a coloured initials circle when it cannot load.
  Widget _buildAvatar(BuildContext context) {
    final initials = _initials(contact.name);
    final fallback = Text(
      initials,
      style: const TextStyle(fontWeight: FontWeight.w600),
    );
    final avatarUrl = contact.avatar.trim();

    return CircleAvatar(
      radius: 24,
      backgroundColor: Theme.of(context).colorScheme.primaryContainer,
      child: avatarUrl.isEmpty
          ? fallback
          : ClipOval(
              child: Image.network(
                avatarUrl,
                width: 48,
                height: 48,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) {
                  return Center(child: fallback);
                },
              ),
            ),
    );
  }

  /// Missing or blank fields are shown as a dash, never as an empty gap.
  String _orDash(String value) {
    return value.trim().isEmpty ? '—' : value;
  }

  /// First letters of up to two name words, e.g. "Emily Johnson" -> "EJ".
  String _initials(String name) {
    final words = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    if (words.isEmpty) return '?';

    return words.take(2).map((word) => word[0].toUpperCase()).join();
  }
}
