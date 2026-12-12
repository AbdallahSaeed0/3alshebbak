import 'package:flutter_test/flutter_test.dart';
import 'package:shebbak/data/app_data.dart';
import 'package:shebbak/data/models.dart';
import 'package:shebbak/data/prefs.dart';
import 'package:shebbak/data/repository.dart';

Showtime _show(String format, [int? price]) => Showtime(
  cinemaId: 'elcinema:mall-of-egypt',
  movieId: 'tmdb:1',
  businessDate: '2026-12-16',
  startsAt: DateTime.parse('2026-12-16T16:00:00Z'),
  wallClock: DateTime.parse('2026-12-16T18:00:00'),
  format: format,
  priceEgp: price,
);

void main() {
  test('an Infinity Vision show usually costs what its hall does', () {
    final data = AppData(
      CatalogData(
        cinemas: {
          'elcinema:mall-of-egypt': const Cinema(
            id: 'elcinema:mall-of-egypt',
            chain: 'VOX',
            name: 'Mall of Egypt',
          ),
        },
        movies: {'tmdb:1': Movie(id: 'tmdb:1', title: 'A film')},
        showtimes: [
          _show('Standard', 200),
          _show('Standard', 200),
          _show('MAX', 220),
        ],
        started: {},
      ),
      Prefs.memory(),
    );
    expect(data.usualPrice(_show('Standard · Infinity Vision')), 200);
    expect(data.usualPrice(_show('MAX · Infinity Vision')), 220);
    expect(data.usualPrice(_show('Gold · Infinity Vision')), isNull);
  });
}
