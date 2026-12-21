import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shebbak/data/booking_details.dart';
import 'package:shebbak/data/halls.dart';
import 'package:shebbak/screens/booking_screen.dart';

void main() {
  test('booking details stay on the phone and split the name', () async {
    SharedPreferences.setMockInitialValues({});
    final d = await BookingDetails.load();
    expect(d.isEmpty, isTrue);
    await d.save(
      name: ' Omar  Ahmed Ali ',
      email: 'o@example.com',
      phone: '0100',
    );
    expect(d.toFill(), {
      'name': 'Omar  Ahmed Ali',
      'first': 'Omar',
      'last': 'Ahmed Ali',
      'email': 'o@example.com',
      'phone': '0100',
      'phoneIntl': '+20100',
    });
    final store = await SharedPreferences.getInstance();
    expect(store.getString('booking_email'), 'o@example.com');
    await d.save(name: '', email: '', phone: '');
    expect(store.getString('booking_email'), isNull);
  });

  test('the page script carries the seat and details as data', () async {
    SharedPreferences.setMockInitialValues({});
    final d = await BookingDetails.load();
    await d.save(name: "O'Neil \"x\" </script>", email: '', phone: '');
    final js = bookingScript(
      seat: const Seat(row: 'M', number: '18', col: 0, depth: 0),
      details: d,
    );
    expect(js, contains('"seat":"M18"'));
    // JSON-encoded: quotes can't end the string and run as code.
    expect(
      js,
      contains(
        r'"name":"O'
        "'"
        r'Neil \"x\" </script>"',
      ),
    );
    expect(js, contains('voxcinemas'));
    expect(bookingScript(details: d), contains('"seat":null'));
  });

  test('the known booking sites book in the app', () {
    // Flutter tests run as Android.
    expect(canBookInApp('https://egy.voxcinemas.com/booking/0028-1'), isTrue);
    expect(
      canBookInApp('https://www.premiere-cinemas.com/en/seats/2/1/2/8'),
      isTrue,
    );
    expect(
      canBookInApp('https://www.rnscinemas.com/en/start_booking/1'),
      isTrue,
    );
    expect(canBookInApp('https://elcinema.com/en/booking/1/'), isTrue);
    expect(canBookInApp('https://scenecinemas.com/booking/1'), isTrue);
    expect(canBookInApp('https://tickets.example.com/booking/1'), isFalse);
    expect(canBookInApp('https://evilvoxcinemas.com.example/booking'), isFalse);
  });

  test('the card is filled only by its own script, never the CVV', () async {
    SharedPreferences.setMockInitialValues({});
    final d = await BookingDetails.load();
    // The page script leaves card fields alone…
    expect(bookingScript(details: d), contains(r'card|cvv|cvc'));
    // …and the card script skips the CVV and takes its values as arguments.
    expect(cardFillScript, contains('cvv|cvc|csc'));
    expect(cardFillScript, isNot(contains('4242')));
  });

  test('Premiere gets its own seat picking', () async {
    SharedPreferences.setMockInitialValues({});
    final d = await BookingDetails.load();
    final js = bookingScript(
      site: BookingSite.premiere,
      seat: const Seat(row: 'F', number: '7', col: 0, depth: 0),
      details: d,
    );
    expect(js, contains('"site":"premiere"'));
    expect(js, contains('"domain":"premiere-cinemas.com"'));
    expect(js, contains('"row":"F","number":"7"'));
  });

  test('a phone number gets its country code', () {
    expect(intlPhone('010 0123 4567'), '+201001234567');
    expect(intlPhone('00971501234567'), '+971501234567');
    expect(intlPhone('+201001234567'), '+201001234567');
    expect(intlPhone('201001234567'), '+201001234567');
    expect(localPhone('+20 100 123 4567'), '01001234567');
    expect(localPhone('010-0123-4567'), '01001234567');
    expect(localPhone('+971501234567'), '971501234567');
  });

  test(
    'sites whose seat map the app doesn\'t know get no seat to tick',
    () async {
      SharedPreferences.setMockInitialValues({});
      final script = bookingScript(
        site: BookingSite.renaissance,
        seat: const Seat(row: 'E', number: '6', col: 0, depth: 0),
        details: await BookingDetails.load(),
      );
      expect(script, contains('"seat":null'));
    },
  );
}
