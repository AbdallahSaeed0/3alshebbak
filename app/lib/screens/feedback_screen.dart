import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../data/feedback.dart';
import '../data/supabase_repository.dart';
import '../services/app_version.dart';
import '../services/push.dart';
import '../services/usage.dart';
import '../theme.dart';
import '../util/i18n.dart';
import 'feedback_thread_screen.dart';

/// Opens the feedback page; with [thread], that conversation on top of it
/// (a tapped "we answered" notification).
void openFeedback(BuildContext context, {int? thread}) => Navigator.of(
  context,
).push(MaterialPageRoute<void>(builder: (_) => FeedbackScreen(thread: thread)));

/// "Send us your thoughts": a complaint, an idea, a wrong showtime. It goes
/// to Supabase (`submit_feedback`), with the push token when notifications
/// are on. Each message opens a conversation: the developer answers from the
/// stats dashboard, and "Your messages" on top lists them, each opening as a
/// chat where the sender can write back (feedback_thread_screen.dart).
class FeedbackScreen extends StatefulWidget {
  const FeedbackScreen({super.key, this.client, this.thread});

  @visibleForTesting
  final http.Client? client;

  /// A conversation to open as soon as the list has loaded.
  final int? thread;

  @override
  State<FeedbackScreen> createState() => _FeedbackScreenState();
}

class _FeedbackScreenState extends State<FeedbackScreen> {
  final _message = TextEditingController();
  final _contact = TextEditingController();
  String _kind = 'idea';
  bool _sending = false;
  List<FeedbackThread> _mine = const [];
  late final _api = FeedbackApi(widget.client);

  static Uri _rpc(String name) =>
      Uri.parse('${SupabaseShowtimesRepository.url}/rest/v1/rpc/$name');
  static Map<String, String> get _headers => {
    ...SupabaseShowtimesRepository.headers,
    'Content-Profile': 'shebbak',
    'Content-Type': 'application/json',
  };

  @override
  void initState() {
    super.initState();
    _loadMine().then((_) {
      final id = widget.thread;
      if (id == null || !mounted) return;
      for (final t in _mine) {
        if (t.id == id) {
          _openThread(t);
          return;
        }
      }
    });
  }

  /// This phone's conversations. Quietly nothing when offline (or before the
  /// server has them).
  Future<void> _loadMine() async {
    final list = await _api.mine();
    if (list != null && mounted) setState(() => _mine = list);
  }

  Future<void> _openThread(FeedbackThread t) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FeedbackThreadScreen(thread: t, api: _api),
      ),
    );
    // They may have written back.
    _loadMine();
  }

  static List<(String, String, IconData)> get _kinds => [
    ('idea', tr('اقتراح', 'Idea'), Icons.lightbulb_outline),
    (
      'complaint',
      tr('شكوى', 'Complaint'),
      Icons.sentiment_dissatisfied_outlined,
    ),
    ('showtimes', tr('ميعاد غلط', 'Wrong showtime'), Icons.event_busy_outlined),
    ('other', tr('حاجة تانية', 'Something else'), Icons.chat_bubble_outline),
  ];

  @override
  void dispose() {
    _message.dispose();
    _contact.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    final text = _message.text.trim();
    final messenger = ScaffoldMessenger.of(context);
    if (text.length < 3) {
      messenger.showSnackBar(
        SnackBar(
          content: Text(tr('اكتب رسالتك الأول', 'Write your message first')),
        ),
      );
      return;
    }
    setState(() => _sending = true);
    final client = widget.client ?? http.Client();
    var ok = false;
    try {
      final args = {
        'p_kind': _kind,
        'p_message': text,
        'p_contact': _contact.text.trim(),
        'p_platform': kIsWeb ? 'web' : defaultTargetPlatform.name,
        'p_version': await appVersion().catchError((_) => ''),
        'p_install': await Usage.installId(),
      };
      // So an answer can arrive as a notification.
      final token = await Push.instance.tokenIfOn().catchError((_) => null);
      Future<http.Response> submit(Map<String, Object?> body) => client
          .post(
            _rpc('submit_feedback'),
            headers: _headers,
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 20));
      var res = await submit({...args, 'p_token': ?token});
      // A server without the token argument yet: send it the old way.
      if (token != null && res.statusCode == 404) res = await submit(args);
      ok = res.statusCode < 300 && res.body.trim() == 'true';
    } catch (e) {
      debugPrint('Feedback not sent: $e');
    } finally {
      if (widget.client == null) client.close();
    }
    if (!mounted) return;
    setState(() => _sending = false);
    if (ok) {
      // It joins "Your messages" above, where our answer will show up.
      _message.clear();
      _loadMine();
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            tr(
              'وصلتنا، شكرًا إنك قلتلنا 🙏 ردّنا هيظهر في «رسايلك».',
              'Got it, thanks for telling us 🙏 Our reply will show in "Your messages".',
            ),
          ),
        ),
      );
    } else {
      messenger.showSnackBar(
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
    final field = InputDecoration(
      filled: true,
      fillColor: AppColors.raised,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(14),
        borderSide: BorderSide.none,
      ),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(
          tr('ابعتلنا رأيك', 'Send feedback'),
          style: AppText.display(22),
        ),
        backgroundColor: AppColors.background,
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 40),
        children: [
          // Conversations first, like support tickets.
          if (_mine.isNotEmpty) ...[
            Text(tr('رسايلك', 'Your messages'), style: AppText.display(18)),
            const SizedBox(height: 8),
            for (final t in _mine) ...[
              _ThreadTile(t, onTap: () => _openThread(t)),
              const SizedBox(height: 8),
            ],
            const SizedBox(height: 20),
            Text(tr('رسالة جديدة', 'New message'), style: AppText.display(18)),
            const SizedBox(height: 6),
          ],
          Text(
            tr(
              'عندك شكوى، أو فكرة تخلّي التطبيق أحسن، أو لقيت ميعاد غلط؟ قولنا وهنقراها كلها.',
              'A complaint, an idea to make the app better, or a wrong showtime? Tell us — we read every one.',
            ),
            style: AppText.body(14, color: AppColors.muted),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final (id, label, icon) in _kinds)
                ChoiceChip(
                  selected: _kind == id,
                  onSelected: (_) => setState(() => _kind = id),
                  avatar: Icon(icon, size: 18),
                  label: Text(label),
                ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _message,
            minLines: 5,
            maxLines: 10,
            maxLength: 4000,
            textInputAction: TextInputAction.newline,
            decoration: field.copyWith(
              hintText: _kind == 'showtimes'
                  ? tr(
                      'أنهي فيلم وأنهي سينما، والميعاد الصح إيه؟',
                      'Which film, which cinema, and what’s the right time?',
                    )
                  : tr('اكتب هنا…', 'Write here…'),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _contact,
            maxLength: 200,
            keyboardType: TextInputType.emailAddress,
            decoration: field.copyWith(
              hintText: tr(
                'إيميلك أو رقمك لو عايزنا نرد عليك (اختياري)',
                'Your email or number if you\'d like a reply (optional)',
              ),
            ),
          ),
          const SizedBox(height: 12),
          FilledButton.icon(
            onPressed: _sending ? null : _send,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.gold,
              foregroundColor: AppColors.onGold,
              minimumSize: const Size.fromHeight(52),
              textStyle: AppText.body(15, weight: FontWeight.w700),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
              ),
            ),
            icon: _sending
                ? SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: AppColors.onGold,
                    ),
                  )
                : const Icon(Icons.send_rounded, size: 18),
            label: Text(tr('ابعت', 'Send')),
          ),
        ],
      ),
    );
  }
}

/// One conversation in "Your messages": how it started, and the latest word.
class _ThreadTile extends StatelessWidget {
  const _ThreadTile(this.t, {required this.onTap});
  final FeedbackThread t;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final last = t.last;
    final status = !t.answered
        ? tr('وصلتنا، ولسه ما ردّيناش', 'Received, no reply yet')
        : t.awaitingThem
        ? tr('ردّينا عليك', 'We replied')
        : tr('ردّك وصلنا', 'Your reply reached us');
    // A conversation with a reply they haven't answered stands out: a gold
    // wash, a gold rim and a "new reply" pill, clear in dark mode too.
    final fresh = t.awaitingThem;
    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(14),
      side: fresh
          ? BorderSide(color: AppColors.gold, width: 1.5)
          : BorderSide.none,
    );
    return Material(
      color: fresh
          ? Color.alphaBlend(
              AppColors.gold.withValues(alpha: AppColors.isDark ? 0.2 : 0.16),
              AppColors.raised,
            )
          : AppColors.raised,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (fresh) ...[
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 3,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.gold,
                          borderRadius: BorderRadius.circular(20),
                        ),
                        // Dark ink in both themes: white on the light theme's
                        // deeper gold reads too faint at this size.
                        child: Text(
                          tr('ردّ جديد', 'New reply'),
                          style: AppText.body(
                            12,
                            color: const Color(0xFF1A1206),
                            weight: FontWeight.w700,
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Text(
                      t.first.body,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppText.body(14, weight: FontWeight.w600),
                    ),
                    if (t.lines.length > 1) ...[
                      const SizedBox(height: 2),
                      Text(
                        '${last.fromMe ? tr('إنت: ', 'You: ') : tr('عالشباك: ', 'عالشباك: ')}${last.body}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppText.body(
                          13,
                          color: fresh ? AppColors.text : AppColors.muted,
                          weight: fresh ? FontWeight.w600 : FontWeight.w400,
                        ),
                      ),
                    ],
                    const SizedBox(height: 4),
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            '$status · ${feedbackWhen(last.at)}',
                            style: AppText.body(
                              12,
                              color: AppColors.muted,
                              weight: t.awaitingThem
                                  ? FontWeight.w700
                                  : FontWeight.w400,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Icon(
                Icons.chevron_right_rounded,
                color: fresh ? AppColors.gold : AppColors.muted,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
