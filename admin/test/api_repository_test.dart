import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:english_day_admin/data/admin_repository.dart';
import 'package:english_day_admin/data/api_admin_repository.dart';
import 'package:english_day_admin/data/models.dart';
import 'package:english_day_admin/data/tokens/token_store.dart';

/// The fixtures are real backend responses (recorded from the test database with the
/// development AI), so these tests check the mapping against what the API really sends.
Map<String, dynamic> fixture(String name) =>
    jsonDecode(File('test/fixtures/$name.json').readAsStringSync()) as Map<String, dynamic>;

class Sent {
  Sent(this.method, this.path, this.query, this.headers, this.body);
  final String method;
  final String path;
  final Map<String, dynamic> query;
  final Map<String, dynamic> headers;
  final Object? body;
}

/// In-memory backend: "METHOD /path" -> (status, json).
class FakeBackend implements HttpClientAdapter {
  final routes = <String, (int, Object?) Function(Sent)>{};
  final sent = <Sent>[];

  void on(String route, (int, Object?) Function(Sent) reply) => routes[route] = reply;

  @override
  Future<ResponseBody> fetch(
      RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    final path = options.uri.path.replaceFirst('/api/v1', '');
    final request = Sent(options.method, path, options.queryParameters, options.headers,
        options.data is String ? jsonDecode(options.data as String) : options.data);
    sent.add(request);
    final handler = routes['${options.method} $path'];
    final (status, body) = handler == null ? (404, {'code': 'NOT_FOUND'}) : handler(request);
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    });
  }

  @override
  void close({bool force = false}) {}
}

Map<String, dynamic> tokens(String access, String refresh) => {
      'access_token': access,
      'refresh_token': refresh,
      'token_type': 'bearer',
      'expires_in': 900,
      'user': {},
    };

const adminMe = {
  'user_id': '10000000-0000-4000-8000-000000000009',
  'email': 'admin@sman10gowa.sch.id',
  'display_name': 'Admin Sekolah',
  'user_role': 'admin',
  'school_class': null,
  'created_at': '2026-12-05T08:00:00Z',
};

void main() {
  late FakeBackend backend;
  late MemoryTokenStore store;
  late ApiAdminRepository repo;

  setUp(() {
    backend = FakeBackend();
    store = MemoryTokenStore();
    repo = ApiAdminRepository(baseUrl: 'http://test/api/v1', tokens: store, adapter: backend);
  });

  void signedIn() => store.write((access: 'a1', refresh: 'r1'));

  group('session', () {
    test('login checks the admin role and keeps the tokens', () async {
      backend.on('POST /auth/login', (_) => (200, tokens('a1', 'r1')));
      backend.on('GET /admin/me', (r) => (200, adminMe));

      final admin = await repo.login(email: ' admin@sman10gowa.sch.id ', password: ' pw ');

      expect(admin.name, 'Admin Sekolah');
      expect(admin.initials, 'AS');
      expect(store.read(), (access: 'a1', refresh: 'r1'));
      final login = backend.sent.first.body as Map;
      expect(login['email'], 'admin@sman10gowa.sch.id');
      expect(login['password'], ' pw '); // passwords are never trimmed
      expect(backend.sent.last.headers['Authorization'], 'Bearer a1');
    });

    test('wrong password', () async {
      backend.on('POST /auth/login', (_) => (401, {'code': 'INVALID_CREDENTIALS'}));
      await expectLater(repo.login(email: 'a@b.id', password: 'x'),
          throwsA(isA<InvalidCredentialsException>()));
      expect(store.read(), isNull);
    });

    test('a student account is refused and its session ended', () async {
      backend.on('POST /auth/login', (_) => (200, tokens('a1', 'r1')));
      backend.on('GET /admin/me', (_) => (403, {'code': 'FORBIDDEN'}));
      backend.on('POST /auth/logout', (_) => (204, null));

      await expectLater(
          repo.login(email: 'siswa@b.id', password: 'x'), throwsA(isA<NotAdminException>()));
      expect(store.read(), isNull);
      expect(backend.sent.map((r) => '${r.method} ${r.path}'), contains('POST /auth/logout'));
    });

    test('restore after a page reload', () async {
      expect(await repo.restore(), isNull); // nothing stored: no request at all
      expect(backend.sent, isEmpty);

      signedIn();
      backend.on('GET /admin/me', (_) => (200, adminMe));
      expect((await repo.restore())?.email, 'admin@sman10gowa.sch.id');

      backend.on('GET /admin/me', (_) => (403, {'code': 'FORBIDDEN'}));
      expect(await repo.restore(), isNull);
      expect(store.read(), isNull);
    });

    test('an expired access token is refreshed once, then the request repeats', () async {
      signedIn();
      backend.on('GET /admin/dashboard', (r) => r.headers['Authorization'] == 'Bearer a2'
          ? (200, fixture('dashboard'))
          : (401, {'code': 'UNAUTHORIZED'}));
      backend.on('POST /auth/refresh', (_) => (200, tokens('a2', 'r2')));

      await Future.wait([repo.dashboard(), repo.dashboard()]);

      expect(store.read(), (access: 'a2', refresh: 'r2'));
      expect(backend.sent.where((r) => r.path == '/auth/refresh'), hasLength(1));
      expect((backend.sent.firstWhere((r) => r.path == '/auth/refresh').body as Map),
          {'refresh_token': 'r1'});
    });

    test('a session that cannot be refreshed ends and tells the app', () async {
      signedIn();
      backend.on('GET /admin/dashboard', (_) => (401, {'code': 'UNAUTHORIZED'}));
      backend.on('POST /auth/refresh', (_) => (401, {'code': 'INVALID_REFRESH_TOKEN'}));
      var expired = 0;
      repo.sessionExpired.listen((_) => expired++);

      await expectLater(repo.dashboard(), throwsA(isA<SessionExpiredException>()));
      await Future<void>.delayed(Duration.zero);

      expect(expired, 1);
      expect(store.read(), isNull);
    });

    test('logout ends the session on the server and forgets it here', () async {
      signedIn();
      backend.on('POST /auth/logout', (_) => (204, null));
      await repo.logout();
      expect(store.read(), isNull);
      expect(backend.sent.single.headers['Authorization'], 'Bearer a1');
    });
  });

  group('reads (real backend responses)', () {
    setUp(signedIn);

    test('dashboard', () async {
      backend.on('GET /admin/dashboard', (_) => (200, fixture('dashboard')));
      final d = await repo.dashboard();
      expect(d.totalStudents, greaterThan(0));
      expect(d.modules.map((m) => m.skill), Skill.values);
      expect(d.grades.map((g) => g.grade), [10, 11, 12]);
      expect(d.recent, isNotEmpty);
    });

    test('students: filters become query parameters', () async {
      backend.on('GET /admin/students', (_) => (200, fixture('students')));
      final page =
          await repo.students(query: '  andi ', grade: 11, classId: 'c1', page: 2, pageSize: 25);
      expect(backend.sent.single.query,
          {'query': 'andi', 'grade': 11, 'class_id': 'c1', 'page': 2, 'page_size': 25});
      final andi = page.items.single;
      expect(andi.name, 'Andi Pratama');
      expect(andi.grade, 11);
      expect(andi.completedExercises, 4);
      expect(andi.active, isTrue);
      expect(andi.accountActive, isTrue);

      await repo.students();
      expect(backend.sent.last.query, {'page': 1, 'page_size': 10});
    });

    test('class and student detail', () async {
      final classJson = fixture('class');
      backend.on('GET /admin/classes/${classJson['class_id']}', (_) => (200, classJson));
      final schoolClass = await repo.schoolClass(classJson['class_id'] as String);
      expect(schoolClass.homeroom, 'Pak Budi');
      expect(schoolClass.modules, hasLength(4));

      final detailJson = fixture('student_detail');
      final id = (detailJson['student'] as Map)['student_id'] as String;
      backend.on('GET /admin/students/$id', (_) => (200, detailJson));
      final detail = await repo.student(id);
      expect(detail.history, hasLength(4));
      expect(detail.history.map((r) => r.skill).toSet(), Skill.values.toSet());
      expect(detail.learningTime, Duration(seconds: detailJson['learning_time_seconds'] as int));
    });

    test('writing exercise: text, corrections and rubric as 0-100', () {
      final d = exerciseDetailFromJson(fixture('exercise_writing'));
      expect(d.record.skill, Skill.writing);
      expect(d.submission, isNotEmpty);
      expect(d.corrections, isNotEmpty);
      expect(d.criteria.first.label, 'Task Response');
      expect(d.criteria.first.score, closeTo(5.5 / 9 * 100, 0.01));
      expect(d.summary, isNotEmpty);
    });

    test('reading exercise: passage and every answer with the right option text', () {
      final d = exerciseDetailFromJson(fixture('exercise_reading'));
      expect(d.passage, isNotEmpty);
      expect(d.answers, hasLength(5));
      expect(d.answers.every((a) => a.correct && a.chosen == a.correctAnswer), isTrue);
      expect(d.score, 100);
    });

    test('speaking exercise: conversation, unassessed audio criteria', () {
      final d = exerciseDetailFromJson(fixture('exercise_speaking'));
      expect(d.conversation.where((t) => !t.fromAi), isNotEmpty);
      expect(d.conversation.first.fromAi, isTrue); // the AI greets first
      expect(d.criteria.where((c) => c.score == null).map((c) => c.label),
          containsAll(['Fluency Coherence', 'Pronunciation']));
    });

    test('listening exercise: transcript lines, audio length and answers', () {
      final d = exerciseDetailFromJson(fixture('exercise_listening'));
      expect(d.transcript, isNotEmpty);
      expect(d.audioDuration, isNotNull);
      expect(d.answers, isNotEmpty);
    });
  });
}
