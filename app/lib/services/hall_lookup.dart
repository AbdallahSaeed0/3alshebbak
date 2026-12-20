import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/halls.dart';
import '../data/models.dart';
import 'hidden_page.dart';
import 'vox_live.dart';

/// Finds the hall of a VOX show when someone asks for its seat view.
///
/// Its shows say only "Standard" (or "IMAX"…), and a cinema has many such
/// halls. The hall is named only on the show's booking page, which the server
/// mustn't read for every show (VOX's robots.txt keeps bots off booking pages).
/// So the phone reads that one page when its user taps, as their own browser
/// would. (Scene names each show's hall in its program: the scraper reads it.)
class HallLookup {
  HallLookup._();
  static final instance = HallLookup._();

  final _found = <String, Future<Hall?>>{};

  /// Whether [s]'s hall can be looked up: a VOX show with no hall
  /// known yet, at a cinema whose halls are recorded with their ids.
  bool canLookUp(Showtime s) {
    final halls = Halls.instance;
    if (!HiddenPage.available || halls == null) return false;
    if (halls.forShowtime(s) != null) return false;
    final kind = _kind(s);
    return kind != null && halls.hasLookupIds(s.cinemaId, kind);
  }

  static String? _kind(Showtime s) =>
      voxCinemaIds.contains(s.cinemaId) ? 'vox' : null;

  /// [s]'s hall, or null when it couldn't be found (or isn't recorded).
  Future<Hall?> hallOf(Showtime s, Movie movie) {
    final key = '${s.cinemaId}|${s.startsAt.toIso8601String()}|${s.format}';
    return _found[key] ??= _look(s, movie)
        .catchError((Object e) {
          debugPrint('hall lookup: $e');
          return null;
        })
        .then((hall) {
          if (hall == null) _found.remove(key); // try again next time
          return hall;
        });
  }

  Future<Hall?> _look(Showtime s, Movie movie) async {
    final halls = Halls.instance!;
    switch (_kind(s)) {
      case 'vox':
        final vox = VoxLive.instance;
        final session = await vox
            .sessionOf(s, movie)
            .timeout(const Duration(seconds: 20));
        if (session == null) return null;
        final screen = await vox
            .screenOf(session)
            .timeout(const Duration(seconds: 30));
        return screen == null
            ? null
            : halls.byId(s.cinemaId, 'vox:${screen.toUpperCase()}');
    }
    return null;
  }
}
