import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:english_day/core/models/choice_question.dart';
import 'package:english_day/core/navigation/route_observer.dart';
import 'package:english_day/core/network/api_exception.dart';
import 'package:english_day/core/theme/app_theme.dart';
import 'package:english_day/core/widgets/app_button.dart';
import 'package:english_day/core/widgets/app_text_field.dart';
import 'package:english_day/core/widgets/common.dart';
import 'package:english_day/features/history/data/history_repository.dart';
import 'package:english_day/features/listening/presentation/listening_screen.dart';
import 'package:english_day/features/reading/application/reading_session.dart';
import 'package:english_day/features/reading/data/reading_models.dart';
import 'package:english_day/features/reading/data/reading_repository.dart';
import 'package:english_day/features/reading/presentation/reading_result_screen.dart';
import 'package:english_day/features/reading/presentation/reading_story_screen.dart';
import 'package:english_day/features/speaking/data/speaking_repository.dart';
import 'package:english_day/features/speaking/presentation/speaking_result_screen.dart';
import 'package:english_day/features/speaking/presentation/speaking_screen.dart';
import 'package:english_day/features/writing/presentation/writing_input_screen.dart';

class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});

  @override
  ConsumerState<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends ConsumerState<HistoryScreen> with RouteAware {
  static const _filters = <(String?, String)>[
    (null, 'Semua'),
    ('writing', 'Writing'),
    ('reading', 'Reading'),
    ('speaking', 'Speaking'),
    ('listening', 'Listening'),
  ];

  static const _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'Mei',
    'Jun',
    'Jul',
    'Agu',
    'Sep',
    'Okt',
    'Nov',
    'Des',
  ];

  String? _selectedSkill;
  List<HistoryAttempt> _items = const [];
  String? _nextCursor;
  bool _loading = true;
  bool _loadingMore = false;
  Object? _error;
  String? _openingAttemptId;
  int _requestId = 0;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null) appRouteObserver.subscribe(this, route);
  }

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    super.dispose();
  }

  /// Refresh when returning from a resumed or reviewed practice screen.
  @override
  void didPopNext() => _load(silent: true);

  Future<void> _load({bool silent = false}) async {
    final id = ++_requestId;
    if (!silent) {
      setState(() {
        _loading = true;
        _error = null;
      });
    }
    try {
      final page = await ref.read(historyRepositoryProvider).listAttempts(skill: _selectedSkill);
      if (!mounted || id != _requestId) return;
      setState(() {
        _items = page.items;
        _nextCursor = page.nextCursor;
        _loading = false;
        _loadingMore = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _error = e;
      });
    }
  }

  Future<void> _loadMore() async {
    final cursor = _nextCursor;
    if (cursor == null || _loadingMore) return;
    final id = _requestId;
    setState(() => _loadingMore = true);
    try {
      final page = await ref
          .read(historyRepositoryProvider)
          .listAttempts(skill: _selectedSkill, cursor: cursor);
      if (!mounted || id != _requestId) return;
      setState(() {
        _items = [..._items, ...page.items];
        _nextCursor = page.nextCursor;
        _loadingMore = false;
      });
    } catch (e) {
      if (!mounted || id != _requestId) return;
      setState(() => _loadingMore = false);
      if (!_isSessionEnded(e)) showAppSnack(context, _errorText(e));
    }
  }

  void _selectSkill(String? skill) {
    if (_selectedSkill == skill) return;
    setState(() {
      _selectedSkill = skill;
      _items = const [];
      _nextCursor = null;
    });
    _load();
  }

  void _push(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

  Future<void> _openAttempt(HistoryAttempt item) async {
    if (!item.canOpen || _openingAttemptId != null) return;
    switch (item.skill) {
      case 'writing':
        _push(WritingInputScreen(resumeAttemptId: item.attemptId));
      case 'listening':
        _push(ListeningScreen(resumeAttemptId: item.attemptId));
      case 'speaking':
        if (item.isInProgress) {
          _push(SpeakingScreen(resumeAttemptId: item.attemptId));
        } else {
          _push(SpeakingResultScreen(
            load: () => ref.read(speakingRepositoryProvider).evaluation(item.attemptId),
          ));
        }
      case 'reading':
        if (item.isCompleted) {
          await _openCompletedReading(item);
        } else {
          _push(ReadingStoryScreen(
            practice: ReadingSession(
              ref.read(readingRepositoryProvider),
              resumeAttemptId: item.attemptId,
            ),
          ));
        }
    }
  }

  Future<void> _openCompletedReading(HistoryAttempt item) async {
    setState(() => _openingAttemptId = item.attemptId);
    try {
      final repo = ref.read(readingRepositoryProvider);
      final attempt = await repo.attempt(item.attemptId);
      final story = await repo.story(attempt.exerciseId);
      final gradedAnswers = <String, GradedAnswer>{};
      for (final a in attempt.answers) {
        if (!a.graded) continue;
        final feedback = await repo.feedback(item.attemptId, a.questionId);
        gradedAnswers[a.questionId] = GradedAnswer.fromFeedback(feedback, a.selectedOptionId);
      }
      final eval = await repo.evaluation(item.attemptId);
      final quiz = eval['quiz_summary'] as Map<String, dynamic>?;
      final summary = ReadingSummary(
        correct: (quiz?['correct_count'] as int?) ??
            gradedAnswers.values.where((a) => a.isCorrect).length,
        total: (quiz?['question_count'] as int?) ?? story.questions.length,
      );
      if (!mounted) return;
      setState(() => _openingAttemptId = null);
      _push(ReadingResultScreen(story: story, answers: gradedAnswers, summary: summary));
    } catch (e) {
      if (!mounted) return;
      setState(() => _openingAttemptId = null);
      if (!_isSessionEnded(e)) {
        showAppSnack(
          context,
          e is ApiException ? e.userMessage : 'Hasil latihan tidak bisa dibuka.',
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      title: 'Riwayat',
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
            child: Row(
              children: [
                for (var i = 0; i < _filters.length; i++) ...[
                  if (i > 0) const SizedBox(width: 8),
                  AppChoiceChip(
                    label: _filters[i].$2,
                    selected: _selectedSkill == _filters[i].$1,
                    onTap: () => _selectSkill(_filters[i].$1),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              color: AppColors.primary,
              onRefresh: () => _load(silent: _items.isNotEmpty),
              child: _buildBody(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        children: [
          for (var i = 0; i < 4; i++)
            const Padding(
              padding: EdgeInsets.only(bottom: 12),
              child: AppCard(
                child: Row(
                  children: [
                    SkeletonBlock(width: 40, height: 40, radius: 10),
                    SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SkeletonBlock(width: 140, height: 12),
                          SizedBox(height: 10),
                          SkeletonBlock(height: 15),
                          SizedBox(height: 10),
                          SkeletonBlock(width: 96, height: 12),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    }

    if (_error != null && _items.isEmpty && !_isSessionEnded(_error)) {
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
        children: [
          StatusBanner(
            type: BannerType.error,
            message: _errorText(_error),
            actionLabel: 'Coba lagi',
            onAction: _load,
          ),
        ],
      );
    }

    if (_items.isEmpty) {
      final selectedLabel = _filters.firstWhere((f) => f.$1 == _selectedSkill).$2;
      final message = _selectedSkill == null
          ? 'Mulai latihan pertamamu dari dashboard, nanti riwayatnya muncul di sini.'
          : 'Belum ada latihan $selectedLabel yang tersimpan.';
      return ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          InfoStateView(
            icon: Icons.history_rounded,
            title: 'Belum ada riwayat',
            message: message,
          ),
        ],
      );
    }

    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
      children: [
        if (_error != null && !_isSessionEnded(_error)) ...[
          StatusBanner(
            type: BannerType.error,
            message: _errorText(_error),
            actionLabel: 'Coba lagi',
            onAction: _load,
          ),
          const SizedBox(height: 16),
        ],
        for (final item in _items)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: _HistoryCard(
              item: item,
              dateLabel: _formatDate(item.lastActivityAt),
              opening: _openingAttemptId == item.attemptId,
              onTap: item.canOpen ? () => _openAttempt(item) : null,
            ),
          ),
        if (_nextCursor != null) ...[
          const SizedBox(height: 4),
          AppButton.secondary(
            label: 'Muat lebih banyak',
            loading: _loadingMore,
            loadingLabel: 'Memuat…',
            onPressed: _loadMore,
          ),
        ],
      ],
    );
  }

  static String _formatDate(DateTime dt) {
    final hh = dt.hour.toString().padLeft(2, '0');
    final mm = dt.minute.toString().padLeft(2, '0');
    return '${dt.day} ${_months[dt.month - 1]} ${dt.year} · $hh:$mm';
  }

  static bool _isSessionEnded(Object? error) => error is ApiException && error.isSessionEnded;

  static String _errorText(Object? error) => error is ApiException
      ? error.userMessage
      : 'Gagal memuat riwayat. Coba lagi dalam beberapa saat.';
}

class _HistoryCard extends StatelessWidget {
  const _HistoryCard({
    required this.item,
    required this.dateLabel,
    required this.opening,
    required this.onTap,
  });

  final HistoryAttempt item;
  final String dateLabel;
  final bool opening;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final (icon, iconColor, bg) = _skillStyle(item.skill);
    final statusColor = _statusColor(item.status);

    return AppCard(
      onTap: onTap,
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(10)),
            child: Icon(icon, color: iconColor, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${item.skillLabel} · $dateLabel',
                  style: AppText.small,
                ),
                const SizedBox(height: 4),
                Text(
                  item.displayTitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppText.sans(size: 15, weight: FontWeight.w600, height: 1.35),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      item.statusLabel,
                      style: AppText.sans(size: 13, weight: FontWeight.w600, color: statusColor),
                    ),
                    if (item.score case final score?)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.highlight,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          score.formatted,
                          style: AppText.sans(size: 12, weight: FontWeight.w700),
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (opening)
            const SizedBox(
              width: 20,
              height: 20,
              child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary),
            )
          else if (onTap != null)
            const Icon(Icons.chevron_right, color: AppColors.primary),
        ],
      ),
    );
  }

  static (IconData, Color, Color) _skillStyle(String skill) => switch (skill) {
        'writing' => (Icons.edit_outlined, AppColors.primary, AppColors.writingBg),
        'reading' => (Icons.menu_book_outlined, AppColors.readingIcon, AppColors.readingBg),
        'speaking' => (Icons.mic_none_rounded, AppColors.speakingIcon, AppColors.speakingBg),
        'listening' => (Icons.headphones_outlined, AppColors.listeningIcon, AppColors.listeningBg),
        _ => (Icons.history_rounded, AppColors.primary, AppColors.primarySoft),
      };

  static Color _statusColor(String status) => switch (status) {
        'completed' => AppColors.success,
        'in_progress' => AppColors.primary,
        'submitted' || 'evaluating' => AppColors.warning,
        'failed' => AppColors.error,
        _ => AppColors.textMuted,
      };
}
