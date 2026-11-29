import 'package:shared_preferences/shared_preferences.dart';

import '../services/contact_picker_service.dart';
import '../services/khata_sharing_service.dart';
import '../services/storage_backup_service.dart';

/// Shared contact book used by every person/vendor picker in KHATA.
class SavedContactService {
  static String _normalizedPhone(String value) =>
      KhataSharingService.normalizePhone(value);

  /// Migrate names saved by the older Kua-only list into the shared
  /// contacts collection before any screen displays its saved-person dropdown.
  static Future<void> migrateLegacyKuaPeople(
    StorageBackupService storage,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    final legacyNames = prefs.getStringList('kua_saved_people') ?? [];
    for (final name in legacyNames) {
      if (name.trim().isNotEmpty) {
        await save(storage, name: name.trim());
      }
    }
  }

  static Future<Map<String, dynamic>?> pickAndSave(
    StorageBackupService storage, {
    String contactType = 'SAVED_PERSON',
  }) async {
    final picked = await ContactPickerService.pickPhoneContact();
    if (picked == null) return null;
    return save(
      storage,
      name: (picked['name'] ?? '').trim(),
      phone: (picked['phone'] ?? '').trim(),
      contactType: contactType,
    );
  }

  static Future<Map<String, dynamic>> save(
    StorageBackupService storage, {
    required String name,
    String phone = '',
    String contactType = 'SAVED_PERSON',
  }) async {
    final cleanName = name.trim();
    final cleanPhone = phone.trim();
    if (cleanName.isEmpty) {
      throw ArgumentError('Contact name cannot be empty');
    }

    final normalized = _normalizedPhone(cleanPhone);
    final existing = storage.records('contacts').where((contact) {
      final existingPhone = (contact['phone'] ?? '').toString();
      if (normalized.isNotEmpty && existingPhone.trim().isNotEmpty) {
        return _normalizedPhone(existingPhone) == normalized;
      }
      return cleanPhone.isEmpty &&
          (contact['name'] ?? '').toString().trim().toLowerCase() ==
              cleanName.toLowerCase();
    }).toList();

    if (existing.isNotEmpty) {
      return Map<String, dynamic>.from(existing.first);
    }

    final now = DateTime.now();
    final record = <String, dynamic>{
      'id': now.microsecondsSinceEpoch.toString(),
      'name': cleanName,
      'phone': cleanPhone,
      'date': now.toIso8601String(),
      'contactType': contactType,
    };
    await storage.addRecord('contacts', record);
    return record;
  }
}
