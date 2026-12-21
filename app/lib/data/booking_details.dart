import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The name, email and phone a booking site asks for, typed once so the
/// in-app booking page (booking_screen.dart) can fill them in. Kept on this
/// phone only: not in the settings backup, never sent to our server. No card
/// details: the person types those on the cinema's payment page.
class BookingDetails extends ChangeNotifier {
  BookingDetails._(this._store, this.name, this.email, this.phone);

  static const _nameKey = 'booking_name';
  static const _emailKey = 'booking_email';
  static const _phoneKey = 'booking_phone';

  static BookingDetails? _instance;

  static Future<BookingDetails> load() async {
    if (_instance != null) return _instance!;
    SharedPreferences? store;
    try {
      store = await SharedPreferences.getInstance();
    } catch (_) {}
    return _instance = BookingDetails._(
      store,
      store?.getString(_nameKey) ?? '',
      store?.getString(_emailKey) ?? '',
      store?.getString(_phoneKey) ?? '',
    );
  }

  final SharedPreferences? _store;
  String name;
  String email;
  String phone;

  bool get isEmpty => name.isEmpty && email.isEmpty && phone.isEmpty;

  Future<void> save({
    required String name,
    required String email,
    required String phone,
  }) async {
    this.name = name.trim();
    this.email = email.trim();
    this.phone = phone.trim();
    await Future.wait([
      for (final (key, value) in [
        (_nameKey, this.name),
        (_emailKey, this.email),
        (_phoneKey, this.phone),
      ])
        if (_store != null)
          value.isEmpty ? _store.remove(key) : _store.setString(key, value),
    ]);
    notifyListeners();
  }

  /// What the page script gets: the name split for sites that ask for first
  /// and last name apart.
  Map<String, String> toFill() {
    final parts = name.split(RegExp(r'\s+')).where((p) => p.isNotEmpty);
    return {
      'name': name,
      'first': parts.isEmpty ? '' : parts.first,
      'last': parts.length < 2 ? '' : parts.skip(1).join(' '),
      'email': email,
      'phone': localPhone(phone),
      'phoneIntl': intlPhone(phone),
    };
  }
}

/// [phone] as digits only, an Egyptian number without its country code
/// (01001234567): a number field takes nothing else.
String localPhone(String phone) {
  final p = intlPhone(phone);
  if (p.startsWith('+20')) return '0${p.substring(3)}';
  return p.replaceAll(RegExp(r'\D'), '');
}

/// [phone] with its country code (+201001234567), for forms that want one:
/// an Egyptian 01… number gets +20, 00… becomes +.
String intlPhone(String phone) {
  final p = phone.replaceAll(RegExp(r'[\s\-()]'), '');
  if (p.isEmpty || p.startsWith('+')) return p;
  if (p.startsWith('00')) return '+${p.substring(2)}';
  if (p.startsWith('0')) return '+20${p.substring(1)}';
  if (p.startsWith('20') && p.length == 12) return '+$p';
  return p;
}
