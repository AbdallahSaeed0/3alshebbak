import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../theme.dart';
import '../util/i18n.dart';
import '../util/links.dart';

/// An actor's or a film's IMDb page inside the app, under the app's own header, so it
/// feels like one of its screens rather than a trip to the browser.
///
/// IMDb's own header (search, sign-in, "use app"), its ads, app promos and
/// footer are hidden, and the ad and tracking requests are never made: the
/// page is lighter and nothing nudges people out of the app. Links within
/// IMDb stay here; anything else opens over the app like a booking site.
/// The selectors are IMDb's markup as of December 2026: if IMDb changes it,
/// the worst case is that some of its clutter shows again.
class ImdbScreen extends StatefulWidget {
  const ImdbScreen({super.key, required this.name, required this.imdbId});

  final String name;

  /// A person's ("nm0000138") or a film's ("tt1160419").
  final String imdbId;

  static Future<void> open(
    BuildContext context, {
    required String name,
    required String imdbId,
  }) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => ImdbScreen(name: name, imdbId: imdbId),
    ),
  );

  @override
  State<ImdbScreen> createState() => _ImdbScreenState();
}

class _ImdbScreenState extends State<ImdbScreen> {
  InAppWebViewController? _web;
  double _progress = 0;
  bool _failed = false;
  bool _canGoBack = false;

  static const _hide = '''
#imdbHeader, .nas-slot, .slot_wrapper, [id\$="_responsive_wrapper"],
.imdb-footer, .navbar__coachmark,
[data-testid="hero-subnav-bar-imdb-pro-link"] { display: none !important; }
''';

  /// Ads and tracking: blocked, not just hidden, so they cost no data.
  static const _blocked = [
    r'.*amazon-adsystem\.com.*',
    r'.*scorecardresearch\.com.*',
    r'.*unagi\.amazon\.com.*',
    r'.*fls-na\.amazon\.com.*',
    r'.*metrics\.imdb\.com.*',
    r'.*doubleclick\.net.*',
  ];

  static bool _isImdb(Uri url) =>
      url.host == 'imdb.com' || url.host.endsWith('.imdb.com');

  Uri get _page => Uri.parse(
    'https://www.imdb.com/${widget.imdbId.startsWith('tt') ? 'title' : 'name'}/${widget.imdbId}/',
  );

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // The phone's back button steps back through IMDb pages first.
      canPop: !_canGoBack,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _web?.goBack();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            widget.name,
            textDirection: TextDirection.ltr,
            overflow: TextOverflow.ellipsis,
            style: AppText.display(22),
          ),
          backgroundColor: AppColors.background,
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(2),
            child: _progress < 1 && !_failed
                ? LinearProgressIndicator(
                    value: _progress == 0 ? null : _progress,
                    minHeight: 2,
                    color: AppColors.gold,
                    backgroundColor: Colors.transparent,
                  )
                : const SizedBox(height: 2),
          ),
        ),
        body: _failed ? _error() : _webView(),
      ),
    );
  }

  Widget _webView() => InAppWebView(
    initialUrlRequest: URLRequest(url: WebUri.uri(_page)),
    initialSettings: InAppWebViewSettings(
      useShouldOverrideUrlLoading: true,
      mediaPlaybackRequiresUserGesture: true,
      supportMultipleWindows: false,
      javaScriptCanOpenWindowsAutomatically: false,
      contentBlockers: [
        for (final filter in _blocked)
          ContentBlocker(
            trigger: ContentBlockerTrigger(urlFilter: filter),
            action: ContentBlockerAction(type: ContentBlockerActionType.BLOCK),
          ),
      ],
    ),
    initialUserScripts: UnmodifiableListView([
      UserScript(
        source:
            "(function(){var s=document.createElement('style');"
            "s.textContent=${_jsString(_hide)};"
            '(document.head||document.documentElement).appendChild(s);})();',
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
      ),
    ]),
    onWebViewCreated: (c) => _web = c,
    onProgressChanged: (_, p) {
      if (mounted) setState(() => _progress = p / 100);
    },
    onUpdateVisitedHistory: (c, _, _) async {
      final back = await c.canGoBack();
      if (mounted && back != _canGoBack) setState(() => _canGoBack = back);
    },
    shouldOverrideUrlLoading: (_, action) async {
      final url = action.request.url;
      if (url == null) return NavigationActionPolicy.CANCEL;
      if (url.scheme == 'about' ||
          url.scheme == 'blob' ||
          url.scheme == 'data') {
        return NavigationActionPolicy.ALLOW;
      }
      // "Open in the IMDb app" (intent://, imdb://): stay here.
      if (url.scheme != 'https' && url.scheme != 'http') {
        return NavigationActionPolicy.CANCEL;
      }
      if (_isImdb(url) || action.isForMainFrame != true) {
        return NavigationActionPolicy.ALLOW;
      }
      openSite(url.toString());
      return NavigationActionPolicy.CANCEL;
    },
    onReceivedError: (_, request, _) {
      if (request.isForMainFrame == true && mounted) {
        setState(() => _failed = true);
      }
    },
  );

  Widget _error() => Center(
    child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            tr('صفحة IMDb ما فتحتش', "IMDb didn't load"),
            style: AppText.body(16, weight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            tr(
              'اتأكد من النت وجرّب تاني.',
              'Check your connection and try again.',
            ),
            textAlign: TextAlign.center,
            style: AppText.body(14, color: AppColors.muted),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => setState(() {
              _failed = false;
              _progress = 0;
            }),
            child: Text(tr('جرّب تاني', 'Try again')),
          ),
        ],
      ),
    ),
  );

  static String _jsString(String s) =>
      "'${s.replaceAll('\\', r'\\').replaceAll("'", r"\'").replaceAll('\n', ' ')}'";
}
