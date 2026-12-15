import 'package:flutter/material.dart';

import '../data/app_data.dart';
import '../data/feedback.dart';
import '../theme.dart';
import '../util/format.dart';
import '../util/i18n.dart';

/// "النهارده 4:23 م", "امبارح 9:10 ص", else the day (Cairo time).
String feedbackWhen(DateTime at, {DateTime? now}) {
  final wall = cairoWallClock(at);
  final today = cairoWallClock(now ?? DateTime.now());
  final ago = DateTime(
    today.year,
    today.month,
    today.day,
  ).difference(DateTime(wall.year, wall.month, wall.day)).inDays;
  final day = switch (ago) {
    0 => tr('النهارده', 'Today'),
    1 => tr('امبارح', 'Yesterday'),
    _ => dayLabel(wall.toIso8601String().substring(0, 10)),
  };
  return '$day ${clock(wall)} ${period(wall)}';
}

/// One feedback conversation as a chat: the message that opened it, our
/// answers from the stats dashboard, and the sender's replies, with a box to
/// write back (`reply_feedback`).
class FeedbackThreadScreen extends StatefulWidget {
  const FeedbackThreadScreen({
    super.key,
    required this.thread,
    required this.api,
  });

  final FeedbackThread thread;
  final FeedbackApi api;

  @override
  State<FeedbackThreadScreen> createState() => _FeedbackThreadScreenState();
}

class _FeedbackThreadScreenState extends State<FeedbackThreadScreen> {
  final _text = TextEditingController();
  late FeedbackThread _thread = widget.thread;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  /// The newest state of this conversation (an answer may have just come).
  Future<void> _refresh() async {
    final list = await widget.api.mine();
    if (list == null || !mounted) return;
    for (final t in list) {
      if (t.id == _thread.id) {
        setState(() => _thread = t);
        return;
      }
    }
  }

  Future<void> _send() async {
    final body = _text.text.trim();
    if (body.isEmpty || _sending) return;
    setState(() => _sending = true);
    final ok = await widget.api.reply(_thread.id, body);
    if (!mounted) return;
    setState(() {
      _sending = false;
      if (ok) {
        _text.clear();
        _thread = FeedbackThread(
          id: _thread.id,
          kind: _thread.kind,
          lines: [
            ..._thread.lines,
            (body: body, at: DateTime.now(), fromMe: true),
          ],
        );
      }
    });
    if (!ok) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'ما اتبعتتش. اتأكد من النت وجرّب تاني.',
              'Didn’t go through. Check your internet and try again.',
            ),
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final lines = _thread.lines;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('رسالتك', 'Your message'), style: AppText.display(22)),
        backgroundColor: AppColors.background,
      ),
      body: Column(
        children: [
          Expanded(
            child: RefreshIndicator(
              onRefresh: _refresh,
              color: AppColors.gold,
              // Newest at the bottom, scrolled there from the start.
              child: ListView(
                reverse: true,
                padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
                children: [
                  if (!_thread.answered) const _NotYet(),
                  for (final line in lines.reversed) _Bubble(line),
                ],
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Container(
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
              decoration: BoxDecoration(
                color: AppColors.surface,
                border: Border(top: BorderSide(color: AppColors.hairline)),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _text,
                      minLines: 1,
                      maxLines: 5,
                      maxLength: 4000,
                      textInputAction: TextInputAction.newline,
                      decoration: InputDecoration(
                        hintText: tr('اكتب ردّك…', 'Write a reply…'),
                        counterText: '',
                        filled: true,
                        fillColor: AppColors.raised,
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(22),
                          borderSide: BorderSide.none,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filled(
                    tooltip: tr('ابعت', 'Send'),
                    onPressed: _sending ? null : _send,
                    style: IconButton.styleFrom(
                      backgroundColor: AppColors.gold,
                      foregroundColor: AppColors.onGold,
                      minimumSize: const Size.square(46),
                    ),
                    icon: _sending
                        ? SizedBox.square(
                            dimension: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: AppColors.onGold,
                            ),
                          )
                        : const Icon(Icons.send_rounded, size: 20),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NotYet extends StatelessWidget {
  const _NotYet();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 10),
    child: Text(
      tr(
        'وصلتنا، وهنرد عليك هنا. لو الإشعارات شغالة هيوصلك إشعار.',
        'We got it and will reply here. With notifications on, you’ll get one.',
      ),
      textAlign: TextAlign.center,
      style: AppText.body(13, color: AppColors.muted),
    ),
  );
}

/// The sender's own messages at the end side, like any chat app; ours at the
/// start, framed in gold (too faint for small text on white, so a border).
class _Bubble extends StatelessWidget {
  const _Bubble(this.line);
  final FeedbackLine line;

  @override
  Widget build(BuildContext context) {
    final mine = line.fromMe;
    return Align(
      alignment: mine
          ? AlignmentDirectional.centerEnd
          : AlignmentDirectional.centerStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.8,
        ),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 5),
          padding: const EdgeInsets.fromLTRB(12, 9, 12, 8),
          decoration: BoxDecoration(
            color: mine ? AppColors.raised : AppColors.surface,
            borderRadius: BorderRadius.circular(16),
            border: mine ? null : Border.all(color: AppColors.goldEdge),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!mine) ...[
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.reply_rounded, size: 15, color: AppColors.gold),
                    const SizedBox(width: 5),
                    Text(
                      'عالشباك',
                      style: AppText.body(12, weight: FontWeight.w700),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
              ],
              SelectableText(line.body, style: AppText.body(15)),
              const SizedBox(height: 3),
              Text(
                feedbackWhen(line.at),
                style: AppText.body(11, color: AppColors.muted),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
