import 'package:flutter/foundation.dart';

import 'vault.dart';

/// The owner's first name and this device's name, kept in the vault.
class Profile {
  Profile._();

  static const _key = 'profile';

  /// Empty until the owner gives it.
  static String name = '';

  static String deviceName = defaultDeviceName;

  static String get defaultDeviceName =>
      defaultTargetPlatform == TargetPlatform.android ? 'My phone' : 'My computer';

  static Future<void> load() async {
    final m = await Vault.readMeta(_key);
    if (m is! Map) return;
    name = m['name'] as String? ?? '';
    final d = (m['device'] as String? ?? '').trim();
    deviceName = d.isEmpty ? defaultDeviceName : d;
  }

  static Future<void> save() => Vault.saveMeta(_key, {'name': name, 'device': deviceName});

  /// "Good morning, Omkar" or "Good evening".
  static String greeting([DateTime? now]) {
    final h = (now ?? DateTime.now()).hour;
    final part = h < 12 ? 'Good morning' : (h < 17 ? 'Good afternoon' : 'Good evening');
    return name.trim().isEmpty ? part : '$part, ${name.trim()}';
  }
}
