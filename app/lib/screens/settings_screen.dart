import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/booking_details.dart';
import '../data/saved_card.dart';
import '../data/prefs.dart';
import '../data/tickets.dart';
import '../services/app_version.dart';
import '../services/location.dart';
import '../services/push.dart';
import '../theme.dart';
import '../util/format.dart';
import '../util/i18n.dart';
import '../widgets/common.dart';
import '../widgets/background_help.dart';
import '../widgets/update_sheet.dart';
import '../widgets/credit.dart';
import '../widgets/tour.dart';
import 'booking_screen.dart' show editBookingDetails;
import 'card_sheet.dart';
import 'following_screen.dart';
import 'onboarding_screen.dart';
import 'feedback_screen.dart';
import 'privacy_screen.dart';
import 'tickets_screen.dart';

/// Which cinemas Home shows: mine, or every cinema in one city.
Future<void> showCityPicker(BuildContext context) {
  final data = AppScope.of(context);
  final current = data.prefs.homeCity;
  void pick(String? city) {
    data.prefs.setHomeCity(city);
    Navigator.of(context).pop();
  }

  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: AppColors.surface,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(context).height * 0.75,
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Text(
              tr('الرئيسية تعرض…', 'Home shows…'),
              style: AppText.display(22),
            ),
          ),
          _Choice(
            label: tr('سينماتي', 'My cinemas'),
            detail: cinemaCount(data.prefs.myCinemas.length),
            icon: Icons.star,
            selected: current == null,
            onTap: () => pick(null),
          ),
          Divider(color: AppColors.hairline, indent: 20, endIndent: 20),
          for (final (city, count) in data.cities)
            _Choice(
              label: cityName(city),
              detail: cinemaCount(count),
              icon: Icons.location_city,
              selected: current == city,
              onTap: () => pick(city),
            ),
        ],
      ),
    ),
  );
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.detail,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final String detail;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      onTap: onTap,
      leading: Icon(icon, color: selected ? AppColors.gold : AppColors.muted),
      title: Text(
        label,
        style: AppText.body(
          15,
          weight: FontWeight.w700,
          color: selected ? AppColors.gold : AppColors.text,
        ),
      ),
      subtitle: Text(detail, style: AppText.body(12, color: AppColors.muted)),
      trailing: selected ? Icon(Icons.check, color: AppColors.gold) : null,
    );
  }
}

/// The fourth tab: my films and tickets, look and language, then one row
/// each for my cinemas, notifications and "about", which open their own
/// pages, and feedback.
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.onExplore});

  /// Switches to the Explore tab (from an empty Following page).
  final VoidCallback onExplore;

  void _openFollowing(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => Scaffold(
          appBar: AppBar(backgroundColor: AppColors.background),
          body: FollowingScreen(
            onExplore: () {
              Navigator.of(context).pop();
              onExplore();
            },
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final data = AppScope.of(context);
    final prefs = data.prefs;

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('الإعدادات', 'Settings'), style: AppText.display(24)),
        backgroundColor: AppColors.background,
      ),
      body: ListView(
        padding: EdgeInsets.only(bottom: barSpace(context)),
        children: [
          _Heading(tr('حاجاتي', 'My stuff')),
          _Group(
            children: [
              _Row(
                icon: Icons.notifications_none,
                title: tr('متابعاتي', 'Following'),
                detail: prefs.following.isEmpty
                    ? tr(
                        'الأفلام اللي بتستناها، ونقولك أول ما تذاكرها تنزل',
                        'Films you’re waiting for: we’ll tell you when tickets drop',
                      )
                    : tr(
                        '${prefs.following.length} فيلم بتتابعه',
                        prefs.following.length == 1
                            ? 'Following 1 film'
                            : 'Following ${prefs.following.length} films',
                      ),
                onTap: () => _openFollowing(context),
              ),
              FutureBuilder<TicketStore>(
                future: TicketStore.load(),
                builder: (context, snap) => ListenableBuilder(
                  listenable: snap.data ?? Listenable.merge(const []),
                  builder: (context, _) => _Row(
                    icon: Icons.confirmation_number_outlined,
                    title: tr('تذاكري', 'My tickets'),
                    detail: switch (snap.data?.all.length) {
                      null || 0 => tr(
                        'اسكرينات تذاكرك، محفوظة على موبايلك',
                        'Screenshots of your tickets, kept on your phone',
                      ),
                      final n => tr(
                        '$n تذكرة محفوظة',
                        '${plural(n, 'ticket', 'tickets')} saved',
                      ),
                    },
                    onTap: () => openTickets(context),
                  ),
                ),
              ),
              FutureBuilder<BookingDetails>(
                future: BookingDetails.load(),
                builder: (context, snap) => ListenableBuilder(
                  listenable: snap.data ?? Listenable.merge(const []),
                  builder: (context, _) => _Row(
                    icon: Icons.badge_outlined,
                    title: tr('بياناتك للحجز', 'Booking details'),
                    detail: switch (snap.data) {
                      final d? when !d.isEmpty => [
                        d.name,
                        d.email,
                        d.phone,
                      ].where((x) => x.isNotEmpty).join(' · '),
                      _ => tr(
                        'اسمك وإيميلك وموبايلك، نكتبهم لك في حجز فوكس وبريميير',
                        'Name, email and phone, filled in when you book VOX or Premiere',
                      ),
                    },
                    onTap: snap.data == null
                        ? null
                        : () => editBookingDetails(context, snap.data!),
                  ),
                ),
              ),
              FutureBuilder<SavedCard>(
                future: SavedCard.load(),
                builder: (context, snap) => ListenableBuilder(
                  listenable: snap.data ?? Listenable.merge(const []),
                  builder: (context, _) => _Row(
                    icon: Icons.credit_card,
                    title: tr('كارتك للدفع', 'Your card'),
                    detail:
                        snap.data?.label ??
                        tr(
                          'متشال على موبايلك بس، ويتفتح ببصمتك وقت الدفع',
                          'Kept on your phone only, opened with your fingerprint to pay',
                        ),
                    onTap: snap.data == null
                        ? null
                        : () => editSavedCard(context, snap.data!),
                  ),
                ),
              ),
            ],
          ),
          _Heading(tr('الشكل واللغة', 'Look & language')),
          _Group(
            children: [
              _Choices<Appearance>(
                icon: Icons.contrast,
                title: tr('الشكل', 'Appearance'),
                value: prefs.appearance,
                options: {
                  Appearance.system: tr('زي الموبايل', 'Auto'),
                  Appearance.light: tr('فاتح', 'Light'),
                  Appearance.dark: tr('غامق', 'Dark'),
                },
                onChanged: prefs.setAppearance,
              ),
              _Choices<bool>(
                icon: Icons.translate,
                title: tr('اللغة', 'Language'),
                value: prefs.english,
                // Each language named in itself, so either reader finds theirs.
                options: const {false: 'العربية', true: 'English'},
                onChanged: prefs.setEnglish,
              ),
            ],
          ),
          const SizedBox(height: 16),
          _Group(
            children: [
              _Row(
                icon: Icons.star_outline,
                title: tr('سينماتي', 'My cinemas'),
                detail: tr(
                  '${cinemaCount(prefs.myCinemas.length)} · الرئيسية تعرض ${_homeShows(prefs)}',
                  '${cinemaCount(prefs.myCinemas.length)} · Home shows ${_homeShows(prefs)}',
                ),
                onTap: () => _push(context, const _CinemasPage()),
              ),
              _Row(
                icon: Icons.notifications_active_outlined,
                title: tr('الإشعارات', 'Notifications'),
                detail: _notificationsSummary(prefs),
                onTap: () => _push(context, const _NotificationsPage()),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _Group(
            children: [
              _Row(
                icon: Icons.rate_review_outlined,
                title: tr(
                  'ابعتلنا رأيك أو شكوى',
                  'Send us feedback or a complaint',
                ),
                onTap: () => openFeedback(context),
              ),
              _Row(
                icon: Icons.info_outline,
                title: tr('عن التطبيق', 'About the app'),
                detail: tr(
                  'جولة سريعة، الخصوصية، والتحديثات',
                  'Quick tour, privacy and updates',
                ),
                onTap: () => _push(context, const _AboutPage()),
              ),
            ],
          ),
          const SizedBox(height: 36),
          const Credit(),
          // Where the data comes from (TMDB's required notice included) is
          // on the privacy page, under "Sources".
          const SizedBox(height: 24),
        ],
      ),
    );
  }
}

/// "سينماتي" / "my cinemas", or the city Home shows.
String _homeShows(Prefs prefs) => switch (prefs.homeCity) {
  null => tr('سينماتي', 'my cinemas'),
  final city => tr(
    'كل سينمات ${cityName(city)}',
    'all ${cityName(city)} cinemas',
  ),
};

/// The notifications row's one line: which films, from where.
String _notificationsSummary(Prefs prefs) {
  if (!Push.available) {
    return tr('مش متاحة على النسخة دي', 'Not available on this version');
  }
  final films = prefs.everyFilm
      ? tr('كل الأفلام', 'every film')
      : tr(
          'الأفلام اللي بتتابعها (${prefs.following.length})',
          'films you follow (${prefs.following.length})',
        );
  final from = prefs.allCinemaAlerts
      ? tr('كل السينمات', 'all cinemas')
      : tr('سينماتي', 'my cinemas');
  return tr('$films · من $from', 'For $films · from $from');
}

void _push(BuildContext context, Widget page) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

void _say(BuildContext context, String message, {SnackBarAction? action}) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message, style: AppText.body(13)),
      action: action,
    ),
  );
}

/// A settings sub-page: title and its groups.
class _Page extends StatelessWidget {
  const _Page({required this.title, required this.children});
  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(title, style: AppText.display(22)),
      backgroundColor: AppColors.background,
    ),
    body: ListView(
      padding: const EdgeInsets.only(bottom: 32),
      children: children,
    ),
  );
}

/// My cinemas: pick them again, what Home shows, and my location.
class _CinemasPage extends StatefulWidget {
  const _CinemasPage();

  @override
  State<_CinemasPage> createState() => _CinemasPageState();
}

class _CinemasPageState extends State<_CinemasPage> {
  bool _locating = false;

  Future<void> _locate() async {
    setState(() => _locating = true);
    final problem = await refreshSpot(AppScope.of(context).prefs);
    if (!mounted) return;
    setState(() => _locating = false);
    if (problem == null) {
      return _say(
        context,
        tr('تمام، حدّثنا مكانك', 'Done, we updated your location'),
      );
    }
    _say(
      context,
      describe(problem),
      action:
          problem == LocationProblem.deniedForever ||
              problem == LocationProblem.serviceOff
          ? SnackBarAction(
              label: tr('الإعدادات', 'Settings'),
              onPressed: () => openFixFor(problem),
            )
          : null,
    );
  }

  void _redoSetup() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) =>
            OnboardingScreen(onDone: () => Navigator.of(context).pop()),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = AppScope.of(context).prefs;
    final spot = prefs.spot;
    return _Page(
      title: tr('سينماتي', 'My cinemas'),
      children: [
        const SizedBox(height: 8),
        _Group(
          children: [
            _Row(
              icon: Icons.star_outline,
              title: tr('اختار سينماتك من جديد', 'Pick your cinemas again'),
              detail: tr(
                'متختار ${cinemaCount(prefs.myCinemas.length)} · نبدأ من اللوكيشن',
                '${cinemaCount(prefs.myCinemas.length)} picked · starts from your location',
              ),
              onTap: _redoSetup,
            ),
            _Row(
              icon: Icons.location_city_outlined,
              title: tr('الرئيسية تعرض', 'Home shows'),
              detail: _homeShows(prefs),
              onTap: () => showCityPicker(context),
            ),
          ],
        ),
        _Heading(tr('الموقع', 'Location')),
        _Group(
          children: [
            _Row(
              icon: Icons.my_location,
              title: spot == null
                  ? tr('استخدم موقعي', 'Use my location')
                  : tr('حدّث موقعي', 'Update my location'),
              detail: spot == null
                  ? tr(
                      'عشان نرتب السينمات من الأقرب ليك',
                      'To sort cinemas nearest first',
                    )
                  : tr(
                      'محفوظ على الموبايل بس، مش بيتبعت لحد',
                      'Kept on your phone only, never sent anywhere',
                    ),
              trailing: _locating
                  ? const SizedBox.square(
                      dimension: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : null,
              onTap: _locating ? null : _locate,
            ),
            if (spot != null)
              _Row(
                icon: Icons.location_off_outlined,
                title: tr('امسح موقعي', 'Forget my location'),
                onTap: () {
                  prefs.clearSpot();
                  _say(context, tr('مسحنا مكانك', 'Your location’s cleared'));
                },
              ),
          ],
        ),
      ],
    );
  }
}

/// Every notification choice. "Turn on" only shows while the phone has
/// them off; the background help is for Android phones that kill apps.
class _NotificationsPage extends StatefulWidget {
  const _NotificationsPage();

  @override
  State<_NotificationsPage> createState() => _NotificationsPageState();
}

class _NotificationsPageState extends State<_NotificationsPage> {
  bool _enablingPush = false;
  late Future<bool> _on = Push.instance.isOn();

  /// Same as onboarding's yes: alerts for every film; the switch below can
  /// narrow them to followed films.
  Future<void> _enablePush() async {
    setState(() => _enablingPush = true);
    final prefs = AppScope.of(context).prefs;
    prefs.setEveryFilm(true, chosen: false);
    final on = await Push.instance.enable();
    if (!on) prefs.setEveryFilm(false, chosen: false);
    if (!mounted) return;
    setState(() {
      _enablingPush = false;
      _on = Future.value(on);
    });
    _say(
      context,
      on
          ? tr(
              'هنقولك بأي حجز يفتح أو مواعيد تنزل في سينماتك',
              'We’ll let you know when booking opens or new times drop at your cinemas',
            )
          : tr(
              'الإشعارات مقفولة. تقدر تفتحها من إعدادات الموبايل.',
              'Notifications are off. You can turn them on from your phone’s settings.',
            ),
    );
  }

  /// Every film's new showtimes, not only followed ones: on asks for
  /// notification permission like following a film does.
  Future<void> _setEveryFilm(bool on) async {
    final prefs = AppScope.of(context).prefs;
    prefs.setEveryFilm(on);
    if (!on) {
      await Push.instance.syncPreferences();
      return;
    }
    final allowed = await Push.instance.enable();
    if (!mounted) return;
    if (!allowed) prefs.setEveryFilm(false);
    setState(() => _on = Future.value(allowed));
    _say(
      context,
      allowed
          ? tr(
              'هنقولك بأي مواعيد جديدة في سينماتك، لأي فيلم',
              'We’ll let you know about new times at your cinemas, for any film',
            )
          : tr(
              'الإشعارات مقفولة. تقدر تفتحها من إعدادات الموبايل.',
              'Notifications are off. You can turn them on from your phone’s settings.',
            ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final prefs = AppScope.of(context).prefs;
    if (!Push.available) {
      return _Page(
        title: tr('الإشعارات', 'Notifications'),
        children: [
          const SizedBox(height: 8),
          _Group(
            children: [
              _Row(
                icon: Icons.notifications_off_outlined,
                title: tr(
                  'الإشعارات في تطبيق الموبايل',
                  'Notifications are in the phone app',
                ),
                detail: tr(
                  'النسخة دي مش بتبعت إشعارات',
                  'This version doesn’t send notifications',
                ),
              ),
            ],
          ),
        ],
      );
    }
    return _Page(
      title: tr('الإشعارات', 'Notifications'),
      children: [
        FutureBuilder<bool>(
          future: _on,
          builder: (context, snap) => snap.data == false
              ? Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: _Group(
                    children: [
                      _Row(
                        icon: Icons.notifications_active_outlined,
                        title: tr('شغّل الإشعارات', 'Turn on notifications'),
                        detail: tr(
                          'مقفولة دلوقتي · أي حجز يفتح أو مواعيد تنزل في سينماتك',
                          'Off right now · when booking opens or new times drop at your cinemas',
                        ),
                        trailing: _enablingPush
                            ? const SizedBox.square(
                                dimension: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : null,
                        onTap: _enablingPush ? null : _enablePush,
                      ),
                    ],
                  ),
                )
              : const SizedBox.shrink(),
        ),
        _Heading(tr('عن إيه', 'About what')),
        _Group(
          children: [
            _Row(
              icon: Icons.campaign_outlined,
              title: tr('كل الأفلام', 'Every film'),
              detail: prefs.everyFilm
                  ? tr('أي فيلم، حتى لو مش متابعه', 'Any film, followed or not')
                  : tr(
                      'مقفول: الأفلام اللي بتتابعها بس · ${prefs.following.length} فيلم',
                      'Off: only films you follow · ${prefs.following.length}',
                    ),
              trailing: Switch(
                value: prefs.everyFilm,
                onChanged: _setEveryFilm,
              ),
              onTap: () => _setEveryFilm(!prefs.everyFilm),
            ),
            _Choices<bool>(
              icon: Icons.location_city_outlined,
              title: tr('من', 'From'),
              value: prefs.allCinemaAlerts,
              options: {
                false: tr(
                  'سينماتي (${prefs.myCinemas.length})',
                  'My cinemas (${prefs.myCinemas.length})',
                ),
                true: tr('كل السينمات', 'All cinemas'),
              },
              onChanged: prefs.setAllCinemaAlerts,
            ),
          ],
        ),
        _Heading(tr('كمان', 'Also')),
        _Group(
          children: [
            _Row(
              icon: Icons.event_repeat_outlined,
              title: tr('ملخص الأربع', 'Wednesday roundup'),
              detail: tr(
                'كل أربع: الأفلام الجديدة في سينماتك',
                'Every Wednesday: the week’s new films at your cinemas',
              ),
              trailing: Switch(
                value: prefs.weeklyRoundup,
                onChanged: prefs.setWeeklyRoundup,
              ),
              onTap: () => prefs.setWeeklyRoundup(!prefs.weeklyRoundup),
            ),
          ],
        ),
        if (defaultTargetPlatform == TargetPlatform.android) ...[
          const SizedBox(height: 16),
          _Group(
            children: [
              _Row(
                icon: Icons.battery_alert_outlined,
                title: tr('الإشعارات مش بتوصل؟', 'Notifications not arriving?'),
                detail: tr(
                  'دوس هنا وهنقولك تعمل إيه خطوة بخطوة',
                  'Tap and we’ll walk you through it',
                ),
                onTap: () => showBackgroundHelp(context),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

/// The rarely needed ones: the tour, the privacy policy, and (GitHub
/// installs only) checking for a new APK.
class _AboutPage extends StatelessWidget {
  const _AboutPage();

  Future<void> _checkUpdate(BuildContext context) async {
    final update = await checkForUpdate(ignoreShown: true);
    if (!context.mounted) return;
    if (update != null) return showUpdatePrompt(context, update);
    _say(context, tr('عندك آخر نسخة', 'You have the latest version'));
  }

  @override
  Widget build(BuildContext context) => _Page(
    title: tr('عن التطبيق', 'About the app'),
    children: [
      const SizedBox(height: 8),
      _Group(
        children: [
          _Row(
            icon: Icons.school_outlined,
            title: tr('جولة سريعة في التطبيق', 'Quick tour of the app'),
            onTap: () {
              // The tour points at Home's buttons: back to the tab first,
              // then shown from the navigator (this page is gone by then).
              final nav = Navigator.of(context);
              nav.pop();
              showTour(nav.context);
            },
          ),
          _Row(
            icon: Icons.privacy_tip_outlined,
            title: tr('سياسة الخصوصية', 'Privacy policy'),
            onTap: () => _push(context, const PrivacyScreen()),
          ),
          // GitHub APK updates: Android sideloads only, not web, Play or iOS.
          if (!kIsWeb &&
              !fromPlayStore &&
              defaultTargetPlatform == TargetPlatform.android)
            _Row(
              icon: Icons.system_update_outlined,
              title: tr('دوّر على تحديث', 'Check for updates'),
              onTap: () => _checkUpdate(context),
            ),
        ],
      ),
      const SizedBox(height: 36),
      const Credit(),
    ],
  );
}

/// A setting with a few choices, as a row of segments.
class _Choices<T> extends StatelessWidget {
  const _Choices({
    required this.icon,
    required this.title,
    required this.value,
    required this.options,
    required this.onChanged,
  });

  final IconData icon;
  final String title;
  final T value;
  final Map<T, String> options;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
    child: Row(
      children: [
        Icon(icon, color: AppColors.muted),
        const SizedBox(width: 16),
        Text(title, style: AppText.body(15, weight: FontWeight.w600)),
        const SizedBox(width: 12),
        Expanded(
          child: SegmentedButton<T>(
            segments: [
              for (final e in options.entries)
                // One line always: a long label shrinks a little instead
                // of wrapping inside its segment.
                ButtonSegment(
                  value: e.key,
                  label: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(e.value, maxLines: 1, softWrap: false),
                  ),
                ),
            ],
            selected: {value},
            onSelectionChanged: (s) => onChanged(s.first),
            showSelectedIcon: false,
            style: SegmentedButton.styleFrom(
              selectedBackgroundColor: AppColors.gold,
              selectedForegroundColor: AppColors.onGold,
              backgroundColor: AppColors.surface,
              foregroundColor: AppColors.muted,
              side: BorderSide(color: AppColors.hairline),
              textStyle: AppText.body(12.5, weight: FontWeight.w700),
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 6),
            ),
          ),
        ),
      ],
    ),
  );
}

/// One section's rows on a single card, iOS-style.
class _Group extends StatelessWidget {
  const _Group({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.symmetric(horizontal: 16),
    decoration: AppDecor.card(radius: 18),
    clipBehavior: Clip.antiAlias,
    child: Material(
      type: MaterialType.transparency,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0)
              Divider(height: 1, indent: 56, color: AppColors.hairline),
            children[i],
          ],
        ],
      ),
    ),
  );
}

class _Heading extends StatelessWidget {
  const _Heading(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(28, 24, 28, 8),
    child: Text(
      text,
      style: AppText.body(13, weight: FontWeight.w700, color: AppColors.gold),
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.title,
    this.detail,
    this.trailing,
    this.onTap,
  });

  final IconData icon;
  final String title;
  final String? detail;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    onTap: onTap,
    leading: Icon(icon, color: AppColors.muted),
    title: Text(title, style: AppText.body(15, weight: FontWeight.w600)),
    subtitle: detail == null
        ? null
        : Text(detail!, style: AppText.body(12, color: AppColors.muted)),
    trailing:
        trailing ??
        (onTap != null
            ? Icon(
                Icons.arrow_forward_ios_rounded,
                size: 15,
                color: AppColors.muted,
              )
            : null),
  );
}
