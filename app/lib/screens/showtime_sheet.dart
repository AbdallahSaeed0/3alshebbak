import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/halls.dart';
import '../data/models.dart';
import '../services/hall_lookup.dart';
import '../theme.dart';
import 'booking_screen.dart';
import 'seat_view_screen.dart';
import '../util/links.dart';
import '../util/format.dart';
import '../widgets/common.dart';
import '../widgets/share_card.dart';
import '../util/i18n.dart';

Future<void> showShowtimeSheet(BuildContext context, Showtime showtime) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: Colors.transparent,
    barrierColor: AppColors.scrim,
    isScrollControlled: true,
    builder: (_) => _ShowtimeSheet(showtime: showtime),
  );
}

/// Whose site a booking link opens, for the button label.
String bookingSite(String url) {
  final host = Uri.tryParse(url)?.host ?? '';
  if (host.contains('vox')) return 'VOX';
  if (host.contains('premiere')) return 'Premiere';
  if (host.contains('rnscinemas')) return 'Renaissance';
  if (host.contains('scenecinemas')) return 'Scene';
  if (host.contains('elcinema')) return 'elCinema';
  return tr('السينما', 'Cinema');
}

/// The show as a ticket: movie, a big start time, the details, a tear line,
/// then "book on the cinema's own site" — we never sell tickets ourselves.
class _ShowtimeSheet extends StatelessWidget {
  const _ShowtimeSheet({required this.showtime});

  final Showtime showtime;

  @override
  Widget build(BuildContext context) {
    final data = AppScope.of(context);
    final movie = data.movie(showtime.movieId);
    final cinema = data.cinema(showtime.cinemaId);
    final wall = showtime.wallClock;
    final until = showtime.startsAt.difference(data.now);
    final booking = showtime.bookingUrl;
    // Start building the 3D hall now, so it opens at once from the button.
    final seatHall = Halls.instance?.forShowtime(showtime);
    if (seatHall != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          SeatViewPreload.warm(
            context,
            seatHall,
            movie: movie,
            bookingUrl: booking,
          );
        }
      });
    }

    Widget field(String label, String value) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: AppText.body(11, color: AppColors.muted)),
        Text(value, style: AppText.body(14, weight: FontWeight.w700)),
      ],
    );

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Container(
              decoration: BoxDecoration(
                color: AppColors.surface,
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: AppColors.perforation),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 14),
                  const Center(child: MarqueeBulbs(count: 11)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                    child: Row(
                      children: [
                        Poster(movie: movie, width: 52, height: 78, radius: 8),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                movie.displayTitle,
                                style: AppText.display(26),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 18),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          clock(wall),
                          textDirection: TextDirection.ltr,
                          style: AppText.numerals(84, color: AppColors.gold)
                              .copyWith(
                                shadows: [
                                  Shadow(
                                    color: AppColors.gold.withValues(
                                      alpha: 0.35,
                                    ),
                                    blurRadius: 24,
                                  ),
                                ],
                              ),
                        ),
                        const SizedBox(width: 10),
                        Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                wall.hour < 12 ? 'صباحًا' : 'مساءً',
                                style: AppText.body(
                                  16,
                                  weight: FontWeight.w700,
                                ),
                              ),
                              Text(
                                startsIn(until),
                                style: AppText.body(
                                  12,
                                  color: AppColors.amber,
                                  weight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 20),
                    child: Column(
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: field(
                                tr('اليوم', 'Day'),
                                dayLabel(showtime.businessDate),
                              ),
                            ),
                            Expanded(
                              child: field(
                                tr('السينما', 'Cinema'),
                                cinema.label,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        Row(
                          children: [
                            Expanded(
                              child: field(
                                tr('النوع', 'Format'),
                                showtime.format,
                              ),
                            ),
                            Expanded(
                              child: switch ((
                                showtime.priceEgp,
                                data.usualPrice(showtime),
                              )) {
                                (final price?, _) => field(
                                  tr('السعر', 'Price'),
                                  tr('$price جنيه', 'EGP $price'),
                                ),
                                // Not listed for this show: what it usually
                                // costs there, marked as such.
                                (null, final usual?) => field(
                                  tr('السعر المعتاد', 'Usual price'),
                                  tr('≈ $usual جنيه', '≈ EGP $usual'),
                                ),
                                _ => field(
                                  tr('السعر', 'Price'),
                                  tr('على موقع الحجز', 'On the booking site'),
                                ),
                              },
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(
                    height: 2,
                    child: Perforation(vertical: false),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        // The hall's seat map and the view from each seat,
                        // when we know which hall the show is in.
                        // VOX names the hall only on the booking page:
                        // looked up when tapped.
                        if (seatHall != null ||
                            HallLookup.instance.canLookUp(showtime)) ...[
                          _SeatViewButton(
                            showtime: showtime,
                            hall: seatHall,
                            movie: movie,
                            bookingUrl: booking,
                          ),
                          const SizedBox(height: 10),
                        ],
                        if (booking != null)
                          FilledButton.icon(
                            // VOX and Premiere open in the app, with the
                            // saved details filled in; others in the browser.
                            onPressed: () => canBookInApp(booking)
                                ? openBooking(context, booking)
                                : openSite(booking),
                            icon: Icon(
                              canBookInApp(booking)
                                  ? Icons.event_seat_outlined
                                  : Icons.open_in_new,
                              size: 18,
                            ),
                            label: Text(
                              tr(
                                'احجز على موقع ${bookingSite(booking)}',
                                'Book on ${bookingSite(booking)}',
                              ),
                            ),
                            style: FilledButton.styleFrom(
                              backgroundColor: AppColors.gold,
                              foregroundColor: AppColors.onGold,
                              minimumSize: const Size.fromHeight(56),
                              textStyle: AppText.body(
                                16,
                                weight: FontWeight.w700,
                              ),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                          ),
                        const SizedBox(height: 10),
                        OutlinedButton.icon(
                          onPressed: () => shareShowtimes(
                            context,
                            movie: movie,
                            shows: [showtime],
                            heading: tr('تيجي معايا؟ 🍿', 'Coming along? 🍿'),
                            text:
                                '${movie.displayTitle} — ${clock(wall)} ${period(wall)}${tr('،', ',')} '
                                '${dayLabel(showtime.businessDate)}\n${cinema.label} · ${showtime.format}'
                                '${booking != null ? '\n$booking' : ''}',
                          ),
                          icon: const Icon(Icons.ios_share, size: 18),
                          label: Text(tr('ابعتها لصحابك', 'Send to friends')),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.text,
                            side: BorderSide(color: AppColors.perforation),
                            minimumSize: const Size.fromHeight(48),
                            textStyle: AppText.body(
                              14,
                              weight: FontWeight.w600,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(12),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          cinema.attribution != null
                              ? tr(
                                  'المواعيد من ${cinema.attribution} · الحجز والدفع على موقع السينما',
                                  'Times from ${cinema.attribution} · booking and payment on the cinema\'s site',
                                )
                              : tr(
                                  'الحجز والدفع بيتم على موقع السينما نفسه',
                                  'Booking and payment happen on the cinema\'s own site',
                                ),
                          textAlign: TextAlign.center,
                          style: AppText.body(12, color: AppColors.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Which seat is best?": opens the hall's seat view, looking the hall up
/// first when only the booking page names it (VOX).
class _SeatViewButton extends StatefulWidget {
  const _SeatViewButton({
    required this.showtime,
    required this.hall,
    required this.movie,
    required this.bookingUrl,
  });

  final Showtime showtime;
  final Hall? hall;
  final Movie movie;
  final String? bookingUrl;

  @override
  State<_SeatViewButton> createState() => _SeatViewButtonState();
}

class _SeatViewButtonState extends State<_SeatViewButton> {
  bool _looking = false;
  bool _notFound = false;

  Future<void> _open() async {
    var hall = widget.hall;
    if (hall == null) {
      setState(() {
        _looking = true;
        _notFound = false;
      });
      hall = await HallLookup.instance.hallOf(widget.showtime, widget.movie);
      if (!mounted) return;
      setState(() {
        _looking = false;
        _notFound = hall == null;
      });
      if (hall == null) return;
    }
    openSeatView(
      context,
      hall,
      movie: widget.movie,
      bookingUrl: widget.bookingUrl,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        OutlinedButton.icon(
          onPressed: _looking ? null : _open,
          icon: _looking
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.event_seat_outlined, size: 18),
          label: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _looking
                    ? tr('بندوّر على الصالة…', 'Finding the hall…')
                    : tr('أنهي كرسي أحسن؟', 'Which seat is best?'),
              ),
              const SizedBox(width: 8),
              const BetaTag(),
            ],
          ),
        ),
        if (_notFound)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              tr(
                'مقدرناش نعرف العرض ده في أنهي صالة',
                "We couldn’t tell which hall this show’s in",
              ),
              textAlign: TextAlign.center,
              style: AppText.body(12, color: AppColors.muted),
            ),
          ),
      ],
    );
  }
}
