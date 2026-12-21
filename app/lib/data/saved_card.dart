import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

/// A payment card kept on this phone only, so booking a show doesn't mean
/// fetching the card from a wallet: its number, expiry and the name on it,
/// in the phone's own encrypted store (Keystore on Android, Keychain on
/// iPhone), opened with a fingerprint, face or the phone's lock code each
/// time it's used. Never the CVV, never sent anywhere: booking_screen.dart
/// writes it into the payment page in front of the person, or copies it.
class SavedCard extends ChangeNotifier {
  SavedCard._(this._store, this._last4, this._brand);

  static const _numberKey = 'card_number';
  static const _expiryKey = 'card_expiry';
  static const _nameKey = 'card_name';
  // What Settings shows without unlocking: the last 4 digits and the brand.
  static const _last4Key = 'card_last4';
  static const _brandKey = 'card_brand';

  static SavedCard? _instance;

  /// Swapped in tests.
  @visibleForTesting
  static FlutterSecureStorage store = const FlutterSecureStorage();

  /// Swapped in tests: asks for the fingerprint, face or lock code.
  @visibleForTesting
  static Future<bool> Function(String reason) authenticate = _authenticate;

  static Future<SavedCard> load() async {
    if (_instance != null) return _instance!;
    String? last4;
    String? brand;
    try {
      last4 = await store.read(key: _last4Key);
      brand = await store.read(key: _brandKey);
    } catch (_) {}
    return _instance = SavedCard._(store, last4, brand);
  }

  @visibleForTesting
  static void reset() => _instance = null;

  final FlutterSecureStorage _store;
  String? _last4;
  String? _brand;

  bool get saved => _last4 != null;
  String? get last4 => _last4;
  String? get brand => _brand;

  /// "Visa •••• 4242", for showing without unlocking.
  String? get label =>
      _last4 == null ? null : '${_brand ?? 'Card'} •••• $_last4';

  /// Saves the card after the phone's owner proves it's them. False if they
  /// didn't, or the phone has no lock to prove it with.
  Future<bool> save({
    required String number,
    required String expiry,
    String name = '',
  }) async {
    final digits = number.replaceAll(RegExp(r'\D'), '');
    final exp = parseExpiry(expiry);
    if (!luhn(digits) || exp == null) return false;
    if (!await authenticate('احفظ الكارت على الموبايل')) return false;
    await _store.write(key: _numberKey, value: digits);
    await _store.write(key: _expiryKey, value: '${exp.$1}/${exp.$2}');
    await _store.write(key: _nameKey, value: name.trim());
    await _store.write(
      key: _last4Key,
      value: digits.substring(digits.length - 4),
    );
    await _store.write(key: _brandKey, value: brandOf(digits));
    _last4 = digits.substring(digits.length - 4);
    _brand = brandOf(digits);
    notifyListeners();
    return true;
  }

  Future<void> forget() async {
    for (final k in [_numberKey, _expiryKey, _nameKey, _last4Key, _brandKey]) {
      await _store.delete(key: k);
    }
    _last4 = null;
    _brand = null;
    notifyListeners();
  }

  /// The card, once its owner proves it's them; null otherwise.
  Future<CardDetails?> unlock() async {
    if (!saved || !await authenticate('استخدم الكارت اللي حفظته')) return null;
    final number = await _store.read(key: _numberKey);
    final expiry = parseExpiry(await _store.read(key: _expiryKey) ?? '');
    if (number == null || expiry == null) return null;
    return CardDetails(
      number: number,
      month: expiry.$1,
      year: expiry.$2,
      name: await _store.read(key: _nameKey) ?? '',
    );
  }
}

class CardDetails {
  const CardDetails({
    required this.number,
    required this.month,
    required this.year,
    required this.name,
  });

  final String number;

  /// Two digits each: '07', '29'.
  final String month;
  final String year;
  final String name;

  String get expiry => '$month/$year';

  /// What the payment page script gets (booking_screen.dart).
  Map<String, String> toFill() => {
    'number': number,
    'month': month,
    'year': year,
    'year4': '20$year',
    'expiry': expiry,
    'name': name,
  };
}

/// "07/29", "7/2029", "0729" → ('07', '29'); null if it isn't a month and year.
(String, String)? parseExpiry(String s) {
  final m = RegExp(r'^\s*(\d{1,2})\s*/?\s*(\d{2}|\d{4})\s*$').firstMatch(s);
  if (m == null) return null;
  final month = int.parse(m[1]!);
  if (month < 1 || month > 12) return null;
  final year = m[2]!.length == 4 ? m[2]!.substring(2) : m[2]!;
  return (month.toString().padLeft(2, '0'), year);
}

/// The check digit every card number carries: catches a mistyped digit.
bool luhn(String digits) {
  if (!RegExp(r'^\d{12,19}$').hasMatch(digits)) return false;
  var sum = 0;
  for (var i = 0; i < digits.length; i++) {
    var d = digits.codeUnitAt(digits.length - 1 - i) - 48;
    if (i.isOdd) {
      d *= 2;
      if (d > 9) d -= 9;
    }
    sum += d;
  }
  return sum % 10 == 0;
}

String brandOf(String digits) {
  if (digits.startsWith('4')) return 'Visa';
  if (RegExp(r'^(5[1-5]|2[2-7])').hasMatch(digits)) return 'Mastercard';
  if (RegExp(r'^3[47]').hasMatch(digits)) return 'Amex';
  return 'Card';
}

Future<bool> _authenticate(String reason) async {
  final auth = LocalAuthentication();
  try {
    // Fingerprint or face, or the phone's PIN, pattern or password.
    if (!await auth.isDeviceSupported()) return false;
    return await auth.authenticate(localizedReason: reason);
  } on PlatformException {
    return false;
  } on LocalAuthException {
    return false;
  }
}
