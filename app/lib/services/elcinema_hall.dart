import 'dart:convert';

import 'package:http/http.dart' as http;

import '../data/models.dart';

/// The elCinema screen a show plays in, asked the way elCinema's booking page
/// asks when a time is picked: a read, no booking is started.
///
/// elCinema answers this only inside Egypt ("This service is not available
/// for your current location!" anywhere else), so the scraper, run abroad,
/// can't ask it; the phone, where its user is, can.
class ElcinemaHall {
  ElcinemaHall({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  String _cookie = '';
  String _token = '';

  static const _origin = 'https://elcinema.com';
  static final _booking = RegExp(
    r'^https://elcinema\.com/(?:en/)?booking/(\d+)/(\d+)/?',
  );

  /// Whether [s] is sold on elCinema's booking page (its link names the film
  /// and the theater, which the lookup needs).
  static bool sells(Showtime s) => _booking.hasMatch(s.bookingUrl ?? '');

  /// The screen id of [s] ("1290008"), or null when elCinema doesn't list
  /// its time (sold out, or moved since the scraper read it).
  Future<String?> screenOf(Showtime s) async {
    final m = _booking.firstMatch(s.bookingUrl ?? '');
    if (m == null) return null;
    final work = m.group(1)!, theater = m.group(2)!;
    final ref = '$_origin/en/booking/$work/$theater/';
    final hhmm = '${_two(s.wallClock.hour)}:${_two(s.wallClock.minute)}';
    final base = {
      'work_id': work,
      'theater_id': theater,
      'date': s.businessDate,
    };
    final times = await _ask(ref, {...base, 'type': 'times'});
    if (times is! List) return null;
    for (final t in times) {
      final value = t is Map ? t['value'] : null;
      // "2026-12-21 18:00:00": the day's wall clock, after-midnight times too
      if (value is! String ||
          value.length < 16 ||
          value.substring(11, 16) != hhmm) {
        continue;
      }
      final screens = await _ask(ref, {
        ...base,
        'time': value,
        'category': (t['category'] as String?) ?? '2d',
        'type': 'screens',
      });
      // Two screens for one show (Galaxy's VIP and VIPremium) are one hall
      // sold at two prices: the first names it.
      final first = screens is List && screens.isNotEmpty
          ? screens.first
          : null;
      final id = first is Map ? first['screen_id'] : null;
      return id == null ? null : '$id';
    }
    return null;
  }

  static String _two(int n) => n.toString().padLeft(2, '0');

  Future<void> _session(String ref) async {
    if (_token.isNotEmpty) return;
    final res = await _client.get(
      Uri.parse(ref),
      headers: {'Accept-Language': 'en'},
    );
    if (res.statusCode != 200) {
      throw Exception('elCinema booking page HTTP ${res.statusCode}');
    }
    _cookie = splitSetCookie(
      res.headers['set-cookie'] ?? '',
    ).map((c) => c.split(';').first.trim()).join('; ');
    _token =
        RegExp(
          r'name="csrf-token" content="([^"]+)"',
        ).firstMatch(res.body)?.group(1) ??
        '';
    if (_token.isEmpty) {
      throw Exception('no CSRF token on elCinema\'s booking page');
    }
  }

  Future<Object?> _ask(String ref, Map<String, String> data) async {
    await _session(ref);
    final fields = {
      'time': '0',
      'screen_id': '0',
      'category': '2d',
      'source': '1',
      ...data,
    };
    final res = await _client.post(
      Uri.parse('$_origin/en/booking/ajax_dropdowns'),
      headers: {
        'Accept-Language': 'en',
        'X-Requested-With': 'XMLHttpRequest',
        'X-CSRF-Token': _token,
        'Cookie': _cookie,
        'Content-Type': 'application/x-www-form-urlencoded; charset=UTF-8',
      },
      body: {for (final e in fields.entries) 'data[${e.key}]': e.value},
    );
    if (res.statusCode == 422) {
      _token = ''; // the session ran out: a new one next time
      throw Exception('elCinema refused the session');
    }
    if (res.statusCode != 200) {
      throw Exception('elCinema lookup HTTP ${res.statusCode}');
    }
    if (!(res.headers['content-type'] ?? '').contains('json')) {
      // outside Egypt (a phone abroad, a VPN): no hall, the plan still shows
      throw Exception('elCinema answered with a page, not data');
    }
    return jsonDecode(res.body);
  }
}

/// The http package joins a response's Set-Cookie headers with ","; an
/// expiry date has one too ("Mon, 21 Dec"), so split only before "name=".
List<String> splitSetCookie(String joined) => joined.isEmpty
    ? const []
    : joined.split(RegExp(r',(?=\s*[^;,=\s]+=)')).map((c) => c.trim()).toList();
