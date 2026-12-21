import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shebbak/data/halls.dart';
import 'package:shebbak/data/models.dart';
import 'package:shebbak/services/elcinema_hall.dart';

Showtime _galaxy(int hour, int minute, {String? url}) => Showtime(
  cinemaId: 'elcinema:galaxy-el-maadi',
  movieId: 'tmdb:1',
  businessDate: '2026-12-21',
  startsAt: DateTime.utc(2026, 12, 21, hour - 2, minute),
  wallClock: DateTime(2026, 12, 21, hour, minute),
  format: 'Standard',
  bookingUrl: url ?? 'https://elcinema.com/en/booking/2100998/3101080/',
);

/// elCinema's booking page and lookup, as they answer inside Egypt.
MockClient _elcinema({
  List<Map<String, String>>? asked,
  bool abroad = false,
}) => MockClient((req) async {
  if (req.method == 'GET') {
    return http.Response(
      '<meta name="csrf-token" content="t0k">',
      200,
      headers: {
        'content-type': 'text/html',
        'set-cookie':
            '_elcinema-web_session=abc; path=/; expires=Mon, 21 Dec 2026 05:00:00 GMT; HttpOnly,lang=en; path=/',
      },
    );
  }
  expect(req.headers['X-CSRF-Token'], 't0k');
  expect(req.headers['Cookie'], '_elcinema-web_session=abc; lang=en');
  if (abroad) {
    return http.Response(
      '<h1>This service is not available for your current location!</h1>',
      200,
      headers: {'content-type': 'text/html'},
    );
  }
  final form = Uri.splitQueryString(req.body);
  asked?.add(form);
  final body = form['data[type]'] == 'times'
      ? [
          {'value': '2026-12-21 18:00:00', 'category': '2d'},
          {'value': '2026-12-21 20:20:00', 'category': '2d'},
        ]
      : [
          {
            'screen_id': form['data[time]']!.contains('20:20')
                ? 1290005
                : 1290008,
          },
        ];
  return http.Response(
    jsonEncode(body),
    200,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
});

void main() {
  test(
    'a show sold on elCinema is looked up by its film, theater, day and time',
    () async {
      final asked = <Map<String, String>>[];
      final lookup = ElcinemaHall(client: _elcinema(asked: asked));
      expect(await lookup.screenOf(_galaxy(20, 20)), '1290005');
      expect(asked.first['data[work_id]'], '2100998');
      expect(asked.first['data[theater_id]'], '3101080');
      expect(asked.first['data[date]'], '2026-12-21');
      expect(asked.last['data[time]'], '2026-12-21 20:20:00');
      // a time elCinema doesn't list (sold out, moved): no hall
      expect(await lookup.screenOf(_galaxy(22, 40)), isNull);
    },
  );

  test('the screen it names is a recorded hall of that cinema', () async {
    final halls = Halls.fromJson(
      jsonDecode(File('assets/halls/halls.json').readAsStringSync())
          as Map<String, dynamic>,
    );
    final show = _galaxy(20, 20);
    expect(
      halls.forShowtime(show),
      isNull,
      reason: 'several Standard halls: the lookup decides',
    );
    expect(halls.hasLookupIds(show.cinemaId, 'elcinema'), isTrue);
    final screen = await ElcinemaHall(client: _elcinema()).screenOf(show);
    expect(halls.byId(show.cinemaId, 'elcinema:$screen')!.name, 'Screen 4');
  });

  test('outside Egypt elCinema answers with a page: no hall', () async {
    final lookup = ElcinemaHall(client: _elcinema(abroad: true));
    await expectLater(lookup.screenOf(_galaxy(20, 20)), throwsException);
  });

  test("only shows with elCinema's booking link are looked up there", () {
    expect(ElcinemaHall.sells(_galaxy(20, 20)), isTrue);
    expect(
      ElcinemaHall.sells(
        _galaxy(20, 20, url: 'https://egy.voxcinemas.com/booking/1'),
      ),
      isFalse,
    );
  });

  test('joined cookies split at each cookie, not inside an expiry date', () {
    expect(
      splitSetCookie(
        'a=1; expires=Mon, 21 Dec 2026 05:00:00 GMT; HttpOnly,b=2; path=/',
      ),
      ['a=1; expires=Mon, 21 Dec 2026 05:00:00 GMT; HttpOnly', 'b=2; path=/'],
    );
    expect(splitSetCookie(''), isEmpty);
  });
}
