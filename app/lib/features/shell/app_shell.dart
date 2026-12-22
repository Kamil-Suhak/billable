import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../theme/cobalt_theme.dart';
import '../../theme/cobalt_tokens.dart';
import '../../widgets/ambient_flow_background.dart';
import '../../widgets/billable_logo.dart';
import '../../widgets/cobalt_toast.dart';
import '../clock/clock_notifier.dart';
import '../clock/clock_screen.dart';
import '../history/shifts_screen.dart';
import '../history/shifts_notifier.dart';
import '../history/stats_screen.dart';
import '../plan/plan_screen.dart';
import '../reports/forecast_provider.dart';
import '../reports/reports_screen.dart';
import '../settings/contracts_screen.dart';
import '../settings/settings_notifier.dart';
import '../settings/settings_screen.dart';

enum _RootTab { clock, plan, shifts, reports }

enum _SubPage { settings, contracts, stats }

/// Root Cobalt application shell tuned for edge-to-edge tall screens (e.g. Motorola G86).
///
/// - Full-screen flowing ambient background behind header, content, and bottom bar
/// - Unified top strip extending to the top edge with enlarged icon-only logo (no wordmark)
/// - `DEMO` badge shown ONLY in Demo mode
/// - 4-tab bottom bar (`Clock | Plan | Shifts | Reports`), hidden on pushed full-screen pages
class AppShell extends ConsumerStatefulWidget {
  const AppShell({super.key});

  @override
  ConsumerState<AppShell> createState() => _AppShellState();
}

class _AppShellState extends ConsumerState<AppShell>
    with SingleTickerProviderStateMixin {
  _RootTab _tab = _RootTab.clock;
  _SubPage? _subPage;
  bool _syncSpinning = false;

  void _selectTab(_RootTab tab) {
    setState(() {
      _tab = tab;
      _subPage = null;
    });
  }

  void _openSubPage(_SubPage page) {
    setState(() => _subPage = page);
  }

  void _popSubPage() {
    setState(() {
      if (_subPage == _SubPage.contracts) {
        _subPage = _SubPage.settings;
      } else {
        _subPage = null;
      }
    });
  }

  Future<void> _syncNow() async {
    if (_syncSpinning) return;
    setState(() => _syncSpinning = true);
    try {
      await ref.read(currentStatusProvider.notifier).refreshStatus();
      ref.invalidate(shiftsProvider);
      final isDemo = ref.read(settingsProvider).value?.environment == 'demo';
      if (mounted) {
        showCobaltToast(
          context,
          isDemo ? 'Demo mode — offline only' : 'Synced',
          dotColor: isDemo ? CobaltColors.planned : CobaltColors.remote,
        );
      }
    } finally {
      if (mounted) setState(() => _syncSpinning = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(currentStatusProvider).value;
    final settings = ref.watch(settingsProvider).value;
    final isDemo = settings?.environment == 'demo';

    final isIn = status?.isClockedIn ?? false;
    final targetMins = status?.targetDuration?.inMinutes;
    final elapsedMins = isIn && status?.activeSince != null
        ? DateTime.now().difference(status!.activeSince!.toLocal()).inMinutes
        : (status?.elapsedSeconds != null ? status!.elapsedSeconds! ~/ 60 : null);
    final remainingMins = (isIn && targetMins != null && elapsedMins != null)
        ? targetMins - elapsedMins
        : null;

    final tone = ambientToneFor(
      isClockedIn: isIn,
      location: status?.activeLocation,
      remainingMinutes: remainingMins,
    );
    final flowDuration = ambientFlowDurationFor(
      isClockedIn: isIn,
      remainingMinutes: remainingMins,
    );

    final Widget body;
    if (_subPage == _SubPage.settings) {
      body = SettingsScreen(
        onBack: _popSubPage,
        onOpenContracts: () => _openSubPage(_SubPage.contracts),
      );
    } else if (_subPage == _SubPage.contracts) {
      body = ContractsScreen(onBack: _popSubPage);
    } else if (_subPage == _SubPage.stats) {
      body = StatsScreen(onBack: _popSubPage);
    } else {
      switch (_tab) {
        case _RootTab.clock:
          body = const ClockScreen();
        case _RootTab.plan:
          body = const PlanScreen();
        case _RootTab.shifts:
          body = ShiftsScreen(
            onOpenStats: () => _openSubPage(_SubPage.stats),
          );
        case _RootTab.reports:
          body = const ReportsScreen();
      }
    }

    return PopScope(
      canPop: _subPage == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _subPage != null) _popSubPage();
      },
      child: Scaffold(
        backgroundColor: CobaltColors.canvas,
        body: AmbientFlowBackground(
          tone: tone,
          flowDuration: flowDuration,
          child: Column(
            children: [
              // Unified top strip extending cleanly up behind the status bar / punch-hole cutout
              ClipRect(
                child: BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
                  child: Container(
                    decoration: const BoxDecoration(
                      color: CobaltColors.headerGlass,
                      border: Border(
                        bottom: BorderSide(color: CobaltColors.hairline),
                      ),
                    ),
                    child: SafeArea(
                      bottom: false,
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 12, 10),
                        child: Row(
                          children: [
                            const BillableLogo(size: 30),
                            if (isDemo) ...[
                              const SizedBox(width: 10),
                              InkWell(
                                borderRadius:
                                    BorderRadius.circular(CobaltRadii.sm),
                                onTap: () => _openSubPage(_SubPage.settings),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: CobaltColors.planned
                                        .withValues(alpha: 0.16),
                                    borderRadius:
                                        BorderRadius.circular(CobaltRadii.sm),
                                    border: Border.all(
                                      color: CobaltColors.planned
                                          .withValues(alpha: 0.35),
                                    ),
                                  ),
                                  child: Text(
                                    'DEMO',
                                    style: CobaltText.mono(
                                      size: 11,
                                      weight: FontWeight.w600,
                                      color: CobaltColors.planned,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                            const Spacer(),
                            IconButton(
                              tooltip: 'Sync now',
                              onPressed: _syncNow,
                              icon: AnimatedRotation(
                                turns: _syncSpinning ? 1 : 0,
                                duration: const Duration(milliseconds: 500),
                                child: const Icon(
                                  Icons.sync_rounded,
                                  size: 20,
                                  color: CobaltColors.textSecondary,
                                ),
                              ),
                            ),
                            IconButton(
                              tooltip: 'Settings',
                              onPressed: () {
                                if (_subPage == _SubPage.settings) {
                                  _popSubPage();
                                } else {
                                  _openSubPage(_SubPage.settings);
                                }
                              },
                              icon: const Icon(
                                Icons.settings_outlined,
                                size: 20,
                                color: CobaltColors.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),

              Expanded(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 180),
                  child: KeyedSubtree(
                    key: ValueKey(_subPage?.name ?? _tab.name),
                    child: body,
                  ),
                ),
              ),

              if (_subPage == null)
                ClipRect(
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                    child: Container(
                      decoration: const BoxDecoration(
                        color: CobaltColors.navGlass,
                        border: Border(
                          top: BorderSide(color: CobaltColors.hairline),
                        ),
                      ),
                      child: SafeArea(
                        top: false,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                          child: Row(
                            children: [
                              _NavItem(
                                icon: Icons.schedule_rounded,
                                label: 'Clock',
                                active: _tab == _RootTab.clock,
                                onTap: () => _selectTab(_RootTab.clock),
                              ),
                              _NavItem(
                                icon: Icons.calendar_today_outlined,
                                label: 'Plan',
                                active: _tab == _RootTab.plan,
                                onTap: () {
                                  _selectTab(_RootTab.plan);
                                  final planner =
                                      ref.read(forecastPlannerProvider);
                                  if (planner.forecast == null &&
                                      !planner.isLoading) {
                                    ref
                                        .read(forecastPlannerProvider.notifier)
                                        .loadMonth(planner.month);
                                  }
                                },
                              ),
                              _NavItem(
                                icon: Icons.notes_rounded,
                                label: 'Shifts',
                                active: _tab == _RootTab.shifts,
                                onTap: () => _selectTab(_RootTab.shifts),
                              ),
                              _NavItem(
                                icon: Icons.description_outlined,
                                label: 'Reports',
                                active: _tab == _RootTab.reports,
                                onTap: () => _selectTab(_RootTab.reports),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool active;
  final VoidCallback onTap;

  const _NavItem({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(CobaltRadii.md),
          onTap: onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 160),
            padding: const EdgeInsets.symmetric(vertical: 7),
            decoration: BoxDecoration(
              color: active
                  ? Colors.white.withValues(alpha: 0.10)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(CobaltRadii.md),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  size: 19,
                  color: active
                      ? CobaltColors.textPrimary
                      : CobaltColors.textMuted,
                ),
                const SizedBox(height: 3),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w500,
                    color: active
                        ? CobaltColors.textPrimary
                        : CobaltColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
