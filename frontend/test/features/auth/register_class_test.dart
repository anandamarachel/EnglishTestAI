import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:english_day/core/theme/app_theme.dart';
import 'package:english_day/core/network/api_client.dart';
import 'package:english_day/core/network/providers.dart';
import 'package:english_day/core/storage/token_storage.dart';
import 'package:english_day/features/auth/presentation/register_screen.dart';

import '../../support/fake_backend.dart';

/// Register asks students for their class (from GET /classes); teachers send none.
void main() {
  late FakeBackend backend;

  Future<void> openRegister(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    final reportError = FlutterError.onError!;
    FlutterError.onError = (d) {
      if (!d.exceptionAsString().contains('overflowed')) reportError(d);
    };
    addTearDown(() => FlutterError.onError = reportError);
    final storage = MemoryTokenStorage();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        tokenStorageProvider.overrideWithValue(storage),
        apiClientProvider.overrideWith((ref) {
          final api = ApiClient(storage: storage, baseUrl: 'http://test/api/v1', adapter: backend);
          ref.onDispose(api.dispose);
          return api;
        }),
      ],
      child: MaterialApp(theme: AppTheme.light, home: const RegisterScreen()),
    ));
    await tester.pumpAndSettle();
  }

  Future<void> fillForm(WidgetTester tester) async {
    final fields = find.byType(TextField);
    await tester.enterText(fields.at(0), 'Budi Santoso');
    await tester.enterText(fields.at(1), 'budi@example.test');
    await tester.enterText(fields.at(2), 'password123');
    await tester.enterText(fields.at(3), 'password123');
  }

  Future<void> submit(WidgetTester tester) async {
    await tester.ensureVisible(find.text('Daftar'));
    await tester.tap(find.text('Daftar'));
    await tester.pumpAndSettle();
  }

  setUp(() {
    backend = FakeBackend()
      ..on('GET /classes', (_) => Reply(200, classesJson()))
      ..on('POST /auth/register', (_) => Reply(201, userJson(name: 'Budi')))
      ..on('POST /auth/login', (_) => Reply(200, tokensJson('a', 'r')))
      ..on('GET /dashboard', (_) => Reply(200, {
            'user': userJson(),
            'resume_attempt': null,
            'pending_attempts': [],
            'has_more_pending': false,
          }));
  });

  testWidgets('a student must choose a class, which is sent with the account', (tester) async {
    await openRegister(tester);
    expect(find.text('Kelas X'), findsOneWidget);
    expect(find.text('Kelas XI'), findsOneWidget);
    await fillForm(tester);

    await submit(tester);
    expect(find.text('Pilih kelas kamu.'), findsOneWidget);
    expect(backend.count('POST /auth/register'), 0);

    await tester.ensureVisible(find.text('XI-B'));
    await tester.tap(find.text('XI-B'));
    await tester.pumpAndSettle();
    expect(find.text('Pilih kelas kamu.'), findsNothing);
    await submit(tester);

    final sent = backend.sent.firstWhere((r) => r.path == '/auth/register').body as Map;
    expect(sent['user_role'], 'student');
    expect(sent['class_id'], '30000000-0000-4000-8000-000000000002');
    expect(find.text('Halo, Rina'), findsOneWidget); // logged in, on the dashboard
  });

  testWidgets('teachers see no class picker and send no class', (tester) async {
    await openRegister(tester);
    await fillForm(tester);
    await tester.ensureVisible(find.text('Guru'));
    await tester.tap(find.text('Guru'));
    await tester.pumpAndSettle();
    expect(find.text('Kelas X'), findsNothing);

    await submit(tester);
    final sent = backend.sent.firstWhere((r) => r.path == '/auth/register').body as Map;
    expect(sent['user_role'], 'teacher');
    expect(sent.containsKey('class_id'), isFalse);
  });

  testWidgets('class list failure offers a retry', (tester) async {
    var fail = true;
    backend.on('GET /classes',
        (_) => fail ? Reply(503, errorJson('SERVICE_UNAVAILABLE')) : Reply(200, classesJson()));
    await openRegister(tester);
    expect(find.text('Daftar kelas belum bisa dimuat.'), findsOneWidget);

    fail = false;
    await tester.tap(find.text('Coba lagi'));
    await tester.pumpAndSettle();
    expect(find.text('XI-B'), findsOneWidget);
  });
}
