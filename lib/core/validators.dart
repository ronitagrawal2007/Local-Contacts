// Pure form validators: return null when valid, otherwise the error text.

/// Name must be non-empty after trimming and at most 60 characters.
String? validName(String? value) {
  final trimmed = (value ?? '').trim();
  if (trimmed.isEmpty) return 'Name is required.';
  if (trimmed.length > 60) return 'Name must be 60 characters or fewer.';
  return null;
}

/// Simple email shape: something@something.something, no spaces.
String? validEmail(String? value) {
  final trimmed = (value ?? '').trim();
  if (trimmed.isEmpty) return 'Email is required.';
  if (!RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(trimmed)) {
    return 'Enter a valid email address.';
  }
  return null;
}

/// Phone allows a leading +, digits and spaces, with 7 to 15 digits total.
String? validPhone(String? value) {
  final trimmed = (value ?? '').trim();
  if (trimmed.isEmpty) return 'Phone is required.';
  if (!RegExp(r'^\+?[0-9 ]+$').hasMatch(trimmed)) {
    return 'Phone can contain only digits, spaces and a leading +.';
  }
  final digitCount = trimmed.replaceAll(RegExp(r'[^0-9]'), '').length;
  if (digitCount < 7 || digitCount > 15) {
    return 'Phone must have 7 to 15 digits.';
  }
  return null;
}
