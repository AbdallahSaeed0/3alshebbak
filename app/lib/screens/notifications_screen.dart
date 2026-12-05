import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/inbox.dart';
import '../theme.dart';
import '../util/format.dart';
import '../util/i18n.dart';
import '../widgets/common.dart';
import '../widgets/schedule.dart';
import 'news_screen.dart';

/// Opening the page reads them all: the bell's count goes back to zero.
void openNotifications(BuildContext context) {
  AppScope.of(context).prefs.markInboxSeen();
  Navigator.of(
    context,
  ).push(MaterialPageRoute<void>(builder: (_) => const NotificationsScreen()));
}

/// What this phone's films and cinemas were told in the last two weeks;
/// tapping one shows what it was about, like tapping the notification. Built
/// from the catalog's news, so it works after a reinstall too.
class NotificationsScreen extends StatelessWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final data = AppScope.of(context);
    final prefs = data.prefs;
    final entries = inboxFromNews(
      data.catalog,
      everyFilm: prefs.everyFilm,
      following: prefs.following,
      allCinemas: prefs.allCinemaAlerts,
      myCinemas: prefs.myCinemas,
    );
    final cairoNow = data.cairoNow;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          tr('الإشعارات', 'Notifications'),
          style: AppText.display(24),
        ),
        backgroundColor: AppColors.background,
      ),
      body: RefreshIndicator(
        onRefresh: () async => await data.refresh?.call(),
        child: entries.isEmpty
            ? ListView(
                padding: const EdgeInsets.all(24),
                children: [
                  const SizedBox(height: 80),
                  Text(
                    data.catalog.news.isEmpty
                        ? tr(
                            'لسه مفيش أخبار. اسحب لتحت عشان نحدّث.',
                            'No news yet. Pull down to refresh.',
                          )
                        : tr(
                            'مفيش جديد في آخر أسبوعين للأفلام والسينمات اللي اخترتها. تقدر تتابع أفلام أكتر، أو تشغّل «كل الأفلام» من الإعدادات.',
                            'Nothing new for your films and cinemas in the last two weeks. Follow more films, or turn on “Every film” in Settings.',
                          ),
                    textAlign: TextAlign.center,
                    style: AppText.body(15, color: AppColors.muted),
                  ),
                ],
              )
            : ListView.separated(
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
                itemCount: entries.length,
                separatorBuilder: (_, _) => const SizedBox(height: 10),
                itemBuilder: (context, i) => _EntryCard(
                  entry: entries[i],
                  when: _when(entries[i].sentAt, cairoNow),
                ),
              ),
      ),
    );
  }

  /// "النهارده 4:23 م", "امبارح 9:10 ص", else the day.
  static String _when(DateTime sentAt, DateTime cairoNow) {
    final wall = cairoWallClock(sentAt);
    final day = DateTime(wall.year, wall.month, wall.day);
    final today = DateTime(cairoNow.year, cairoNow.month, cairoNow.day);
    final ago = today.difference(day).inDays;
    final label = switch (ago) {
      0 => tr('النهارده', 'Today'),
      1 => tr('امبارح', 'Yesterday'),
      _ => dayLabel(day.toIso8601String().substring(0, 10)),
    };
    return '$label ${clock(wall)} ${period(wall)}';
  }
}

class _EntryCard extends StatelessWidget {
  const _EntryCard({required this.entry, required this.when});

  final InboxEntry entry;
  final String when;

  /// Posters shown in a notification about many films; the rest are a count.
  static const _maxPosters = 10;

  @override
  Widget build(BuildContext context) {
    final catalog = AppScope.of(context).catalog;
    final movies = [
      for (final f in entry.news.films) ?catalog.movies[f.movieId],
    ];
    final single = movies.length == 1;
    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => openNews(context, entry.news),
      child: Panel(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (single) ...[
                  Poster(
                    movie: movies.single,
                    width: 56,
                    height: 84,
                    radius: 8,
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        entry.news.title ?? '',
                        style: AppText.body(15, weight: FontWeight.w700),
                      ),
                      if (entry.news.body case final body?) ...[
                        const SizedBox(height: 2),
                        Text(
                          body,
                          style: AppText.body(13, color: AppColors.muted),
                        ),
                      ],
                      const SizedBox(height: 6),
                      Text(
                        when,
                        style: AppText.body(11, color: AppColors.muted),
                      ),
                    ],
                  ),
                ),
                Icon(Icons.chevron_right, color: AppColors.muted),
              ],
            ),
            if (movies.length > 1) ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final m in movies.take(_maxPosters))
                    Poster(movie: m, width: 38, height: 57, radius: 6),
                  if (movies.length > _maxPosters)
                    Container(
                      width: 38,
                      height: 57,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppColors.raised,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '+${movies.length - _maxPosters}',
                        style: AppText.body(
                          12,
                          weight: FontWeight.w700,
                          color: AppColors.muted,
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
