import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:english_day/core/network/api_client.dart';
import 'package:english_day/core/network/providers.dart';
import 'package:english_day/core/storage/token_storage.dart';
import 'package:english_day/core/theme/app_theme.dart';
import 'package:english_day/features/dashboard/presentation/dashboard_screen.dart';
import 'package:english_day/features/history/presentation/history_screen.dart';

import '../../support/fake_backend.dart';

void main() {
  late FakeBackend backend;

  Map<String, dynamic> attemptJson({
    required String id,
    required String skill,
    required String title,
    String status = 'completed',
    double? scoreValue,
    double? scoreMax,
    String lastActivityAt = '2026-12-06T07:30:00Z',
  }) =>
      {
        'attempt_id': id,
        'exercise_id': 'ex-$id',
        'skill': skill,
        'title': title,
        'attempt_number': 1,
        'source_attempt_id': null,
        'status': status,
        'current_stage': status == 'completed' ? 'results' : skill,
        'revision': 2,
        'last_activity_at': lastActivityAt,
        'last_saved_at': null,
        'started_at': '2026-12-06T07:00:00Z',
        'submitted_at': status == 'completed' ? lastActivityAt : null,
        'completed_at': status == 'completed' ? lastActivityAt : null,
        'score': scoreValue != null && scoreMax != null
            ? {'value': scoreValue, 'max': scoreMax}
            : null,
      };

  Future<void> pumpWidget(WidgetTester tester, Widget home) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final reportError = FlutterError.onError!;
    FlutterError.onError = (d) {
      if (!d.exceptionAsString().contains('overflowed')) reportError(d);
    };
    addTearDown(() => FlutterError.onError = reportError);

    final storage = MemoryTokenStorage(const AuthTokens(accessToken: 'a', refreshToken: 'r'));
    await tester.pumpWidget(ProviderScope(
      overrides: [
        tokenStorageProvider.overrideWithValue(storage),
        apiClientProvider.overrideWith((ref) {
          final api = ApiClient(storage: storage, baseUrl: 'http://test/api/v1', adapter: backend);
          ref.onDispose(api.dispose);
          return api;
        }),
      ],
      child: MaterialApp(theme: AppTheme.light, home: home),
    ));
    await tester.pumpAndSettle();
  }

  setUp(() => backend = FakeBackend());

  testWidgets('dashboard opens Riwayat and shows attempts with scores and filters', (tester) async {
    backend.on(
      'GET /dashboard',
      (_) => Reply(200, {
        'user': userJson(),
        'resume_attempt': null,
        'pending_attempts': [],
        'has_more_pending': false,
      }),
    );
    backend.on('GET /attempts', (r) {
      final skill = r.query['skill'] as String?;
      final all = [
        attemptJson(
          id: 'att-1',
          skill: 'reading',
          title: 'The Lost Kite',
          scoreValue: 4.0,
          scoreMax: 5.0,
        ),
        attemptJson(
          id: 'att-2',
          skill: 'writing',
          title: 'My Holiday Story',
          status: 'in_progress',
        ),
        attemptJson(
          id: 'att-3',
          skill: 'speaking',
          title: 'Daily Routine Chat',
          scoreValue: 7.5,
          scoreMax: 9.0,
        ),
      ];
      final filtered = skill == null ? all : all.where((a) => a['skill'] == skill).toList();
      return Reply(200, {'items': filtered, 'next_cursor': null});
    });

    await pumpWidget(tester, const DashboardScreen());
    await tester.tap(find.text('Riwayat'));
    await tester.pumpAndSettle();

    expect(find.text('Semua'), findsOneWidget);
    expect(find.text('Writing'), findsOneWidget);
    expect(find.text('Reading'), findsOneWidget);
    expect(find.text('Speaking'), findsOneWidget);
    expect(find.text('Listening'), findsOneWidget);

    expect(find.text('The Lost Kite'), findsOneWidget);
    expect(find.text('4/5'), findsOneWidget);
    expect(find.text('My Holiday Story'), findsOneWidget);
    expect(find.text('Sedang dikerjakan'), findsOneWidget);
    expect(find.text('Daily Routine Chat'), findsOneWidget);
    expect(find.text('7,5/9'), findsOneWidget);

    // Filter to Reading only.
    await tester.tap(find.text('Reading'));
    await tester.pumpAndSettle();
    expect(find.text('The Lost Kite'), findsOneWidget);
    expect(find.text('My Holiday Story'), findsNothing);
    expect(backend.sent.last.query['skill'], 'reading');

    // Filter to Listening (empty state).
    await tester.ensureVisible(find.text('Listening'));
    await tester.tap(find.text('Listening'));
    await tester.pumpAndSettle();
    expect(find.text('Belum ada riwayat'), findsOneWidget);
    expect(find.text('Belum ada latihan Listening yang tersimpan.'), findsOneWidget);
  });

  testWidgets('pagination loads next page with cursor and error banner retries', (tester) async {
    var shouldFail = true;
    backend.on('GET /attempts', (r) {
      if (shouldFail) {
        return const Reply(503, {
          'code': 'SERVICE_UNAVAILABLE',
          'message': 'Server busy',
          'retryable': true,
          'details': [],
        });
      }
      if (r.query['cursor'] == 'cur-2') {
        return Reply(200, {
          'items': [
            attemptJson(id: 'att-2', skill: 'listening', title: 'School Announcement'),
          ],
          'next_cursor': null,
        });
      }
      return Reply(200, {
        'items': [
          attemptJson(id: 'att-1', skill: 'writing', title: 'Weekend Plan'),
        ],
        'next_cursor': 'cur-2',
      });
    });

    await pumpWidget(tester, const HistoryScreen());
    expect(find.text('Coba lagi'), findsOneWidget);

    shouldFail = false;
    await tester.tap(find.text('Coba lagi'));
    await tester.pumpAndSettle();

    expect(find.text('Weekend Plan'), findsOneWidget);
    expect(find.text('Muat lebih banyak'), findsOneWidget);

    await tester.tap(find.text('Muat lebih banyak'));
    await tester.pumpAndSettle();

    expect(find.text('Weekend Plan'), findsOneWidget);
    expect(find.text('School Announcement'), findsOneWidget);
    expect(find.text('Muat lebih banyak'), findsNothing);
  });

  testWidgets('tapping a completed Speaking attempt opens SpeakingResultScreen', (tester) async {
    backend.on(
      'GET /attempts',
      (_) => Reply(200, {
        'items': [
          attemptJson(
            id: 'spk-1',
            skill: 'speaking',
            title: 'School Club Interview',
            scoreValue: 7.0,
            scoreMax: 9.0,
          ),
        ],
        'next_cursor': null,
      }),
    );
    backend.on(
      'GET /attempts/spk-1/evaluation',
      (_) => const Reply(200, {
        'overall_score': 7.0,
        'max_score': 9.0,
        'summary': 'Percakapanmu lancar dan jelas.',
        'criteria': [
          {
            'criterion_code': 'lexical_resource',
            'assessment_status': 'assessed',
            'score': 7.0,
            'max_score': 9.0,
            'feedback': 'Pilihan kata tepat.',
          },
        ],
      }),
    );

    await pumpWidget(tester, const HistoryScreen());
    await tester.tap(find.text('School Club Interview'));
    await tester.pumpAndSettle();

    expect(find.text('Hasil Speaking'), findsOneWidget);
    expect(find.text('7/9'), findsWidgets);
    expect(find.text('Percakapanmu lancar dan jelas.'), findsOneWidget);
  });
}
