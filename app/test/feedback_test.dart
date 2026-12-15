import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shebbak/data/feedback.dart';
import 'package:shebbak/screens/feedback_screen.dart';

void main() {
  const mine = [
    {
      'id': 8,
      'created_at': '2026-12-15T17:51:00Z',
      'kind': 'idea',
      'message': 'can you add credit cards?',
      'replies': [
        {
          'created_at': '2026-12-15T18:30:00Z',
          'body': 'Not yet, but soon.',
          'from_user': false,
        },
        {
          'created_at': '2026-12-15T18:40:00Z',
          'body': 'thanks!',
          'from_user': true,
        },
      ],
    },
    {
      'id': 7,
      'created_at': '2026-12-12T09:14:00Z',
      'kind': 'other',
      'message': 'الابلكشن تحفه',
      'replies': <Object>[],
    },
  ];

  http.Response json(Object body) =>
      http.Response.bytes(utf8.encode(jsonEncode(body)), 200);

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'shebbak',
      packageName: 'com.shebbak.shebbak',
      version: '1.0.4',
      buildNumber: '20',
      buildSignature: '',
    );
  });

  test('threads parse both sides, oddities skipped', () {
    final list = FeedbackThread.parse([
      ...mine,
      {'id': 1, 'message': 7},
      'junk',
    ]);
    expect(list, hasLength(2));
    final t = list.first;
    expect(t.id, 8);
    expect(t.lines.map((l) => l.fromMe), [true, false, true]);
    expect(t.answered, isTrue);
    expect(t.awaitingThem, isFalse);
    expect(list.last.answered, isFalse);
    expect(FeedbackThread.parse(null), isEmpty);
  });

  testWidgets('the page lists conversations; one opens as a chat to answer', (
    tester,
  ) async {
    final replies = <Map>[];
    final client = MockClient((req) async {
      final body = jsonDecode(req.body) as Map;
      expect(body['p_install'], isNotNull);
      if (req.url.path.endsWith('reply_feedback')) {
        replies.add(body);
        return http.Response('true', 200);
      }
      return json(mine);
    });
    await tester.pumpWidget(MaterialApp(home: FeedbackScreen(client: client)));
    await tester.pumpAndSettle();
    expect(find.text('can you add credit cards?'), findsOneWidget);
    expect(find.text('الابلكشن تحفه'), findsOneWidget);
    // Conversations come before the form.
    expect(
      tester.getTopLeft(find.text('can you add credit cards?')).dy,
      lessThan(tester.getTopLeft(find.byType(TextField).first).dy),
    );

    await tester.tap(find.text('can you add credit cards?'));
    await tester.pumpAndSettle();
    expect(find.text('Not yet, but soon.'), findsOneWidget);
    expect(find.text('thanks!'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'one more thing');
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();
    expect(replies.single['p_feedback'], 8);
    expect(replies.single['p_body'], 'one more thing');
    expect(find.text('one more thing'), findsOneWidget);
  });

  testWidgets('a notification for a thread opens it', (tester) async {
    final client = MockClient((_) async => json(mine));
    await tester.pumpWidget(
      MaterialApp(home: FeedbackScreen(client: client, thread: 8)),
    );
    await tester.pumpAndSettle();
    expect(find.text('Not yet, but soon.'), findsOneWidget);
  });

  testWidgets('sending without a push token uses the old arguments', (
    tester,
  ) async {
    final sent = <Map>[];
    final client = MockClient((req) async {
      if (req.url.path.endsWith('my_feedback')) return json([]);
      sent.add(jsonDecode(req.body) as Map);
      return http.Response('true', 200);
    });
    await tester.pumpWidget(MaterialApp(home: FeedbackScreen(client: client)));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'a wrong time');
    await tester.tap(find.byIcon(Icons.send_rounded));
    await tester.pumpAndSettle();
    expect(sent, hasLength(1));
    expect(sent.single['p_message'], 'a wrong time');
    expect(sent.single.containsKey('p_token'), isFalse);
  });
}
