import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../services/push.dart';
import '../services/usage.dart';
import 'supabase_repository.dart';

/// One message in a feedback thread.
typedef FeedbackLine = ({String body, DateTime at, bool fromMe});

/// A message this phone sent from the feedback page, and the conversation
/// that followed: our answers from the stats dashboard and its own replies.
class FeedbackThread {
  const FeedbackThread({
    required this.id,
    required this.kind,
    required this.lines,
  });

  final int id;
  final String kind;

  /// Oldest first; the first is the message that opened the thread.
  final List<FeedbackLine> lines;

  FeedbackLine get first => lines.first;
  FeedbackLine get last => lines.last;
  bool get answered => lines.any((l) => !l.fromMe);

  /// The last word is ours: the sender hasn't answered back yet.
  bool get awaitingThem => !last.fromMe;

  /// From `my_feedback`; anything malformed is skipped.
  static List<FeedbackThread> parse(Object? json) => [
    if (json is List)
      for (final m in json)
        if (m is Map &&
            m['id'] is num &&
            m['message'] is String &&
            m['created_at'] is String)
          FeedbackThread(
            id: (m['id'] as num).toInt(),
            kind: m['kind'] is String ? m['kind'] as String : 'other',
            lines: [
              (
                body: m['message'] as String,
                at: DateTime.parse(m['created_at'] as String),
                fromMe: true,
              ),
              if (m['replies'] is List)
                for (final r in m['replies'] as List)
                  if (r is Map &&
                      r['body'] is String &&
                      r['created_at'] is String)
                    (
                      body: r['body'] as String,
                      at: DateTime.parse(r['created_at'] as String),
                      fromMe: r['from_user'] == true,
                    ),
            ],
          ),
  ];
}

/// The feedback RPCs in Supabase (20261215120000_feedback_replies.sql).
class FeedbackApi {
  FeedbackApi([this._client]);

  final http.Client? _client;

  static Uri _rpc(String name) =>
      Uri.parse('${SupabaseShowtimesRepository.url}/rest/v1/rpc/$name');
  static Map<String, String> get _headers => {
    ...SupabaseShowtimesRepository.headers,
    'Content-Profile': 'shebbak',
    'Content-Type': 'application/json',
  };

  Future<T> _with<T>(Future<T> Function(http.Client c) run) async {
    final client = _client ?? http.Client();
    try {
      return await run(client);
    } finally {
      if (_client == null) client.close();
    }
  }

  /// This phone's threads, newest activity first; null when it couldn't ask
  /// (offline, or a server without the threads yet).
  Future<List<FeedbackThread>?> mine() => _with((c) async {
    try {
      final res = await c
          .post(
            _rpc('my_feedback'),
            headers: _headers,
            body: jsonEncode({'p_install': await Usage.installId()}),
          )
          .timeout(const Duration(seconds: 15));
      if (res.statusCode >= 300) return null;
      return FeedbackThread.parse(jsonDecode(utf8.decode(res.bodyBytes)));
    } catch (e) {
      debugPrint('Feedback threads not loaded: $e');
      return null;
    }
  });

  /// Writes back in a thread. Sends the push token too, so our next answer
  /// can arrive as a notification.
  Future<bool> reply(int feedbackId, String body) => _with((c) async {
    try {
      final token = await Push.instance.tokenIfOn().catchError((_) => null);
      final res = await c
          .post(
            _rpc('reply_feedback'),
            headers: _headers,
            body: jsonEncode({
              'p_install': await Usage.installId(),
              'p_feedback': feedbackId,
              'p_body': body,
              'p_token': token,
            }),
          )
          .timeout(const Duration(seconds: 20));
      return res.statusCode < 300 && res.body.trim() == 'true';
    } catch (e) {
      debugPrint('Feedback reply not sent: $e');
      return false;
    }
  });
}
