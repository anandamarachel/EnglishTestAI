import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:english_day/core/network/api_client.dart';
import 'package:english_day/core/network/providers.dart';

/// Practice score returned by `GET /attempts`.
class HistoryScore {
  const HistoryScore({required this.value, required this.max});

  factory HistoryScore.fromJson(Map<String, dynamic> json) => HistoryScore(
        value: (json['value'] as num).toDouble(),
        max: (json['max'] as num).toDouble(),
      );

  final double value;
  final double max;

  /// Formats `4.0/5.0` as `4/5` and `7.5/9.0` as `7,5/9`.
  String get formatted => '${_number(value)}/${_number(max)}';

  static String _number(double n) => n == n.roundToDouble()
      ? n.toInt().toString()
      : n.toStringAsFixed(1).replaceAll('.', ',');
}

/// One attempt item from `GET /attempts`.
class HistoryAttempt {
  const HistoryAttempt({
    required this.attemptId,
    required this.exerciseId,
    required this.skill,
    required this.title,
    required this.attemptNumber,
    required this.status,
    required this.currentStage,
    required this.lastActivityAt,
    required this.startedAt,
    this.submittedAt,
    this.completedAt,
    this.score,
  });

  factory HistoryAttempt.fromJson(Map<String, dynamic> json) {
    DateTime? parseOptional(Object? raw) =>
        raw is String && raw.isNotEmpty ? DateTime.tryParse(raw)?.toLocal() : null;

    return HistoryAttempt(
      attemptId: json['attempt_id'] as String,
      exerciseId: json['exercise_id'] as String,
      skill: json['skill'] as String,
      title: (json['title'] as String?) ?? '',
      attemptNumber: (json['attempt_number'] as num?)?.toInt() ?? 1,
      status: json['status'] as String,
      currentStage: (json['current_stage'] as String?) ?? '',
      lastActivityAt: DateTime.parse(json['last_activity_at'] as String).toLocal(),
      startedAt: DateTime.parse(json['started_at'] as String).toLocal(),
      submittedAt: parseOptional(json['submitted_at']),
      completedAt: parseOptional(json['completed_at']),
      score: json['score'] is Map<String, dynamic>
          ? HistoryScore.fromJson(json['score'] as Map<String, dynamic>)
          : null,
    );
  }

  final String attemptId;
  final String exerciseId;

  /// writing | reading | listening | speaking
  final String skill;
  final String title;
  final int attemptNumber;

  /// in_progress | submitted | evaluating | completed | failed | cancelled
  final String status;
  final String currentStage;
  final DateTime lastActivityAt;
  final DateTime startedAt;
  final DateTime? submittedAt;
  final DateTime? completedAt;
  final HistoryScore? score;

  String get skillLabel => switch (skill) {
        'writing' => 'Writing',
        'reading' => 'Reading',
        'listening' => 'Listening',
        'speaking' => 'Speaking',
        _ => skill,
      };

  String get displayTitle => title.trim().isNotEmpty ? title.trim() : 'Latihan $skillLabel';

  String get statusLabel => switch (status) {
        'completed' => 'Selesai',
        'in_progress' => 'Sedang dikerjakan',
        'submitted' || 'evaluating' => 'Sedang dinilai',
        'failed' => 'Gagal',
        'cancelled' => 'Dibatalkan',
        _ => status,
      };

  bool get isCompleted => status == 'completed';
  bool get isInProgress => status == 'in_progress';
  bool get isPending => status == 'submitted' || status == 'evaluating';

  /// Completed, in-progress, and pending attempts can be opened from history.
  bool get canOpen => isCompleted || isInProgress || isPending;
}

/// Paginated response of `GET /attempts`.
class HistoryPage {
  const HistoryPage({required this.items, required this.nextCursor});

  factory HistoryPage.fromJson(Map<String, dynamic> json) => HistoryPage(
        items: [
          for (final item in (json['items'] as List?) ?? const [])
            HistoryAttempt.fromJson(item as Map<String, dynamic>),
        ],
        nextCursor: json['next_cursor'] as String?,
      );

  final List<HistoryAttempt> items;
  final String? nextCursor;
}

/// Fetches the signed-in student's attempt history (`GET /attempts`).
class HistoryRepository {
  HistoryRepository(this._api);
  final ApiClient _api;

  Future<HistoryPage> listAttempts({
    String? skill,
    String? cursor,
    int limit = 20,
  }) async {
    final body = await _api.get(
      '/attempts',
      query: {
        'limit': limit,
        if (skill != null) 'skill': skill,
        if (cursor != null) 'cursor': cursor,
      },
    ) as Map<String, dynamic>;
    return HistoryPage.fromJson(body);
  }
}

final historyRepositoryProvider =
    Provider<HistoryRepository>((ref) => HistoryRepository(ref.watch(apiClientProvider)));
