import 'dart:async';

import 'package:dio/dio.dart';

import 'package:english_day_admin/data/admin_repository.dart';
import 'package:english_day_admin/data/models.dart';
import 'package:english_day_admin/data/tokens/token_store.dart';

/// [AdminRepository] backed by the English Day backend (`/auth/*` and `/admin/*`).
///
/// Login is the normal `/auth/login`, then `GET /admin/me` confirms the admin role.
/// Access tokens are refreshed automatically; when that fails the session has ended
/// and [sessionExpired] fires so the app returns to the login page.
class ApiAdminRepository implements AdminRepository {
  ApiAdminRepository({
    required String baseUrl,
    TokenStore? tokens,
    HttpClientAdapter? adapter,
  })  : _tokens = tokens ?? createTokenStore(),
        _dio = Dio(BaseOptions(
          baseUrl: baseUrl,
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 30),
          contentType: Headers.jsonContentType,
          responseType: ResponseType.json,
        )) {
    if (adapter != null) _dio.httpClientAdapter = adapter;
  }

  final Dio _dio;
  final TokenStore _tokens;
  final _expired = StreamController<void>.broadcast();
  Future<bool>? _refreshing;

  @override
  Stream<void> get sessionExpired => _expired.stream;

  // ------------------------------------------------------------------ session

  @override
  Future<AdminUser> login({required String email, required String password}) async {
    final Response<dynamic> response;
    try {
      response = await _dio.post<dynamic>('/auth/login',
          data: {'email': email.trim(), 'password': password}); // never trim passwords
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) throw const InvalidCredentialsException();
      rethrow;
    }
    final body = response.data as Map<String, dynamic>;
    _tokens.write((
      access: body['access_token'] as String,
      refresh: body['refresh_token'] as String,
    ));
    try {
      return await _me();
    } on NotAdminException {
      await logout(); // a student/teacher session is useless here: end it at once
      rethrow;
    }
  }

  @override
  Future<void> logout() async {
    final tokens = _tokens.read();
    _tokens.clear();
    if (tokens == null) return;
    try {
      await _dio.post<dynamic>('/auth/logout',
          options: Options(headers: {'Authorization': 'Bearer ${tokens.access}'}));
    } catch (_) {
      // Offline or already ended: forgetting the tokens locally is what matters.
    }
  }

  @override
  Future<AdminUser?> restore() async {
    if (_tokens.read() == null) return null;
    try {
      return await _me();
    } catch (_) {
      _tokens.clear();
      return null;
    }
  }

  Future<AdminUser> _me() async {
    try {
      final me = await _get('/admin/me') as Map<String, dynamic>;
      return AdminUser(
        name: me['display_name'] as String,
        email: me['email'] as String,
        role: 'Administrator',
      );
    } on DioException catch (e) {
      if (e.response?.statusCode == 403) throw const NotAdminException();
      rethrow;
    }
  }

  // ------------------------------------------------------------------ reads

  @override
  Future<DashboardSummary> dashboard() async {
    final json = await _get('/admin/dashboard') as Map<String, dynamic>;
    return DashboardSummary(
      totalStudents: json['total_students'] as int,
      activeStudents: json['active_students'] as int,
      totalClasses: json['total_classes'] as int,
      averageScore: _double(json['average_score']),
      modules: [
        for (final m in _list(json['modules']))
          ModuleActivity(
            skill: _skill(m['skill']),
            submissions: m['completed_exercises'] as int,
            average: _double(m['average_score']),
          ),
      ]..sort((a, b) => a.skill.index.compareTo(b.skill.index)),
      grades: [
        for (final g in _list(json['grades']))
          GradePerformance(
            grade: g['grade'] as int,
            average: _double(g['average_score']),
            students: g['student_count'] as int,
            classes: g['class_count'] as int,
          ),
      ],
      recent: [
        for (final r in _list(json['recent']))
          RecentActivity(student: _student(r['student']), record: _record(r['record'])),
      ],
    );
  }

  @override
  Future<PageResult<StudentSummary>> students({
    String query = '',
    int? grade,
    String? classId,
    int page = 1,
    int pageSize = 10,
  }) async {
    final json = await _get('/admin/students', query: {
      if (query.trim().isNotEmpty) 'query': query.trim(),
      if (grade != null) 'grade': grade,
      if (classId != null) 'class_id': classId,
      'page': page,
      'page_size': pageSize,
    }) as Map<String, dynamic>;
    return PageResult(
      items: [for (final s in _list(json['items'])) _student(s)],
      page: json['page'] as int,
      pageSize: json['page_size'] as int,
      total: json['total'] as int,
    );
  }

  @override
  Future<List<SchoolClass>> classes({int? grade}) async {
    final json = await _get('/admin/classes', query: {if (grade != null) 'grade': grade})
        as Map<String, dynamic>;
    return [for (final c in _list(json['items'])) _class(c)];
  }

  @override
  Future<SchoolClass> schoolClass(String classId) async =>
      _class(await _get('/admin/classes/$classId') as Map<String, dynamic>);

  @override
  Future<StudentDetail> student(String studentId) async {
    final json = await _get('/admin/students/$studentId') as Map<String, dynamic>;
    return StudentDetail(
      summary: _student(json['student']),
      learningTime: Duration(seconds: json['learning_time_seconds'] as int),
      modules: _modules(json['modules']),
      history: [for (final r in _list(json['history'])) _record(r)],
    );
  }

  /// [exerciseId] is the attempt id (history rows link to the attempt).
  @override
  Future<ExerciseDetail> exercise(String studentId, String exerciseId) async {
    final json =
        await _get('/admin/students/$studentId/attempts/$exerciseId') as Map<String, dynamic>;
    return exerciseDetailFromJson(json);
  }

  // ------------------------------------------------------------------ http

  Future<dynamic> _get(String path, {Map<String, dynamic>? query}) async {
    Future<Response<dynamic>> send() {
      final tokens = _tokens.read();
      if (tokens == null) throw const SessionExpiredException();
      return _dio.get<dynamic>(path,
          queryParameters: query,
          options: Options(headers: {'Authorization': 'Bearer ${tokens.access}'}));
    }

    try {
      return (await send()).data;
    } on DioException catch (e) {
      if (e.response?.statusCode != 401) rethrow;
      if (!await _refresh()) {
        _tokens.clear();
        _expired.add(null);
        throw const SessionExpiredException();
      }
      return (await send()).data;
    }
  }

  /// One refresh at a time: parallel requests that all got 401 share it.
  Future<bool> _refresh() => _refreshing ??= _doRefresh().whenComplete(() => _refreshing = null);

  Future<bool> _doRefresh() async {
    final tokens = _tokens.read();
    if (tokens == null) return false;
    try {
      final response = await _dio
          .post<dynamic>('/auth/refresh', data: {'refresh_token': tokens.refresh});
      final body = response.data as Map<String, dynamic>;
      _tokens.write((
        access: body['access_token'] as String,
        refresh: body['refresh_token'] as String,
      ));
      return true;
    } on DioException {
      return false;
    }
  }
}

// --------------------------------------------------------------------- JSON mapping

List<Map<String, dynamic>> _list(Object? value) =>
    [for (final item in value as List) item as Map<String, dynamic>];

double? _double(Object? value) => (value as num?)?.toDouble();

DateTime? _date(Object? value) => value == null ? null : DateTime.parse(value as String).toLocal();

Skill _skill(Object? value) => Skill.values.byName(value as String);

StudentSummary _student(Map<String, dynamic> json) => StudentSummary(
      id: json['student_id'] as String,
      name: json['name'] as String,
      email: json['email'] as String,
      grade: json['grade'] as int?,
      classId: json['class_id'] as String?,
      className: json['class_name'] as String?,
      averageScore: _double(json['average_score']),
      completedExercises: json['completed_exercises'] as int,
      active: json['active'] as bool,
      lastActive: _date(json['last_active_at']),
      accountActive: json['account_status'] == 'active',
    );

/// In the UI's skill order (Writing, Reading, Speaking, Listening).
List<ModuleScore> _modules(Object? json) =>
    [for (final m in _list(json)) _module(m)]..sort((a, b) => a.skill.index.compareTo(b.skill.index));

ModuleScore _module(Map<String, dynamic> json) => ModuleScore(
      skill: _skill(json['skill']),
      average: _double(json['average_score']),
      submitted: json['completed_exercises'] as int,
    );

SchoolClass _class(Map<String, dynamic> json) => SchoolClass(
      id: json['class_id'] as String,
      name: json['name'] as String,
      grade: json['grade'] as int,
      homeroom: json['homeroom'] as String?,
      studentCount: json['student_count'] as int,
      activeCount: json['active_count'] as int,
      averageScore: _double(json['average_score']),
      completedExercises: json['completed_exercises'] as int,
      modules: _modules(json['modules']),
    );

ExerciseRecord _record(Map<String, dynamic> json) => ExerciseRecord(
      id: json['attempt_id'] as String,
      skill: _skill(json['skill']),
      title: json['title'] as String,
      topic: json['topic'] as String? ?? '',
      completedAt: _date(json['completed_at'])!,
      score: _double(json['score']),
    );

/// "task_response" -> "Task Response".
String _criterionLabel(String code) => code
    .split('_')
    .where((w) => w.isNotEmpty)
    .map((w) => w[0].toUpperCase() + w.substring(1))
    .join(' ');

/// `GET /admin/students/{id}/attempts/{attempt_id}` -> the exercise detail view.
ExerciseDetail exerciseDetailFromJson(Map<String, dynamic> json) {
  final record = _record(json['record'] as Map<String, dynamic>);
  final attempt = json['attempt'] as Map<String, dynamic>;
  final exercise = attempt['exercise'] as Map<String, dynamic>;
  final content = exercise['content'] as Map<String, dynamic>?;
  final evaluation = attempt['evaluation'] as Map<String, dynamic>?;
  final draft = attempt['draft'] as Map<String, dynamic>?;

  final criteria = <Criterion>[
    for (final c in _list(evaluation?['criteria'] ?? const []))
      Criterion(
        _criterionLabel(c['criterion_code'] as String),
        c['assessment_status'] == 'assessed' &&
                c['score'] != null &&
                ((c['max_score'] as num?) ?? 0) > 0
            ? (c['score'] as num) / (c['max_score'] as num) * 100
            : null,
        c['feedback'] as String? ?? '',
      ),
  ];
  final payload = evaluation?['feedback_payload'] as Map<String, dynamic>?;
  final corrections = <TextCorrection>[
    for (final c in _list(payload?['corrections'] ?? const []))
      TextCorrection(
        original: c['original'] as String,
        replacement: c['replacement'] as String,
        title: c['title'] as String,
        explanation: c['explanation'] as String,
      ),
  ];

  // Quiz answers: question text, what was chosen, the right answer and why.
  final answers = {for (final a in _list(attempt['answers'])) a['question_id'] as String: a};
  final feedback = {
    for (final f in _list(json['answer_feedback'])) f['question_id'] as String: f
  };
  final questions = _list(exercise['questions'] ?? const [])
    ..sort((a, b) => (a['position'] as int).compareTo(b['position'] as int));
  String? optionText(Map<String, dynamic> question, Object? optionId) {
    if (optionId == null) return null;
    for (final o in _list(question['options'] ?? const [])) {
      if (o['option_id'] == optionId) return o['option_text'] as String;
    }
    return null;
  }

  final quiz = <QuizAnswer>[
    for (final q in questions)
      if (answers[q['question_id']] case final answer?)
        () {
          final f = feedback[q['question_id']];
          final awarded = f?['awarded_points'] as num?;
          return QuizAnswer(
            question: q['question_text'] as String,
            chosen: optionText(q, answer['selected_option_id']) ??
                answer['response_text'] as String? ??
                '—',
            correctAnswer:
                optionText(q, f?['correct_option_id']) ?? f?['reference_answer'] as String? ?? '',
            correct: f?['is_correct'] as bool? ??
                (awarded != null && awarded >= (f?['max_points'] as num? ?? 1)),
            explanation: f?['explanation'] as String? ?? '',
          );
        }(),
  ];

  final transcript = (json['transcript'] as Map<String, dynamic>?)?['transcript'] as String?;
  final audio = content?['audio'] as Map<String, dynamic>?;
  return ExerciseDetail(
    record: record,
    student: _student(json['student'] as Map<String, dynamic>),
    score: record.score ?? 0,
    summary: evaluation?['summary'] as String? ?? '',
    criteria: criteria,
    timeSpent: Duration(seconds: json['time_spent_seconds'] as int),
    submission: draft?['response_text'] as String?,
    correctedText: evaluation?['corrected_text'] as String?,
    corrections: corrections,
    passage: content?['passage'] as String?,
    answers: quiz,
    conversation: [
      for (final m in _list(json['messages']))
        if ((m['transcript'] as String?)?.trim().isNotEmpty ?? false)
          ConversationTurn(fromAi: m['sender'] == 'assistant', text: m['transcript'] as String),
    ],
    transcript: [
      for (final line in (transcript ?? '').split('\n'))
        if (line.trim().isNotEmpty) line.trim(),
    ],
    audioDuration: audio?['duration_ms'] == null
        ? null
        : Duration(milliseconds: audio!['duration_ms'] as int),
  );
}
