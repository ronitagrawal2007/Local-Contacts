import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../domain/entities/contact.dart';
import '../providers/contact_detail_providers.dart';

/// Shows one cached contact; refreshes synced rows from the API after frame 1.
class ContactDetailScreen extends ConsumerStatefulWidget {
  const ContactDetailScreen({super.key, required this.contactId});

  final int contactId;

  @override
  ConsumerState<ContactDetailScreen> createState() =>
      _ContactDetailScreenState();
}

class _ContactDetailScreenState extends ConsumerState<ContactDetailScreen> {
  Contact? _contact;

  @override
  void initState() {
    super.initState();
    // Hive reads are synchronous, so the first frame already has cached data.
    _contact = ref.read(getContactByIdProvider).execute(widget.contactId);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshIfSynced();
    });
  }

  Future<void> _refreshIfSynced() async {
    final cached = _contact;
    if (!mounted || cached == null || cached.syncStatus != SyncStatus.synced) {
      return;
    }

    final refreshed = await ref
        .read(refreshContactProvider)
        .execute(widget.contactId);
    if (!mounted || refreshed == null) return;
    setState(() => _contact = refreshed);
  }

  @override
  Widget build(BuildContext context) {
    final contact = _contact;

    return Scaffold(
      appBar: AppBar(title: const Text('Contact details')),
      body: contact == null
          ? const _NotFoundView()
          : _ContactDetails(contact: contact),
    );
  }
}

/// Safe fallback when the id is not saved in Hive.
class _NotFoundView extends StatelessWidget {
  const _NotFoundView();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.person_off_outlined,
              size: 56,
              color: Theme.of(context).colorScheme.outline,
            ),
            const SizedBox(height: 16),
            Text(
              'Contact not found',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () {
                // Deep links have no back stack, so go home instead.
                if (context.canPop()) {
                  context.pop();
                } else {
                  context.go('/');
                }
              },
              icon: const Icon(Icons.arrow_back),
              label: const Text('Back'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Scrollable detail body with avatar, name, status, email and phone.
class _ContactDetails extends StatelessWidget {
  const _ContactDetails({required this.contact});

  final Contact contact;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return SingleChildScrollView(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(child: _Avatar(contact: contact)),
              const SizedBox(height: 20),
              Text(
                _orDash(contact.name),
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: textTheme.headlineSmall,
              ),
              const SizedBox(height: 12),
              Center(
                child: Chip(label: Text(contact.syncStatus.label)),
              ),
              const SizedBox(height: 24),
              _InfoRow(
                icon: Icons.email_outlined,
                label: 'Email',
                value: _orDash(contact.email),
              ),
              const SizedBox(height: 16),
              _InfoRow(
                icon: Icons.phone_outlined,
                label: 'Phone',
                value: _orDash(contact.phone),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Big network avatar with initials when there is no image or it fails.
class _Avatar extends StatelessWidget {
  const _Avatar({required this.contact});

  final Contact contact;

  @override
  Widget build(BuildContext context) {
    final fallback = Text(
      _initials(contact.name),
      style: Theme.of(context).textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
    );
    final avatarUrl = contact.avatar.trim();

    return CircleAvatar(
      radius: 56,
      backgroundColor: Theme.of(context).colorScheme.primaryContainer,
      child: avatarUrl.isEmpty
          ? fallback
          : ClipOval(
              child: Image.network(
                avatarUrl,
                width: 112,
                height: 112,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) {
                  return Center(child: fallback);
                },
              ),
            ),
    );
  }
}

/// Icon + label + value row that wraps long values inside the screen width.
class _InfoRow extends StatelessWidget {
  const _InfoRow({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: textTheme.labelMedium),
              const SizedBox(height: 2),
              Text(value, style: textTheme.bodyLarge, softWrap: true),
            ],
          ),
        ),
      ],
    );
  }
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

  return words
      .take(2)
      .map((word) => word[0].toUpperCase())
      .join();
}
