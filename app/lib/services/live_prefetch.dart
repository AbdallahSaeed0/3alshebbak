import 'dart:async';
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';
import 'package:workmanager/workmanager.dart';

import '../data/app_data.dart';
import 'hidden_page.dart';
import 'live_shows.dart';
import 'live_source.dart';
import 'premiere_live.dart';
import 'vox_live.dart';

/// Reads Premiere's and VOX's own sites for the films its owner follows or
/// opened this week, while the app is open: a few seconds after the home
/// screen is up, so a film page opened after that shows them at once.
///
/// It used to run about hourly in the background (WorkManager). That woke
/// the app with a hidden web view and Dart on the phone's main thread, which
/// slow phones reported as "not responding" (ANRs in Play's vitals); the
/// hourly task is cancelled on phones that still have it ([start]).
class LivePrefetch {
  /// The hourly background task of app 1.0.3 and before.
  static const _oldTask = 'live-shows';

  /// Most films read per launch; Premiere takes seconds each.
  static const maxFilms = 8;

  /// After the home screen's first frame, so starting the hidden web view
  /// (seconds of main-thread work the first time, on a slow phone) never
  /// lands on top of the app opening.
  static const delay = Duration(seconds: 3);

  static bool _started = false;

  /// The films worth reading: followed first, then opened this week.
  @visibleForTesting
  static List<String> films({
    required Iterable<String> following,
    required List<String> recent,
    required bool Function(String) inCatalog,
  }) => {...following, ...recent}.where(inCatalog).take(maxFilms).toList();

  /// Once per launch, once [data] (the catalog shown) is on screen.
  static void start(AppData data) {
    if (_started || !HiddenPage.available) return;
    _started = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      Timer(delay, () => unawaited(_run(data)));
    });
  }

  static Future<void> _run(AppData data) async {
    unawaited(_cancelOldTask());
    final sources = <LiveSource>[VoxLive.instance, PremiereLive.instance];
    for (final s in sources) {
      s.warmUp();
    }
    try {
      final catalog = data.catalog;
      final recent = await (await LiveCache.open())?.recentMovies() ?? const [];
      final ids = films(
        following: data.prefs.following,
        recent: recent,
        inCatalog: catalog.movies.containsKey,
      );
      for (final id in ids) {
        final movie = catalog.movies[id]!;
        final known = {
          for (final s in catalog.showtimes)
            if (s.movieId == id) '${s.cinemaId}|${s.businessDate}',
        };
        // One film at a time, both sites side by side: a film page opened
        // meanwhile joins the read under way instead of starting another.
        await Future.wait([
          for (final s in sources) s.prefetch(movie, data.today, known),
        ]);
      }
      debugPrint('Live prefetch: ${ids.length} films');
    } catch (e) {
      debugPrint('Live prefetch failed: $e');
    }
  }

  static Future<void> _cancelOldTask() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      await Workmanager().initialize(_wakeUp);
      await Workmanager().cancelByUniqueName(_oldTask);
    } catch (e) {
      debugPrint('Old background refresh not cancelled: $e');
    }
  }
}

/// Where Android lands if the old hourly task fires before it's cancelled:
/// done at once, reading nothing.
@pragma('vm:entry-point')
void _wakeUp() {
  Workmanager().executeTask((task, _) async {
    WidgetsFlutterBinding.ensureInitialized();
    DartPluginRegistrant.ensureInitialized();
    return true;
  });
}
