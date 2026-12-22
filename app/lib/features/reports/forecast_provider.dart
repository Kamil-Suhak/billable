import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../api/models.dart';
import '../../services/platform/platform_services.dart';
import '../clock/clock_notifier.dart';

class ForecastPlannerState {
  final String month;
  final ForecastStrategy strategy;
  final int roundingMinutes;
  final Set<String> excludedDates;
  final Map<String, int> pinnedShifts;
  final ForecastResponse? forecast;
  final SavedMonthlyPlan? savedPlan;
  final bool isLoading;
  final bool isSaving;
  final bool isDirty;
  final String? error;

  const ForecastPlannerState({
    required this.month,
    this.strategy = ForecastStrategy.habit,
    this.roundingMinutes = 60,
    this.excludedDates = const {},
    this.pinnedShifts = const {},
    this.forecast,
    this.savedPlan,
    this.isLoading = false,
    this.isSaving = false,
    this.isDirty = false,
    this.error,
  });

  ForecastPlannerState copyWith({
    String? month,
    ForecastStrategy? strategy,
    int? roundingMinutes,
    Set<String>? excludedDates,
    Map<String, int>? pinnedShifts,
    ForecastResponse? forecast,
    SavedMonthlyPlan? savedPlan,
    bool? isLoading,
    bool? isSaving,
    bool? isDirty,
    String? error,
    bool clearError = false,
    bool clearSavedPlan = false,
  }) {
    return ForecastPlannerState(
      month: month ?? this.month,
      strategy: strategy ?? this.strategy,
      roundingMinutes: roundingMinutes ?? this.roundingMinutes,
      excludedDates: excludedDates ?? this.excludedDates,
      pinnedShifts: pinnedShifts ?? this.pinnedShifts,
      forecast: forecast ?? this.forecast,
      savedPlan: clearSavedPlan ? null : (savedPlan ?? this.savedPlan),
      isLoading: isLoading ?? this.isLoading,
      isSaving: isSaving ?? this.isSaving,
      isDirty: isDirty ?? this.isDirty,
      error: clearError ? null : (error ?? this.error),
    );
  }
}

String _currentMonthKey() {
  final now = DateTime.now();
  return '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}';
}

/// Headless Riverpod controller for the shift-aware tri-state monthly planner.
///
/// Supports instant strategy switches, cycling `auto -> excluded -> auto`
/// (and `pinned -> auto -> excluded`), pinning 30m-increment durations with
/// debounced (150ms) server-side reflow, and saving plans + triggering widget sync.
class ForecastPlannerNotifier extends Notifier<ForecastPlannerState> {
  Timer? _reflowDebounce;
  final Duration debounceDuration;

  ForecastPlannerNotifier({
    this.debounceDuration = const Duration(milliseconds: 150),
  });

  @override
  ForecastPlannerState build() {
    ref.onDispose(() {
      _reflowDebounce?.cancel();
    });
    return ForecastPlannerState(month: _currentMonthKey());
  }

  /// Loads any persisted plan for [month] and fetches a fresh forecast reflow.
  Future<void> loadMonth(String month) async {
    _reflowDebounce?.cancel();
    state = state.copyWith(
      month: month,
      isLoading: true,
      clearError: true,
    );

    final client = ref.read(apiClientProvider);
    try {
      final saved = await client.getMonthlyPlan(month);
      final strategy = saved?.strategy ?? ForecastStrategy.habit;
      final roundingMinutes = saved?.roundingMinutes ?? 60;
      final excludedDates = saved != null
          ? Set<String>.from(saved.excludedDates)
          : <String>{};
      final pinnedShifts = saved != null
          ? Map<String, int>.from(saved.pinnedShifts)
          : <String, int>{};

      final forecast = await client.forecastMonth(
        month: month,
        strategy: strategy,
        roundingMinutes: roundingMinutes,
        excludedDates: excludedDates.toList()..sort(),
        pinnedShifts: pinnedShifts,
      );

      state = ForecastPlannerState(
        month: month,
        strategy: strategy,
        roundingMinutes: roundingMinutes,
        excludedDates: excludedDates,
        pinnedShifts: pinnedShifts,
        forecast: forecast,
        savedPlan: saved,
        isLoading: false,
        isDirty: false,
      );
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        error: e.toString(),
      );
    }
  }

  /// Immediately updates strategy and triggers a stateless reflow.
  Future<void> setStrategy(ForecastStrategy strategy) async {
    if (state.strategy == strategy && state.forecast != null) return;
    state = state.copyWith(
      strategy: strategy,
      isDirty: true,
      clearError: true,
    );
    await _reflowNow();
  }

  /// Sets rounding step (30 or 60 minutes) and triggers reflow.
  Future<void> setRoundingMinutes(int minutes) async {
    final normalized = minutes == 30 ? 30 : 60;
    if (state.roundingMinutes == normalized) return;
    state = state.copyWith(
      roundingMinutes: normalized,
      isDirty: true,
      clearError: true,
    );
    await _reflowNow();
  }

  /// Cycles day state:
  /// - `auto` -> `excluded`
  /// - `excluded` -> `auto`
  /// - `pinned` -> `auto`
  Future<void> cycleDayState(String date) async {
    final excluded = Set<String>.from(state.excludedDates);
    final pinned = Map<String, int>.from(state.pinnedShifts);

    if (pinned.containsKey(date)) {
      pinned.remove(date);
    } else if (excluded.contains(date)) {
      excluded.remove(date);
    } else {
      excluded.add(date);
    }

    state = state.copyWith(
      excludedDates: excluded,
      pinnedShifts: pinned,
      isDirty: true,
      clearError: true,
    );
    await _reflowNow();
  }

  /// Pins a custom duration (in minutes) on [date] and debounces reflow by 150ms.
  /// Passing `<= 0` removes the pin and returns the day to `auto`.
  void pinDayMinutes(String date, int minutes, {bool immediate = false}) {
    final excluded = Set<String>.from(state.excludedDates);
    final pinned = Map<String, int>.from(state.pinnedShifts);

    excluded.remove(date);
    if (minutes <= 0) {
      pinned.remove(date);
    } else {
      pinned[date] = minutes;
    }

    state = state.copyWith(
      excludedDates: excluded,
      pinnedShifts: pinned,
      isDirty: true,
      clearError: true,
    );

    _reflowDebounce?.cancel();
    if (immediate) {
      unawaited(_reflowNow());
    } else {
      _reflowDebounce = Timer(debounceDuration, () {
        unawaited(_reflowNow());
      });
    }
  }

  /// Resets non-holiday manual overrides and re-runs the solver using the selected strategy.
  /// When [keepExcluded] is true, user-excluded days remain locked out.
  Future<void> smartAutofill({
    ForecastStrategy? strategy,
    bool keepExcluded = true,
  }) async {
    final nextStrategy = strategy ?? state.strategy;
    final nextExcluded = keepExcluded
        ? Set<String>.from(state.excludedDates)
        : <String>{};
    state = state.copyWith(
      strategy: nextStrategy,
      excludedDates: nextExcluded,
      pinnedShifts: const {},
      isDirty: true,
      clearError: true,
    );
    await _reflowNow();
  }

  /// Clears pinned overrides and sets non-holiday days to `auto` with zero planned minutes.
  void clearAutoOverrides() {
    _reflowDebounce?.cancel();
    final current = state.forecast;
    final clearedDays = current?.days
        .map((d) => ForecastDay(
              date: d.date,
              weekday: d.weekday,
              state: d.isHoliday ? PlannerDayState.excluded : PlannerDayState.auto,
              minutes: 0,
              suggestedLocation: d.suggestedLocation,
              locationConfidence: d.locationConfidence,
              usualHours: d.usualHours,
              isHoliday: d.isHoliday,
              holidayName: d.holidayName,
            ))
        .toList();

    ForecastResponse? clearedForecast;
    if (current != null && clearedDays != null) {
      clearedForecast = ForecastResponse(
        month: current.month,
        regime: current.regime,
        summary: ForecastSummary(
          goalMinutes: current.summary.goalMinutes,
          recordedMinutes: current.summary.recordedMinutes,
          activeShiftProjectedMinutes:
              current.summary.activeShiftProjectedMinutes,
          plannedMinutes: 0,
          totalMinutes: current.summary.recordedMinutes +
              current.summary.activeShiftProjectedMinutes,
          recordedUniqueDays: current.summary.recordedUniqueDays,
          plannedNewDays: 0,
          maxZalacznikDays: current.summary.maxZalacznikDays,
          isFeasible: current.summary.recordedMinutes +
                  current.summary.activeShiftProjectedMinutes ==
              current.summary.goalMinutes,
          goalHitProbability: current.summary.goalHitProbability,
          projectedFinishDate: current.summary.projectedFinishDate,
          unconstrainedP50Hours: current.summary.unconstrainedP50Hours,
        ),
        todayContext: current.todayContext,
        days: clearedDays,
        habitProfile: current.habitProfile,
      );
    }

    state = state.copyWith(
      excludedDates: const {},
      pinnedShifts: const {},
      forecast: clearedForecast,
      isDirty: true,
      clearError: true,
    );
  }

  /// Persists the active monthly plan via PUT /api/v1/forecast/plan/:month
  /// and notifies the native widget bridge to refresh the read-only Forecast Widget.
  Future<ForecastResponse?> saveAndSyncPlan({String? submittedAtUtc}) async {
    _reflowDebounce?.cancel();
    state = state.copyWith(isSaving: true, clearError: true);

    final client = ref.read(apiClientProvider);
    final baselinePlan = state.forecast?.toPlannedShiftPayload() ?? const [];

    try {
      final updated = await client.saveMonthlyPlan(
        month: state.month,
        strategy: state.strategy,
        roundingMinutes: state.roundingMinutes,
        excludedDates: state.excludedDates.toList()..sort(),
        pinnedShifts: state.pinnedShifts,
        baselinePlan: baselinePlan,
        submittedAtUtc: submittedAtUtc,
      );

      final saved = SavedMonthlyPlan(
        month: state.month,
        strategy: state.strategy,
        roundingMinutes: state.roundingMinutes,
        excludedDates: state.excludedDates.toList()..sort(),
        pinnedShifts: Map<String, int>.from(state.pinnedShifts),
        baselinePlan: baselinePlan,
        updatedAtUtc: DateTime.now().toUtc(),
      );

      state = state.copyWith(
        forecast: updated,
        savedPlan: saved,
        isSaving: false,
        isDirty: false,
      );

      // Best-effort refresh trigger for native Android widget; never fail plan save.
      unawaited(
        ref.read(widgetSyncServiceProvider).syncWidgetStatus(
              isClockedIn: updated.todayContext.hasActiveShift,
            ),
      );
      return updated;
    } catch (e) {
      state = state.copyWith(
        isSaving: false,
        error: e.toString(),
      );
      return null;
    }
  }

  Future<void> _reflowNow() async {
    final client = ref.read(apiClientProvider);
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final updated = await client.forecastMonth(
        month: state.month,
        strategy: state.strategy,
        roundingMinutes: state.roundingMinutes,
        excludedDates: state.excludedDates.toList()..sort(),
        pinnedShifts: state.pinnedShifts,
      );
      state = state.copyWith(
        forecast: updated,
        isLoading: false,
      );
    } catch (e) {
      state = state.copyWith(
        isLoading: false,
        error: e.toString(),
      );
    }
  }
}

final forecastPlannerProvider =
    NotifierProvider<ForecastPlannerNotifier, ForecastPlannerState>(
  ForecastPlannerNotifier.new,
);
