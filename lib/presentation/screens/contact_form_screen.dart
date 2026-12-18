import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/validators.dart';
import '../../domain/entities/contact.dart';
import '../providers/contact_detail_providers.dart';
import '../providers/contact_form_providers.dart';
import '../providers/sync_controller.dart';

/// Create (/contact/new) or edit (/contact/:id/edit) form.
/// Passing no contactId creates a new contact.
class ContactFormScreen extends ConsumerStatefulWidget {
  const ContactFormScreen({super.key, this.contactId});

  final int? contactId;

  @override
  ConsumerState<ContactFormScreen> createState() => _ContactFormScreenState();
}

class _ContactFormScreenState extends ConsumerState<ContactFormScreen> {
  final GlobalKey<FormState> _formKey = GlobalKey<FormState>();
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _phoneController = TextEditingController();

  Contact? _existing;
  bool _notFound = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final id = widget.contactId;
    if (id == null) return;

    // Hive reads are synchronous, so edit fields are ready on the first frame.
    final existing = ref.read(getContactByIdProvider).execute(id);
    if (existing == null) {
      _notFound = true;
      return;
    }
    _existing = existing;
    _nameController.text = existing.name;
    _emailController.text = existing.email;
    _phoneController.text = existing.phone;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    // Blocks a second tap while the first save is still writing.
    if (_saving) return;
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    final existing = _existing;
    final draft = Contact(
      // Ignored by createContact for new rows; preserved for edits.
      id: existing?.id ?? 0,
      name: _nameController.text.trim(),
      email: _emailController.text.trim(),
      phone: _phoneController.text.trim(),
      avatar: existing?.avatar ?? '',
      syncStatus: existing?.syncStatus ?? SyncStatus.synced,
    );

    try {
      if (existing == null) {
        await ref.read(createContactProvider).execute(draft);
      } else {
        await ref.read(updateContactProvider).execute(draft);
      }
      if (!mounted) return;
      ref.read(syncControllerProvider.notifier).scheduleFlush();
      _leaveForm();
    } catch (_) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not save contact. Try again.')),
      );
    }
  }

  /// Pop back to the list, or go home when this route was opened directly.
  void _leaveForm() {
    if (context.canPop()) {
      context.pop();
    } else {
      context.go('/');
    }
  }

  @override
  Widget build(BuildContext context) {
    final isEdit = widget.contactId != null;

    return Scaffold(
      appBar: AppBar(title: Text(isEdit ? 'Edit contact' : 'New contact')),
      body: _notFound
          ? _buildNotFound(context)
          : Form(
              key: _formKey,
              autovalidateMode: AutovalidateMode.onUserInteraction,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  TextFormField(
                    controller: _nameController,
                    validator: validName,
                    textCapitalization: TextCapitalization.words,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Name',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _emailController,
                    validator: validEmail,
                    keyboardType: TextInputType.emailAddress,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Email',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _phoneController,
                    validator: validPhone,
                    keyboardType: TextInputType.phone,
                    textInputAction: TextInputAction.done,
                    decoration: const InputDecoration(
                      labelText: 'Phone',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: _saving ? null : _save,
                    icon: _saving
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.save_outlined),
                    label: Text(_saving ? 'Saving...' : 'Save'),
                  ),
                ],
              ),
            ),
    );
  }

  /// Safe fallback when an edit route points to a missing contact.
  Widget _buildNotFound(BuildContext context) {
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
              onPressed: _leaveForm,
              icon: const Icon(Icons.arrow_back),
              label: const Text('Back'),
            ),
          ],
        ),
      ),
    );
  }
}
