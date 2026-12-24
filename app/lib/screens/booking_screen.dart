import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import '../data/booking_details.dart';
import '../data/halls.dart';
import '../data/saved_card.dart';
import '../services/hidden_page.dart';
import '../theme.dart';
import '../util/i18n.dart';
import '../util/links.dart';
import '../util/secure_clip.dart';
import 'card_sheet.dart';

/// The booking sites the app can book on itself.
enum BookingSite {
  vox('VOX', 'voxcinemas.com', picksSeat: true),
  premiere('Premiere', 'premiere-cinemas.com', picksSeat: true),
  renaissance('Renaissance', 'rnscinemas.com', picksSeat: true),
  // Its seat picking (elSeat below) is written but not tried on a real
  // booking yet, so people pick the seat themselves until it is.
  elcinema('elCinema', 'elcinema.com'),
  scene('Scene', 'scenecinemas.com');

  const BookingSite(this.label, this.domain, {this.picksSeat = false});
  final String label;
  final String domain;

  /// Whether the app knows this site's seat map, to tick the seat picked in
  /// the 3D hall. Elsewhere the person picks it, told which.
  final bool picksSeat;

  static BookingSite? of(String url) {
    final host = Uri.tryParse(url)?.host ?? '';
    for (final s in values) {
      if (host == s.domain || host.endsWith('.${s.domain}')) return s;
    }
    return null;
  }
}

/// Whether [url] can be booked in the app (the sites above, on phones).
/// Elsewhere the booking site opens in the browser as before (openSite).
bool canBookInApp(String url) =>
    HiddenPage.available && BookingSite.of(url) != null;

/// Opens a show's booking page (VOX, Premiere) in the app, with [seat]
/// (picked in the 3D hall) chosen on its seat map, the saved name, email and
/// phone filled in, and the saved card a tap away on the payment page. The
/// person agrees to the site's terms, confirms the seat and pays themselves:
/// nothing is booked or paid for them.
///
/// When [seat] is taken, the first free one of [alternatives] (best first,
/// Hall.fallbacks) is chosen instead, and the banner says so.
Future<void> openBooking(
  BuildContext context,
  String url, {
  Seat? seat,
  List<Seat> alternatives = const [],
}) => Navigator.of(context).push(
  MaterialPageRoute<void>(
    builder: (_) =>
        BookingScreen(url: url, seat: seat, alternatives: alternatives),
  ),
);

/// The name, email and phone sheet; true once saved.
Future<bool> editBookingDetails(
  BuildContext context,
  BookingDetails details,
) async =>
    await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      builder: (_) => _DetailsSheet(details: details),
    ) ==
    true;

/// Payment boxes of other sites that booking pages embed, where the card
/// fields are: VOX takes cards in Checkout.com's. The app reaches only these
/// frames, through a channel they alone get (cardFrameScript).
const cardFrameOrigins = {'https://js.checkout.com'};

/// The state the page script reports back.
enum _Step {
  start,
  picked,
  alternative,
  taken,
  missing,
  soldOut,
  filled,
  payment,
}

class BookingScreen extends StatefulWidget {
  const BookingScreen({
    super.key,
    required this.url,
    this.seat,
    this.alternatives = const [],
  });

  final String url;

  /// Null for free seating: nothing to tick.
  final Seat? seat;

  /// Seats to take instead when [seat] is gone, best first.
  final List<Seat> alternatives;

  @override
  State<BookingScreen> createState() => _BookingScreenState();
}

class _BookingScreenState extends State<BookingScreen> {
  late final BookingSite _site = BookingSite.of(widget.url)!;
  InAppWebViewController? _web;
  BookingDetails? _details;
  _Step _step = _Step.start;
  double _progress = 0;
  String? _current;

  /// The card detail last copied, taken off the clipboard on leaving.
  String? _copied;

  /// The payment box's side of the card channel, once it has loaded.
  PlatformJavaScriptReplyProxy? _cardFrame;

  /// Waiting for the payment box to say how many fields it filled.
  Completer<int>? _cardFilled;

  @override
  void dispose() {
    final copied = _copied;
    if (copied != null) clearSecret(copied);
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    // Test builds only (--dart-define=WEBVIEW_DEBUG=true): lets a computer
    // read the booking site's pages over USB, to see their form fields.
    if (const bool.fromEnvironment('WEBVIEW_DEBUG')) {
      InAppWebViewController.setWebContentsDebuggingEnabled(true);
    }
    BookingDetails.load().then((d) {
      if (mounted) setState(() => _details = d);
    });
  }

  String get _seatText => _seatName(widget.seat!);

  String _seatName(Seat s) =>
      tr('صف ${s.row} كرسي ${s.number}', 'row ${s.row}, seat ${s.number}');

  /// The seat chosen instead of the one picked, when that was taken.
  Seat? _instead;

  /// Where the card button sits: the app bar's end, left in Arabic.
  String get _cardButtonAt => tr(
    'زرار «الكارت» الأصفر اللي فوق على الشمال',
    'the yellow “Card” button at the top right',
  );

  String get _message => switch ((_step, _site)) {
    // VOX first asks to log in or go on as a guest.
    (_Step.start, BookingSite.vox) when widget.seat == null => tr(
      'دوس Continue as Guest واختار كرسيك، وهنكتب بياناتك لما توصل لصفحتها',
      'Tap Continue as Guest and pick your seat; we’ll fill in your details when you get there',
    ),
    (_Step.start, BookingSite.vox) => tr(
      'دوس Continue as Guest، وهنختار لك $_seatText',
      'Tap Continue as Guest and we’ll pick $_seatText for you',
    ),
    (_Step.start, final site) when widget.seat != null && !site.picksSeat => tr(
      'اختار $_seatText من خريطة الكراسي، وهنكتب بياناتك لما توصل لصفحتها',
      'Pick $_seatText on the seat map; we’ll fill in your details when you get there',
    ),
    (_Step.start, _) when widget.seat == null => tr(
      'اختار كرسيك، وهنكتب بياناتك لما توصل لصفحتها',
      'Pick your seat; we’ll fill in your details when you get there',
    ),
    (_Step.start, _) => tr(
      'هنختار لك $_seatText أول ما الكراسي تظهر',
      'We’ll pick $_seatText as soon as the seats show',
    ),
    (_Step.picked, BookingSite.vox) => tr(
      'اخترنا لك $_seatText · وافق على الشروط ودوس Confirm Seats',
      'We picked $_seatText · agree to the terms and tap Confirm Seats',
    ),
    (_Step.picked, _) => tr(
      'اخترنا لك $_seatText · وافق على الشروط وكمّل',
      'We picked $_seatText · agree to the terms and go on',
    ),
    (_Step.alternative, _) => tr(
      '$_seatText اتحجز، فغيّرناه لـ ${_seatName(_instead!)}: أحسن كرسي فاضي قريب منه ومش أقرب للشاشة · لو مش عاجبك غيّره من الخريطة',
      '$_seatText is taken, so we changed it to ${_seatName(_instead!)}: the best free seat near it, no nearer the screen · change it on the map if you like',
    ),
    (_Step.taken, _) => tr(
      '$_seatText اتحجز، اختار كرسي تاني',
      '$_seatText is taken, pick another',
    ),
    (_Step.missing, _) => tr(
      'ما لقيناش $_seatText في الصفحة، اختاره بنفسك',
      'Couldn’t find $_seatText on the page, pick it yourself',
    ),
    (_Step.soldOut, _) => tr(
      'الحفلة دي خلصت تذاكرها، اختار ميعاد تاني من الصفحة',
      'This show is sold out: pick another time on the page',
    ),
    (_Step.filled, _) => tr(
      'كتبنا بياناتك، راجعها وكمّل. ولما توصل لصفحة الدفع دوس $_cardButtonAt',
      'We filled in your details: check them and go on. On the payment page, tap $_cardButtonAt',
    ),
    (_Step.payment, _) => tr(
      'دي صفحة الدفع: دوس $_cardButtonAt وهنكتب كارتك. الـ CVV اكتبه إنت',
      'This is the payment page: tap $_cardButtonAt and we’ll fill in your card. Type the CVV yourself',
    ),
  };

  @override
  Widget build(BuildContext context) {
    final details = _details;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final web = _web;
        if (web != null && await web.canGoBack()) {
          await web.goBack();
        } else if (context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          backgroundColor: AppColors.background,
          leading: IconButton(
            icon: const Icon(Icons.close),
            tooltip: tr('قفل', 'Close'),
            onPressed: () => Navigator.of(context).pop(),
          ),
          title: Text(
            tr('احجز على ${_site.label}', 'Book on ${_site.label}'),
            style: AppText.body(17, weight: FontWeight.w700),
          ),
          actions: [
            _CardButton(onPressed: _useCard, glow: _step == _Step.payment),
            IconButton(
              icon: const Icon(Icons.badge_outlined),
              tooltip: tr('بياناتك للحجز', 'Your booking details'),
              onPressed: details == null ? null : () => _editDetails(details),
            ),
            IconButton(
              icon: const Icon(Icons.open_in_browser),
              tooltip: tr('افتح في المتصفح', 'Open in the browser'),
              onPressed: () => openSite(_current ?? widget.url),
            ),
          ],
          bottom: _progress < 1
              ? PreferredSize(
                  preferredSize: const Size.fromHeight(2),
                  child: LinearProgressIndicator(
                    value: _progress == 0 ? null : _progress,
                    minHeight: 2,
                    color: AppColors.gold,
                    backgroundColor: Colors.transparent,
                  ),
                )
              : null,
        ),
        body: details == null
            ? const SizedBox.shrink()
            : Column(
                children: [
                  _Banner(
                    message: _message,
                    icon: switch (_step) {
                      _Step.payment || _Step.filled => Icons.credit_card,
                      _ => null,
                    },
                    warn: const [
                      _Step.taken,
                      _Step.missing,
                      _Step.soldOut,
                    ].contains(_step),
                    action: details.isEmpty
                        ? TextButton(
                            onPressed: () => _editDetails(details),
                            child: Text(
                              tr('احفظ بياناتك', 'Save your details'),
                              style: AppText.body(
                                13,
                                weight: FontWeight.w700,
                                color: AppColors.palette.onGold,
                              ),
                            ),
                          )
                        : null,
                  ),
                  Expanded(child: _page(details)),
                ],
              ),
      ),
    );
  }

  Widget _page(BookingDetails details) => InAppWebView(
    initialUserScripts: UnmodifiableListView([
      UserScript(
        source: bookingScript(
          site: _site,
          seat: widget.seat,
          alternatives: widget.alternatives,
          details: details,
        ),
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_END,
      ),
      // Into the payment box only (its own frame, another site).
      UserScript(
        source: cardFrameScript,
        injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
        forMainFrameOnly: false,
        allowedOriginRules: cardFrameOrigins,
      ),
    ]),
    initialSettings: InAppWebViewSettings(
      // Card forms want the phone's autofill where it reaches a web view.
      useHybridComposition: true,
      supportMultipleWindows: false,
    ),
    onWebViewCreated: (c) async {
      _web = c;
      // The listener has to be there before the page loads.
      if (await WebViewFeature.isFeatureSupported(
        WebViewFeature.WEB_MESSAGE_LISTENER,
      )) {
        await c.addWebMessageListener(
          WebMessageListener(
            jsObjectName: 'shebbakCard',
            allowedOriginRules: cardFrameOrigins,
            onPostMessage: _fromCardFrame,
          ),
        );
      }
      await c.loadUrl(urlRequest: URLRequest(url: WebUri(widget.url)));
      c.addJavaScriptHandler(
        handlerName: 'shebbak',
        callback: (args) {
          if (args.isEmpty || !mounted) return null;
          final said = '${args.first}';
          if (said.startsWith('alt:')) {
            final label = said.substring(4);
            final seat = widget.alternatives
                .where((s) => '${s.row}${s.number}' == label)
                .firstOrNull;
            if (seat != null) {
              setState(() {
                _instead = seat;
                _step = _Step.alternative;
              });
            }
            return null;
          }
          final step = switch (args.first) {
            'picked' => _Step.picked,
            'taken' => _Step.taken,
            'missing' => _Step.missing,
            'soldout' => _Step.soldOut,
            'filled' => _Step.filled,
            'payment' => _Step.payment,
            _ => null,
          };
          if (step != null) setState(() => _step = step);
          return null;
        },
      );
    },
    onProgressChanged: (_, p) {
      if (mounted) setState(() => _progress = p / 100);
    },
    onUpdateVisitedHistory: (_, url, _) => _current = url?.toString(),
  );

  void _fromCardFrame(
    WebMessage? message,
    WebUri? origin,
    bool isMainFrame,
    PlatformJavaScriptReplyProxy reply,
  ) {
    if (isMainFrame || !mounted) return;
    final data = message?.data;
    if (data == 'ready') {
      _cardFrame = reply;
      setState(() => _step = _Step.payment);
    } else if (data is String && data.startsWith('filled:')) {
      _cardFilled?.complete(int.tryParse(data.substring(7)) ?? 0);
    }
  }

  /// Sends the unlocked card into the payment box; how many fields it filled.
  Future<int> _fillCardFrame(CardDetails card) async {
    final frame = _cardFrame;
    if (frame == null) return 0;
    final done = _cardFilled = Completer<int>();
    try {
      await frame.postMessage(WebMessage(data: jsonEncode(card.toFill())));
      return await done.future.timeout(const Duration(seconds: 3));
    } catch (_) {
      return 0;
    } finally {
      _cardFilled = null;
    }
  }

  /// The saved card on the payment page: written into its fields when they
  /// are on the page itself, otherwise offered for copying (a payment form
  /// inside another site's frame can't be reached). Saving one first if
  /// there's none.
  Future<void> _useCard() async {
    final card = await SavedCard.load();
    if (!mounted) return;
    if (!card.saved) return editSavedCard(context, card);
    final details = await card.unlock();
    if (!mounted) return;
    if (details == null) {
      return _say(tr('ما اتفتحش الكارت', 'The card didn’t unlock'));
    }
    Object? filled;
    try {
      filled = (await _web?.callAsyncJavaScript(
        functionBody: cardFillScript,
        arguments: details.toFill(),
      ))?.value;
    } catch (_) {}
    var count = filled is num ? filled.toInt() : 0;
    if (count == 0) count = await _fillCardFrame(details);
    if (!mounted) return;
    if (count > 0) {
      return _say(
        tr(
          'كتبنا رقم الكارت وتاريخه · اكتب الـ CVV بنفسك',
          'We filled in the card number and expiry · type the CVV yourself',
        ),
      );
    }
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.surface,
      builder: (_) => _CopyCard(
        card: details,
        label: card.label!,
        onCopy: (text) async {
          _copied = text;
          await copySecret(text);
        },
      ),
    );
  }

  void _say(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message, style: AppText.body(13))));

  Future<void> _editDetails(BookingDetails details) async {
    if (await editBookingDetails(context, details) && mounted) {
      setState(() {});
      // The page script took the details it started with: reload to use the
      // new ones, unless the person is past the seat map already.
      if (_step == _Step.start) await _web?.reload();
    }
  }
}

/// The script run on every page of the booking site: choose [seat] on the
/// seat map once it shows, and fill the name, email and phone fields that are
/// still empty. Card fields are never touched here (cardFillScript does that,
/// only when the person taps for it). Reports to the app through `shebbak`.
@visibleForTesting
String bookingScript({
  BookingSite site = BookingSite.vox,
  Seat? seat,
  List<Seat> alternatives = const [],
  required BookingDetails details,
}) {
  final config = jsonEncode({
    'site': site.name,
    'domain': site.domain,
    'seat': seat == null || !site.picksSeat
        ? null
        : '${seat.row}${seat.number}',
    'alts': [
      if (seat != null && site.picksSeat)
        for (final s in alternatives) '${s.row}${s.number}',
    ],
    'row': seat?.row,
    'number': seat?.number,
    ...details.toFill(),
  });
  return '''
(function () {
  var cfg = $config;
  var host = location.hostname;
  if (window.__shebbak || !(host === cfg.domain || host.slice(-cfg.domain.length - 1) === '.' + cfg.domain)) return;
  window.__shebbak = true;
  var say = function (what) {
    try { window.flutter_inappwebview.callHandler('shebbak', what); } catch (e) {}
  };
  var norm = function (s) { return String(s || '').replace(/[^A-Za-z0-9]/g, '').toUpperCase(); };
  var text = function (el) { return norm(el.textContent); };
  var seatDone = !cfg.seat, saidFilled = false, saidPayment = false;
  // The payment step: card fields on the page, or a payment provider's frame.
  var onPayment = function () {
    var fields = Array.prototype.some.call(document.querySelectorAll('input'), function (el) {
      var k = [el.name, el.id, el.getAttribute('autocomplete'), el.placeholder, el.getAttribute('aria-label')].join(' ').toLowerCase();
      return el.offsetParent !== null && /cc-number|card.?num|cardnumber|cvv|cvc/.test(k);
    });
    if (fields) return true;
    return Array.prototype.some.call(document.querySelectorAll('iframe'), function (f) {
      return f.offsetParent !== null && /pay|checkout|card|adyen|stripe|cybersource|secure|hpp/i.test(f.src || f.name || '');
    });
  };
  var done = new WeakSet();
  var setValue = function (el, v) {
    var proto = el instanceof HTMLTextAreaElement ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
    Object.getOwnPropertyDescriptor(proto, 'value').set.call(el, v);
    ['input', 'change', 'blur'].forEach(function (t) { el.dispatchEvent(new Event(t, { bubbles: true })); });
  };
  var what = function (el) {
    var k = [el.name, el.id, el.getAttribute('autocomplete'), el.placeholder, el.getAttribute('aria-label')].join(' ').toLowerCase();
    if (/card|cvv|cvc|expir|security|pan\\b|cc-/.test(k)) return null;
    if (el.type === 'email' || /mail/.test(k)) return 'email';
    if (el.type === 'tel' || /phone|mobile|tel\\b/.test(k)) return 'phone';
    if (/first|given|fname|forename/.test(k)) return 'first';
    if (/last|sur|family|lname/.test(k)) return 'last';
    if (/name/.test(k) && !/user|promo|voucher|coupon/.test(k)) return 'name';
    return null;
  };
  var soldOut = function () { return /sold out/i.test(document.body.innerText); };
  // VOX: each seat a checkbox labelled "M-18" in a td.seat (td.seat.sold
  // when taken).
  var voxSeat = function (label) {
    var boxes = Array.prototype.slice.call(document.querySelectorAll('input[name="seat"]'));
    if (!boxes.length) return soldOut() ? 'soldout' : null;
    var want = boxes.filter(function (b) { return norm(b.getAttribute('data-label')) === norm(label); })[0];
    var cell = want && want.closest('td');
    if (!want) return 'missing';
    if (want.disabled || (cell && /sold|unavailable|blocked|reserved/.test(cell.className))) return 'taken';
    if (!want.checked) want.click();
    if (!want.checked && cell) cell.click();
    (cell || want).scrollIntoView({ block: 'center', inline: 'center' });
    return want.checked ? 'picked' : 'missing';
  };
  // Premiere: a table of seat pictures named by their seat ("K15"), the
  // picture's file saying whether it's free, -unavailable or -selected.
  var premiereSeat = function (label) {
    var imgs = Array.prototype.slice.call(document.querySelectorAll('td img[alt]'));
    if (imgs.length) {
      var img = imgs.filter(function (i) { return norm(i.alt) === norm(label); })[0];
      if (!img) return 'missing';
      var at = img.closest('td') || img;
      var src = (img.getAttribute('src') || '').toLowerCase();
      if (/selected/.test(src)) {
        at.scrollIntoView({ block: 'center', inline: 'center' });
        return 'picked';
      }
      if (/unavailable|sold|booked|reserved|taken/.test(src) || /pointer-events-none/.test(at.className)) return 'taken';
      // Clicked: picked only once the map shows it selected (a seat taken
      // since turns unavailable instead). Clicked again if nothing changes.
      clicks[label] = (clicks[label] || 0) + 1;
      if (clicks[label] > 8) return 'taken';
      if (clicks[label] % 3 === 1) img.click();
      return 'wait';
    }
    return label === cfg.seat ? premiereTable() : 'missing';
  };
  // Renaissance: each seat a div#r_<row>_<col> whose name ("L23") is in the
  // hidden input #n_r_<row>_<col>. Free: class book_type_<category id>;
  // ours: book_type_lock; taken: book_type_done (sold) or book_type_locked
  // (held). A click asks the site to hold it, and it turns ours if it can.
  var rnsSeat = function (label) {
    var names = document.querySelectorAll('input[id^="n_r_"]');
    if (!names.length) return soldOut() ? 'soldout' : null;
    var name = Array.prototype.filter.call(names, function (n) { return norm(n.value) === norm(label); })[0];
    // A sold seat's name is in its tooltip instead.
    var el = name ? document.getElementById(name.id.slice(2)) :
      Array.prototype.filter.call(document.querySelectorAll('div.book_space[id^="r_"]'), function (d) {
        return norm(d.getAttribute('title') || d.getAttribute('data-bs-original-title')) === norm(label);
      })[0];
    if (!el) return 'missing';
    var c = el.classList;
    if (c.contains('book_type_lock')) {
      el.scrollIntoView({ block: 'center', inline: 'center' });
      return 'picked';
    }
    if (c.contains('book_type_done') || c.contains('book_type_locked')) return 'taken';
    if (c.contains('book_type_space') || c.contains('book_type_marker')) return 'missing';
    // Still asking the site about an earlier click.
    if (c.contains('disabledbutton')) return 'wait';
    clicks[label] = (clicks[label] || 0) + 1;
    if (clicks[label] > 8) return 'taken';
    if (clicks[label] % 3 === 1) el.click();
    return 'wait';
  };
  // elCinema: each seat a div.space#name_<section>_<seat> ("name_main_A5"):
  // state_empty with a .clickable_empty inside while free, state_reserved
  // when taken, and a .clickable_locked / state_locked once it's ours.
  var elSeat = function (label) {
    var spaces = document.querySelectorAll('div.space[id^="name_"]');
    if (!spaces.length) return soldOut() ? 'soldout' : null;
    var el = Array.prototype.filter.call(spaces, function (d) {
      var name = d.id.split('_').pop();
      return name && norm(name) === norm(label);
    })[0];
    if (!el) return 'missing';
    if (/state_locked/.test(el.className) || el.querySelector('.clickable_locked')) {
      el.scrollIntoView({ block: 'center', inline: 'center' });
      return 'picked';
    }
    var free = el.querySelector('.clickable_empty');
    if (!free) return /state_nothing/.test(el.className) ? 'missing' : 'taken';
    clicks[label] = (clicks[label] || 0) + 1;
    if (clicks[label] > 8) return 'taken';
    if (clicks[label] % 3 === 1) free.click();
    return 'wait';
  };
  // Otherwise a table, each row named by its letter in a cell of its own,
  // each seat a cell showing its number, clickable while free.
  var premiereTable = function () {
    var rows = Array.prototype.slice.call(document.querySelectorAll('tr')).filter(function (tr) {
      return Array.prototype.some.call(tr.cells, function (c) { return /^[A-Z]{1,2}\$/.test(text(c)); });
    });
    if (rows.length < 2) return soldOut() ? 'soldout' : null;
    var row = rows.filter(function (tr) {
      return Array.prototype.some.call(tr.cells, function (c) { return text(c) === norm(cfg.row); });
    })[0];
    if (!row) return 'missing';
    var cell = Array.prototype.filter.call(row.cells, function (c) { return text(c) === norm(cfg.number); })[0];
    if (!cell) return 'missing';
    var target = cell.querySelector('button, [role=button], input, a, div, span') || cell;
    var cls = (cell.className + ' ' + target.className).toLowerCase();
    if (/sold|booked|reserved|unavailable|blocked|disabled|taken/.test(cls) || target.disabled ||
        getComputedStyle(target).cursor === 'not-allowed') return 'taken';
    target.click();
    cell.scrollIntoView({ block: 'center', inline: 'center' });
    return 'picked';
  };
  // The seat, then the next best ones while it's taken (the app ranked
  // them), one step a tick: a seat map may first draw every seat free and
  // mark the taken ones a moment later, so nothing is decided until it has
  // stopped changing, and a click counts once the map shows it.
  var queue = [cfg.seat].concat(cfg.alts || []), at = 0, clicks = {}, lastMap = null, held = 0;
  var seatTick = function () {
    var map = Array.prototype.map.call(document.querySelectorAll('td img[alt], input[name="seat"], div.book_space[id^="r_"], div.space[id^="name_"]'), function (el) {
      return (el.getAttribute('src') || '') + (el.disabled ? 'x' : '') + (el.closest('td') || el).className;
    }).join('|');
    var settled = map !== '' && map === lastMap;
    lastMap = map;
    var pick = cfg.site === 'premiere' ? premiereSeat : cfg.site === 'renaissance' ? rnsSeat : cfg.site === 'elcinema' ? elSeat : voxSeat;
    if (!settled && !clicks[queue[at]]) {
      // Not drawn yet, or still changing: a sold-out page has no map at all.
      if (map === '' && soldOut()) { seatDone = true; say('soldout'); }
      return;
    }
    var r = pick(queue[at]);
    // Taken seats (and, among the others, ones not on this map) are skipped
    // in one go: a whole block can be sold.
    while ((r === 'taken' || (r === 'missing' && at > 0)) && at < queue.length - 1) {
      held = 0;
      r = pick(queue[++at]);
    }
    if (!r || r === 'wait') return;
    // Still selected a few ticks on: the taken seats can arrive late.
    if (r === 'picked') {
      if (++held < 4) return;
      seatDone = true; say(at === 0 ? 'picked' : 'alt:' + queue[at]); return;
    }
    seatDone = true;
    // Sold out, the seat not on the map, or every seat taken.
    say(r === 'soldout' || (r === 'missing' && at === 0) ? r : 'taken');
  };
  var tick = function () {
    if (!seatDone) seatTick();
    var filled = 0;
    Array.prototype.forEach.call(document.querySelectorAll('input:not([type=hidden]):not([type=checkbox]):not([type=radio])'), function (el) {
      if (done.has(el) || el.offsetParent === null) return;
      var k = what(el);
      if (!k) return;
      done.add(el);
      // A phone field may start with just its country code (+20) in it.
      var empty = !el.value || (k === 'phone' && /^\\+?\\d{0,4}\$/.test(el.value.trim()));
      // International form where the field asks for it (+20…).
      var intl = /^\\+/.test(el.value) || /\\+/.test(el.getAttribute('pattern') || '') || /^\\+/.test(el.placeholder);
      var v = k === 'phone' && intl ? cfg.phoneIntl : cfg[k];
      if (empty && v) { setValue(el, v); filled++; }
    });
    if (filled && !saidFilled) { saidFilled = true; say('filled'); }
    if (!saidPayment && onPayment()) { saidPayment = true; say('payment'); }
  };
  tick();
  setInterval(tick, 700);
})();
''';
}

/// Writes the saved card (number, month, year, year4, expiry, name) into
/// the payment form's fields, on the page and in frames of the same site;
/// returns how many it filled. Never the CVV. Run by callAsyncJavaScript, only
/// when the person taps for it after unlocking the card.
@visibleForTesting
const cardFillScript = r'''
var docs = [document];
Array.prototype.forEach.call(document.querySelectorAll('iframe'), function (f) {
  try { if (f.contentDocument) docs.push(f.contentDocument); } catch (e) {}
});
var key = function (el) {
  return [el.name, el.id, el.getAttribute('autocomplete'), el.placeholder, el.getAttribute('aria-label'),
    el.getAttribute('data-encrypted-name'), el.getAttribute('data-card')].join(' ').toLowerCase();
};
var setValue = function (el, v) {
  if (el.tagName === 'SELECT') {
    var o = Array.prototype.filter.call(el.options, function (o) {
      return o.value === v || o.text.trim() === v || (o.value !== '' && +o.value === +v);
    })[0];
    if (!o) return false;
    el.value = o.value;
  } else {
    // An input in a frame belongs to the frame's own window.
    var win = el.ownerDocument.defaultView || window;
    Object.getOwnPropertyDescriptor(win.HTMLInputElement.prototype, 'value').set.call(el, v);
  }
  ['focus', 'input', 'keyup', 'change', 'blur'].forEach(function (t) { el.dispatchEvent(new Event(t, { bubbles: true })); });
  return true;
};
var n = 0;
docs.forEach(function (doc) {
  Array.prototype.forEach.call(doc.querySelectorAll('input, select'), function (el) {
    // A dropdown always has a value: only a typed field counts as filled.
    if (el.type === 'hidden' || el.offsetParent === null || (el.tagName !== 'SELECT' && el.value)) return;
    var k = key(el);
    var hint = (el.placeholder || '').trim().toLowerCase();
    if (/cvv|cvc|csc|security|verification/.test(k)) return;
    var v = null;
    if (/cc-number|card.?num|cardnumber|card_no|ccnum|\bpan\b/.test(k)) v = number;
    else if (/month/.test(k) || hint === 'mm') v = month;
    else if (/year/.test(k) || hint === 'yy' || hint === 'yyyy') {
      var four = el.tagName === 'SELECT'
        ? Array.prototype.some.call(el.options, function (o) { return /^\d{4}$/.test(o.value); })
        : !(el.maxLength > 0 && el.maxLength <= 2);
      v = four ? year4 : year;
    }
    else if (/cc-exp|expir|exp.?date|mm.?yy/.test(k)) v = expiry;
    else if (/cc-name|card.?holder|holder|name.?on.?card/.test(k)) v = name;
    if (v && setValue(el, v)) n++;
  });
});
return n;
''';

/// The card button in the app bar: a labelled gold pill, not a bare icon,
/// so it's found; it pulses once the payment page shows.
/// Run in the payment box's own frame (cardFrameOrigins): says it's ready
/// over the `shebbakCard` channel, and fills the card the app sends there
/// when the person taps for it (cardFillScript), answering with the count.
@visibleForTesting
const cardFrameScript =
    '''
(function () {
  var channel = window.shebbakCard;
  if (!channel || window.__shebbakCard) return;
  window.__shebbakCard = true;
  var fill = function (number, month, year, year4, expiry, name) {
$cardFillScript
  };
  channel.onmessage = function (e) {
    var n = 0;
    try {
      var c = JSON.parse(e.data);
      n = fill(c.number, c.month, c.year, c.year4, c.expiry, c.name);
    } catch (x) {}
    channel.postMessage('filled:' + n);
  };
  var ready = function () { channel.postMessage('ready'); };
  if (document.readyState === 'loading') document.addEventListener('DOMContentLoaded', ready);
  else ready();
})();
''';

class _CardButton extends StatefulWidget {
  const _CardButton({required this.onPressed, required this.glow});

  final VoidCallback onPressed;
  final bool glow;

  @override
  State<_CardButton> createState() => _CardButtonState();
}

class _CardButtonState extends State<_CardButton>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didUpdateWidget(_CardButton old) {
    super.didUpdateWidget(old);
    if (widget.glow && !_pulse.isAnimating) _pulse.repeat(reverse: true);
    if (!widget.glow && _pulse.isAnimating) _pulse.reset();
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _pulse,
    builder: (context, child) => Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          if (widget.glow)
            BoxShadow(
              color: AppColors.gold.withValues(alpha: 0.7 * _pulse.value),
              blurRadius: 14 * _pulse.value,
              spreadRadius: 3 * _pulse.value,
            ),
        ],
      ),
      child: child,
    ),
    child: FilledButton.icon(
      onPressed: widget.onPressed,
      icon: const Icon(Icons.credit_card, size: 18),
      label: Text(
        tr('الكارت', 'Card'),
        style: AppText.body(
          13,
          weight: FontWeight.w700,
          color: AppColors.palette.onGold,
        ),
      ),
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.gold,
        foregroundColor: AppColors.palette.onGold,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        minimumSize: const Size(0, 36),
        visualDensity: VisualDensity.compact,
      ),
    ),
  );
}

class _Banner extends StatelessWidget {
  const _Banner({
    required this.message,
    required this.warn,
    this.icon,
    this.action,
  });

  final String message;
  final bool warn;
  final IconData? icon;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    // Gold with its own ink: readable in both themes.
    final ink = AppColors.palette.onGold;
    return Material(
      color: warn ? AppColors.amber : AppColors.gold,
      child: SafeArea(
        top: false,
        bottom: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 8, 10),
          child: Row(
            children: [
              Icon(
                icon ?? (warn ? Icons.info_outline : Icons.event_seat_outlined),
                size: 22,
                color: ink,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  message,
                  style: AppText.body(
                    14.5,
                    weight: FontWeight.w700,
                    color: ink,
                  ),
                ),
              ),
              ?action,
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailsSheet extends StatefulWidget {
  const _DetailsSheet({required this.details});
  final BookingDetails details;

  @override
  State<_DetailsSheet> createState() => _DetailsSheetState();
}

class _DetailsSheetState extends State<_DetailsSheet> {
  late final _name = TextEditingController(text: widget.details.name);
  late final _email = TextEditingController(text: widget.details.email);
  late final _phone = TextEditingController(text: widget.details.phone);

  @override
  void dispose() {
    _name.dispose();
    _email.dispose();
    _phone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(
      20,
      20,
      20,
      20 + MediaQuery.viewInsetsOf(context).bottom,
    ),
    child: SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            tr('بياناتك للحجز', 'Your booking details'),
            style: AppText.display(20),
          ),
          const SizedBox(height: 6),
          Text(
            tr(
              'بنكتبها لك في صفحة الحجز. متشالة على موبايلك بس، ومش بتتبعت لينا.',
              'We fill these in on the booking page. They stay on your phone and are never sent to us.',
            ),
            style: AppText.body(13, color: AppColors.muted),
          ),
          const SizedBox(height: 16),
          _field(_name, tr('الاسم بالإنجليزي', 'Name'), TextInputType.name, [
            AutofillHints.name,
          ]),
          _field(_email, tr('الإيميل', 'Email'), TextInputType.emailAddress, [
            AutofillHints.email,
          ]),
          _field(
            _phone,
            tr('رقم الموبايل', 'Mobile number'),
            TextInputType.phone,
            [AutofillHints.telephoneNumber],
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () async {
              await widget.details.save(
                name: _name.text,
                email: _email.text,
                phone: _phone.text,
              );
              if (context.mounted) Navigator.of(context).pop(true);
            },
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.gold,
              foregroundColor: AppColors.palette.onGold,
            ),
            child: Text(
              tr('احفظ', 'Save'),
              style: AppText.body(
                15,
                weight: FontWeight.w700,
                color: AppColors.palette.onGold,
              ),
            ),
          ),
        ],
      ),
    ),
  );

  Widget _field(
    TextEditingController c,
    String label,
    TextInputType type,
    List<String> hints,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 12),
    child: TextField(
      controller: c,
      keyboardType: type,
      autofillHints: hints,
      textDirection: TextDirection.ltr,
      decoration: InputDecoration(labelText: label),
    ),
  );
}

/// The card's details to copy one at a time, for a payment form the app
/// can't reach. Each copy leaves the clipboard after [clipLifetime].
class _CopyCard extends StatelessWidget {
  const _CopyCard({
    required this.card,
    required this.label,
    required this.onCopy,
  });

  final CardDetails card;
  final String label;
  final Future<void> Function(String text) onCopy;

  @override
  Widget build(BuildContext context) {
    Widget row(String title, String shown, String value) => ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(title, style: AppText.body(13, color: AppColors.muted)),
      subtitle: Text(
        shown,
        textDirection: TextDirection.ltr,
        style: AppText.body(16, weight: FontWeight.w700),
      ),
      trailing: FilledButton.tonalIcon(
        onPressed: () async {
          await onCopy(value);
          if (context.mounted) {
            ScaffoldMessenger.of(context)
              ..hideCurrentSnackBar()
              ..showSnackBar(
                SnackBar(
                  content: Text(
                    tr(
                      'اتنسخ · الصقه في صفحة الدفع، وهيتمسح بعد ${clipLifetime.inSeconds} ثانية',
                      'Copied · paste it on the payment page; it’s cleared in ${clipLifetime.inSeconds} seconds',
                    ),
                    style: AppText.body(13),
                  ),
                ),
              );
          }
        },
        icon: const Icon(Icons.copy, size: 18),
        label: Text(tr('انسخ', 'Copy')),
      ),
    );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(label, style: AppText.display(20)),
            const SizedBox(height: 6),
            Text(
              tr(
                'ما قدرناش نكتبه في الصفحة دي. انسخ كل حاجة والصقها في خانتها، والـ CVV اكتبه بنفسك.',
                'We couldn’t fill this page. Copy each detail into its field, and type the CVV yourself.',
              ),
              style: AppText.body(13, color: AppColors.muted),
            ),
            const SizedBox(height: 8),
            row(
              tr('رقم الكارت', 'Card number'),
              '•••• •••• •••• ${card.number.substring(card.number.length - 4)}',
              card.number,
            ),
            row(tr('التاريخ', 'Expiry'), card.expiry, card.expiry),
            if (card.name.isNotEmpty)
              row(tr('الاسم على الكارت', 'Name on card'), card.name, card.name),
          ],
        ),
      ),
    );
  }
}
