import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../config/app_config.dart';
import '../../theme/cobalt_theme.dart';
import '../../theme/cobalt_tokens.dart';
import '../../widgets/cobalt_card.dart';
import '../../widgets/cobalt_segmented.dart';
import '../../widgets/cobalt_toast.dart';
import '../../widgets/cobalt_toggle.dart';
import '../../widgets/sub_page_header.dart';
import '../clock/clock_notifier.dart';
import '../history/shifts_notifier.dart';
import '../reports/forecast_provider.dart';
import 'settings_notifier.dart';
import 'version_check_provider.dart';

/// Full-screen Cobalt Settings view.
/// - Balanced header (`Back` | `Settings` | empty — no Live pill in top-right)
/// - `Live | Demo` switch with fixed-height (`136dp`) environment card
/// - Prominent `Contracts & Profiles` entry card
/// - Preferences + version footer (`Billable vX.Y.Z` without suffix)
class SettingsScreen extends ConsumerStatefulWidget {
  final VoidCallback onBack;
  final VoidCallback onOpenContracts;

  const SettingsScreen({
    super.key,
    required this.onBack,
    required this.onOpenContracts,
  });

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _tokenRevealed = false;

  Future<void> _switchEnv(AppSettings current, String nextEnv) async {
    if (current.environment == nextEnv) return;
    await ref.read(settingsProvider.notifier).saveSettings(
          prodToken: current.prodToken,
          environment: nextEnv,
          prodVibrationsEnabled: current.prodVibrationsEnabled,
          prodShiftReminderMinutes: current.prodReminderMinutes,
          vibrationsEnabled: current.vibrationsEnabled,
          shiftReminderMinutes: current.shiftReminderMinutes,
        );
    ref.invalidate(currentStatusProvider);
    ref.invalidate(shiftsProvider);
    if (mounted) {
      showCobaltToast(
        context,
        'Environment: ${nextEnv == 'demo' ? 'Demo' : 'Live'}',
        dotColor:
            nextEnv == 'demo' ? CobaltColors.planned : CobaltColors.remote,
      );
    }
  }

  Future<void> _toggleHaptics(AppSettings current, bool next) async {
    await ref.read(settingsProvider.notifier).saveSettings(
          prodToken: current.prodToken,
          environment: current.environment,
          prodVibrationsEnabled: next,
          prodShiftReminderMinutes: current.prodReminderMinutes,
          vibrationsEnabled: next,
          shiftReminderMinutes: current.shiftReminderMinutes,
        );
  }

  Future<void> _editToken(AppSettings current) async {
    final controller = TextEditingController(text: current.prodToken);
    final updated = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text(
          'Device Bearer Token',
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
        ),
        content: TextField(
          controller: controller,
          autofocus: true,
          obscureText: false,
          style: CobaltText.mono(size: 12),
          decoration: const InputDecoration(hintText: 'Paste bearer token'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (updated == null) return;
    await ref.read(settingsProvider.notifier).saveSettings(
          prodToken: updated,
          environment: current.environment,
          prodVibrationsEnabled: current.prodVibrationsEnabled,
          prodShiftReminderMinutes: current.prodReminderMinutes,
          vibrationsEnabled: current.vibrationsEnabled,
          shiftReminderMinutes: current.shiftReminderMinutes,
        );
    ref.invalidate(currentStatusProvider);
    if (mounted) {
      showCobaltToast(context, 'Token saved');
    }
  }

  Future<void> _cycleReminder(AppSettings current) async {
    const options = [0, 5, 10, 15, 30];
    final idx = options.indexOf(current.shiftReminderMinutes);
    final next = options[(idx + 1) % options.length];
    await ref.read(settingsProvider.notifier).saveSettings(
          prodToken: current.prodToken,
          environment: current.environment,
          prodVibrationsEnabled: current.prodVibrationsEnabled,
          prodShiftReminderMinutes: next,
          vibrationsEnabled: current.vibrationsEnabled,
          shiftReminderMinutes: next,
        );
  }

  @override
  Widget build(BuildContext context) {
    final settingsAsync = ref.watch(settingsProvider);
    final versionAsync = ref.watch(versionCheckProvider);

    return settingsAsync.when(
      loading: () => const Center(
        child: CircularProgressIndicator(color: CobaltColors.planned),
      ),
      error: (err, _) => Center(
        child: Text(
          'Failed to load settings: $err',
          style: const TextStyle(color: CobaltColors.dangerSoft),
        ),
      ),
      data: (settings) {
        final isDemo = settings.environment == 'demo';
        final reminderText = settings.shiftReminderMinutes > 0
            ? '${settings.shiftReminderMinutes} minutes before'
            : 'Off';

        final versionLabel = versionAsync.when(
          data: (v) => v.hasUpdate
              ? 'Update ${v.latestDisplay}'
              : (v.isUpToDate ? '● Up to date' : '● Offline'),
          loading: () => 'Checking…',
          error: (_, _) => '● Offline',
        );
        final versionColor = versionAsync.maybeWhen(
          data: (v) =>
              v.hasUpdate ? CobaltColors.officeSoft : CobaltColors.remoteSoft,
          orElse: () => CobaltColors.textMuted,
        );

        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
          children: [
            // Clean balanced header (no Live pill on right)
            SubPageHeader(
              backLabel: 'Back',
              title: 'Settings',
              onBack: widget.onBack,
            ),
            const SizedBox(height: 12),

            // Live | Demo segmented switcher
            CobaltSegmented<String>(
              selected: isDemo ? 'demo' : 'production',
              onChanged: (env) => _switchEnv(settings, env),
              options: const [
                CobaltSegmentOption(value: 'production', label: 'Live'),
                CobaltSegmentOption(value: 'demo', label: 'Demo'),
              ],
            ),
            const SizedBox(height: 14),

            // Fixed-height container so switching Live <-> Demo never shifts height
            SizedBox(
              height: 148,
              child: isDemo
                  ? CobaltCard(
                      padding: const EdgeInsets.all(14),
                      color: CobaltColors.planned.withValues(alpha: 0.10),
                      borderColor: CobaltColors.planned.withValues(alpha: 0.30),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                width: 32,
                                height: 32,
                                decoration: BoxDecoration(
                                  color: CobaltColors.planned
                                      .withValues(alpha: 0.16),
                                  borderRadius:
                                      BorderRadius.circular(CobaltRadii.sm),
                                  border: Border.all(
                                    color: CobaltColors.planned
                                        .withValues(alpha: 0.30),
                                  ),
                                ),
                                child: const Icon(
                                  Icons.wifi_off_rounded,
                                  size: 16,
                                  color: CobaltColors.plannedSoft,
                                ),
                              ),
                              const SizedBox(width: 10),
                              const Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Demo mode is fully offline.',
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: CobaltColors.plannedText,
                                      ),
                                    ),
                                    SizedBox(height: 2),
                                    Text(
                                      'Changes stay on this device and never sync.',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Color(0xBFC7D2FE),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          SizedBox(
                            width: double.infinity,
                            height: 40,
                            child: OutlinedButton(
                              onPressed: () {
                                ref.invalidate(currentStatusProvider);
                                ref.invalidate(shiftsProvider);
                                ref.invalidate(forecastPlannerProvider);
                                showCobaltToast(
                                  context,
                                  'Demo data reset',
                                  dotColor: CobaltColors.planned,
                                );
                              },
                              style: OutlinedButton.styleFrom(
                                backgroundColor:
                                    CobaltColors.canvas.withValues(alpha: 0.58),
                                side: const BorderSide(
                                  color: CobaltColors.hairline,
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius:
                                      BorderRadius.circular(CobaltRadii.md),
                                ),
                              ),
                              child: const Text(
                                'Reset Demo Data',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: CobaltColors.plannedText,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    )
                  : CobaltCard(
                      padding: EdgeInsets.zero,
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'API BASE URL',
                                    style: CobaltText.eyebrow(),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    settings.prodUrl,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: CobaltText.mono(
                                      size: 12,
                                      color: CobaltColors.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const Divider(
                            height: 1,
                            color: CobaltColors.hairlineSubtle,
                          ),
                          Padding(
                            padding: const EdgeInsets.fromLTRB(14, 10, 12, 12),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'DEVICE BEARER TOKEN',
                                        style: CobaltText.eyebrow(),
                                      ),
                                      const SizedBox(height: 4),
                                      GestureDetector(
                                        onTap: () => _editToken(settings),
                                        child: Text(
                                          settings.prodToken.isEmpty
                                              ? 'Tap to set token'
                                              : (_tokenRevealed
                                                  ? settings.prodToken
                                                  : '••••••••••••••••••••'),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: CobaltText.mono(
                                            size: 12,
                                            color: settings.prodToken.isEmpty
                                                ? CobaltColors.officeSoft
                                                : CobaltColors.textSecondary,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                InkWell(
                                  borderRadius:
                                      BorderRadius.circular(CobaltRadii.sm),
                                  onTap: () => setState(
                                    () => _tokenRevealed = !_tokenRevealed,
                                  ),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 11,
                                      vertical: 7,
                                    ),
                                    decoration: BoxDecoration(
                                      color: CobaltColors.elevated
                                          .withValues(alpha: 0.9),
                                      borderRadius:
                                          BorderRadius.circular(CobaltRadii.sm),
                                      border: Border.all(
                                        color: CobaltColors.hairline,
                                      ),
                                    ),
                                    child: Text(
                                      _tokenRevealed ? 'Hide' : 'Reveal',
                                      style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w500,
                                        color: CobaltColors.textPrimary,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
            ),
            const SizedBox(height: 14),

            // Contracts & Profiles entry card
            CobaltTapCard(
              onTap: widget.onOpenContracts,
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: CobaltColors.office.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(CobaltRadii.md),
                      border: Border.all(
                        color: CobaltColors.office.withValues(alpha: 0.30),
                      ),
                    ),
                    child: const Icon(
                      Icons.description_outlined,
                      size: 20,
                      color: CobaltColors.officeSoft,
                    ),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Contracts & Profiles',
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            color: CobaltColors.textPrimary,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Manage contracts, templates & signature',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 11,
                            color: CobaltColors.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(
                    Icons.chevron_right_rounded,
                    size: 20,
                    color: CobaltColors.textMuted,
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),

            // Preferences
            CobaltCard(
              padding: EdgeInsets.zero,
              child: Column(
                children: [
                  InkWell(
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(CobaltRadii.xl),
                    ),
                    onTap: () => _cycleReminder(settings),
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          const Text(
                            'Target End Reminder',
                            style: TextStyle(
                              fontSize: 13,
                              color: CobaltColors.textPrimary,
                            ),
                          ),
                          Text(
                            reminderText,
                            style: CobaltText.mono(
                              size: 11,
                              weight: FontWeight.w500,
                              color: settings.shiftReminderMinutes > 0
                                  ? CobaltColors.remoteSoft
                                  : CobaltColors.textMuted,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Divider(height: 1, color: CobaltColors.hairlineSubtle),
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'Haptic Feedback',
                          style: TextStyle(
                            fontSize: 13,
                            color: CobaltColors.textPrimary,
                          ),
                        ),
                        CobaltToggle(
                          value: settings.vibrationsEnabled,
                          activeColor: CobaltColors.remote,
                          semanticsLabel: 'Toggle haptic feedback',
                          onChanged: (v) => _toggleHaptics(settings, v),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1, color: CobaltColors.hairlineSubtle),
                  const Padding(
                    padding: EdgeInsets.all(14),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Live Updates',
                          style: TextStyle(
                            fontSize: 13,
                            color: CobaltColors.textPrimary,
                          ),
                        ),
                        SizedBox(width: 12),
                        Flexible(
                          child: Text(
                            'Active · MetricStyle',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.right,
                            style: TextStyle(
                              fontSize: 11,
                              color: CobaltColors.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),

            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Text(
                    'Billable v${AppConfig.appVersion}',
                    style: CobaltText.mono(
                      size: 11,
                      color: CobaltColors.textMuted,
                    ),
                  ),
                  Text(
                    versionLabel,
                    style: CobaltText.mono(size: 11, color: versionColor),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
