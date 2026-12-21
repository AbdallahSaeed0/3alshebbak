import 'package:shebbak/screens/card_sheet.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shebbak/data/saved_card.dart';

void main() {
  group('expiry field', () {
    final f = ExpiryFormatter();
    test('the slash comes after the month', () {
      expect(_type(f, '', '0').text, '0');
      expect(_type(f, '0', '07').text, '07/');
      expect(_type(f, '07/', '07/2').text, '07/2');
      expect(_type(f, '07/2', '07/29').text, '07/29');
      expect(_type(f, '07/29', '07/291').text, '07/29');
    });
    test('a month of 2-9 is padded', () {
      expect(_type(f, '', '7').text, '07/');
    });
    test('backspace takes the slash away', () {
      expect(_type(f, '07/', '07').text, '0');
    });
    test('pasted text is cleaned', () {
      expect(_type(f, '', '12/2030').text, '12/30');
    });
  });
  test('card number groups of four', () {
    final f = CardNumberFormatter();
    expect(_type(f, '', '4242424242424242').text, '4242 4242 4242 4242');
    expect(_type(f, '4242', '42424').text, '4242 4');
  });

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    SavedCard.reset();
  });

  test('card numbers carry their check digit', () {
    expect(luhn('4242424242424242'), isTrue);
    expect(luhn('4242424242424241'), isFalse);
    expect(luhn('4242'), isFalse);
    expect(brandOf('4242424242424242'), 'Visa');
    expect(brandOf('5555555555554444'), 'Mastercard');
  });

  test('expiry in the ways people write it', () {
    expect(parseExpiry('07/29'), ('07', '29'));
    expect(parseExpiry('7/2029'), ('07', '29'));
    expect(parseExpiry('0729'), ('07', '29'));
    expect(parseExpiry('13/29'), isNull);
    expect(parseExpiry('July'), isNull);
  });

  test('saving and using the card asks for the owner each time', () async {
    final asked = <String>[];
    var allow = true;
    SavedCard.authenticate = (reason) async {
      asked.add(reason);
      return allow;
    };
    final card = await SavedCard.load();
    expect(card.saved, isFalse);
    expect(
      await card.save(
        number: '4242 4242 4242 4242',
        expiry: '7/29',
        name: 'OMAR ALI',
      ),
      isTrue,
    );
    expect(card.label, 'Visa •••• 4242');

    final details = await card.unlock();
    expect(details!.toFill(), {
      'number': '4242424242424242',
      'month': '07',
      'year': '29',
      'year4': '2029',
      'expiry': '07/29',
      'name': 'OMAR ALI',
    });
    expect(asked, hasLength(2));

    allow = false;
    expect(await card.unlock(), isNull);
    expect(
      await card.save(number: '5555555555554444', expiry: '01/30'),
      isFalse,
    );
    expect(card.label, 'Visa •••• 4242');

    // Shown after a restart without unlocking; nothing but the last 4.
    SavedCard.reset();
    expect((await SavedCard.load()).label, 'Visa •••• 4242');

    await card.forget();
    expect(card.saved, isFalse);
    expect(await const FlutterSecureStorage().readAll(), isEmpty);
  });

  test('a wrong number is never stored', () async {
    SavedCard.authenticate = (_) async => true;
    final card = await SavedCard.load();
    expect(
      await card.save(number: '1234 5678 9012 3456', expiry: '07/29'),
      isFalse,
    );
    expect(
      await card.save(number: '4242424242424242', expiry: '19/29'),
      isFalse,
    );
    expect(card.saved, isFalse);
  });
}

TextEditingValue _type(TextInputFormatter f, String old, String next) =>
    f.formatEditUpdate(
      TextEditingValue(text: old),
      TextEditingValue(text: next),
    );
