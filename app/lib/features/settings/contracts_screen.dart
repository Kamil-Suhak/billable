import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../api/models.dart';
import '../../core/formatters.dart';
import '../../theme/cobalt_theme.dart';
import '../../theme/cobalt_tokens.dart';
import '../../widgets/cobalt_card.dart';
import '../../widgets/cobalt_toast.dart';
import '../../widgets/signature_preview.dart';
import '../../widgets/sub_page_header.dart';
import '../clock/clock_notifier.dart';

/// Full-screen Contracts & Profiles view pushed from Settings.
/// - Contracts bound to profile + reusable template
/// - Inline `+ New` contract creator
/// - Reusable Templates manager (usage count + Replace action)
/// - Dark checkerboard Signature preview (no raw filenames or storage jargon)
class ContractsScreen extends ConsumerStatefulWidget {
  final VoidCallback onBack;

  const ContractsScreen({
    super.key,
    required this.onBack,
  });

  @override
  ConsumerState<ContractsScreen> createState() => _ContractsScreenState();
}

class _ContractsScreenState extends ConsumerState<ContractsScreen> {
  ContractProfile? _profile;
  Uint8List? _signatureBytes;
  bool _loading = true;
  bool _showNewForm = false;
  bool _saving = false;

  // Reusable template entries displayed in the contract creator dropdown.
  final List<({String id, String name, String updatedLabel})> _templates = [
    (
      id: 'tpl-default',
      name: 'Contract Template',
      updatedLabel: 'Uploaded',
    ),
  ];
  String _selectedTemplateId = 'tpl-default';

  final _profileNameCtrl = TextEditingController();
  final _effDateCtrl = TextEditingController(
    text: CobaltFormat.dateKey(DateTime.now()),
  );
  final _hoursCtrl = TextEditingController(text: '120');
  final _rateCtrl = TextEditingController(text: '50');
  final _placeCtrl = TextEditingController(text: 'Kraków');

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  @override
  void dispose() {
    _profileNameCtrl.dispose();
    _effDateCtrl.dispose();
    _hoursCtrl.dispose();
    _rateCtrl.dispose();
    _placeCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final api = ref.read(apiClientProvider);
      final profile = await api.getContractProfileModel();
      Uint8List? sig;
      try {
        sig = await api.getSignatureAsset();
      } catch (_) {}
      if (!mounted) return;
      setState(() {
        _profile = profile;
        _signatureBytes = sig;
        _profileNameCtrl.text = profile.contractorName;
        if (profile.issuePlace != null && profile.issuePlace!.isNotEmpty) {
          _placeCtrl.text = profile.issuePlace!;
        }
      });
    } catch (e) {
      if (mounted) {
        showCobaltToast(
          context,
          'Could not load contracts',
          dotColor: CobaltColors.danger,
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _saveNewContract() async {
    if (_saving) return;
    final hours = double.tryParse(_hoursCtrl.text.trim()) ?? 0;
    final rate = double.tryParse(_rateCtrl.text.trim()) ?? 0;
    final eff = _effDateCtrl.text.trim();
    if (hours <= 0 || rate <= 0 || eff.isEmpty) {
      showCobaltToast(
        context,
        'Enter valid date, hours, and rate',
        dotColor: CobaltColors.office,
      );
      return;
    }

    setState(() => _saving = true);
    try {
      final current = _profile ??
          const ContractProfile(
            contractorName: '',
            contractDate: '',
            hourlyRatePln: 0,
            monthlyHours: 80,
          );
      final nextVersion = 'v${current.regimes.length + 1}';
      final updatedRegimes = [
        ContractRegime(
          id: 'regime-$nextVersion',
          effectiveFrom: eff,
          monthlyHours: hours,
          hourlyRatePln: rate,
          grossAmountPln: hours * rate,
          label: nextVersion,
        ),
        ...current.regimes,
      ]..sort((a, b) => b.effectiveFrom.compareTo(a.effectiveFrom));

      final nextProfile = ContractProfile(
        contractorName: _profileNameCtrl.text.trim().isNotEmpty
            ? _profileNameCtrl.text.trim()
            : current.contractorName,
        contractDate: current.contractDate,
        hourlyRatePln: rate,
        monthlyHours: hours,
        grossAmountPln: hours * rate,
        issuePlace: _placeCtrl.text.trim().isNotEmpty
            ? _placeCtrl.text.trim()
            : current.issuePlace,
        regimes: updatedRegimes,
        assets: current.assets,
      );

      final saved =
          await ref.read(apiClientProvider).updateContractProfile(nextProfile);
      if (!mounted) return;
      setState(() {
        _profile = saved;
        _showNewForm = false;
      });
      showCobaltToast(
        context,
        'Added contract $nextVersion',
        dotColor: CobaltColors.office,
      );
    } catch (e) {
      if (mounted) {
        showCobaltToast(
          context,
          'Save failed: $e',
          dotColor: CobaltColors.danger,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _regimeStatus(ContractRegime r, List<ContractRegime> sorted, int idx) {
    final today = CobaltFormat.dateKey(DateTime.now());
    if (r.effectiveFrom.compareTo(today) > 0) return 'upcoming';
    if (idx == 0) return 'active';
    return 'archived';
  }

  @override
  Widget build(BuildContext context) {
    final profile = _profile;
    final regimes = profile != null && profile.regimes.isNotEmpty
        ? (List<ContractRegime>.from(profile.regimes)
          ..sort((a, b) => b.effectiveFrom.compareTo(a.effectiveFrom)))
        : (profile != null
            ? [
                ContractRegime(
                  id: 'default',
                  effectiveFrom: profile.contractDate.isNotEmpty
                      ? profile.contractDate
                      : '2026-01-01',
                  monthlyHours: profile.monthlyHours,
                  hourlyRatePln: profile.hourlyRatePln,
                  grossAmountPln: profile.grossAmountPln,
                  label: 'v1',
                ),
              ]
            : const <ContractRegime>[]);

    final tplName = _templates
        .firstWhere(
          (t) => t.id == _selectedTemplateId,
          orElse: () => _templates.first,
        )
        .name;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
      children: [
        SubPageHeader(
          backLabel: 'Settings',
          title: 'Contracts & Profiles',
          onBack: widget.onBack,
          trailing: TextButton(
            onPressed: () => setState(() => _showNewForm = !_showNewForm),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: Text(
              _showNewForm ? 'Close' : '+ New',
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: CobaltColors.officeSoft,
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),

        if (_showNewForm) ...[
          CobaltCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('TEMPLATE', style: CobaltText.eyebrow()),
                const SizedBox(height: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  decoration: BoxDecoration(
                    color: CobaltColors.elevated.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(CobaltRadii.md),
                    border: Border.all(color: CobaltColors.hairline),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: _selectedTemplateId,
                      isExpanded: true,
                      dropdownColor: CobaltColors.elevated,
                      style: const TextStyle(
                        fontSize: 12,
                        color: CobaltColors.textPrimary,
                      ),
                      items: [
                        for (final t in _templates)
                          DropdownMenuItem(value: t.id, child: Text(t.name)),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _selectedTemplateId = v);
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _profileNameCtrl,
                  decoration: const InputDecoration(labelText: 'Profile Name'),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _effDateCtrl,
                        style: CobaltText.mono(size: 12),
                        decoration:
                            const InputDecoration(labelText: 'Effective Date'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _hoursCtrl,
                        keyboardType: TextInputType.number,
                        style: CobaltText.mono(size: 12),
                        decoration:
                            const InputDecoration(labelText: 'Monthly Hours'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _rateCtrl,
                        keyboardType: TextInputType.number,
                        style: CobaltText.mono(size: 12),
                        decoration:
                            const InputDecoration(labelText: 'Rate (PLN/h)'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _placeCtrl,
                        decoration:
                            const InputDecoration(labelText: 'Issue Place'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                SizedBox(
                  height: 44,
                  child: FilledButton(
                    onPressed: _saving ? null : _saveNewContract,
                    style: FilledButton.styleFrom(
                      backgroundColor: CobaltColors.office,
                      foregroundColor: CobaltColors.canvas,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(CobaltRadii.md),
                      ),
                    ),
                    child: Text(
                      _saving ? 'Saving…' : 'Save Contract',
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],

        if (_loading)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 40),
            child: Center(
              child: CircularProgressIndicator(color: CobaltColors.office),
            ),
          )
        else ...[
          for (var i = 0; i < regimes.length; i++) ...[
            _ContractCard(
              regime: regimes[i],
              profileName: profile?.contractorName.isNotEmpty == true
                  ? profile!.contractorName
                  : 'Default Profile',
              issuePlace: profile?.issuePlace ?? '—',
              templateName: tplName,
              status: _regimeStatus(regimes[i], regimes, i),
            ),
            const SizedBox(height: 8),
          ],
          const SizedBox(height: 6),

          // Reusable Templates & Signature Preview
          CobaltCard(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('REUSABLE TEMPLATES', style: CobaltText.eyebrow()),
                const SizedBox(height: 12),
                for (final t in _templates)
                  Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: CobaltColors.elevated,
                          borderRadius: BorderRadius.circular(CobaltRadii.sm),
                          border: Border.all(color: CobaltColors.hairline),
                        ),
                        child: const Icon(
                          Icons.description_outlined,
                          size: 16,
                          color: CobaltColors.textSecondary,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              t.name,
                              style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w500,
                                color: CobaltColors.textPrimary,
                              ),
                            ),
                            Text(
                              '${regimes.length} ${regimes.length == 1 ? 'contract' : 'contracts'} · ${t.updatedLabel}',
                              style: const TextStyle(
                                fontSize: 11,
                                color: CobaltColors.textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                      OutlinedButton(
                        onPressed: () => showCobaltToast(
                          context,
                          'Use the file picker to replace your template',
                          dotColor: CobaltColors.textMuted,
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 6,
                          ),
                          minimumSize: Size.zero,
                          side: const BorderSide(color: CobaltColors.hairline),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(CobaltRadii.sm),
                          ),
                        ),
                        child: const Text(
                          'Replace',
                          style: TextStyle(
                            fontSize: 11,
                            color: CobaltColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Divider(height: 1, color: CobaltColors.hairlineSubtle),
                ),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Signature',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: CobaltColors.textPrimary,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Used on generated contracts',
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
                    const SizedBox(width: 8),
                    OutlinedButton(
                      onPressed: () => showCobaltToast(
                        context,
                        'Use the file picker to replace your signature',
                        dotColor: CobaltColors.textMuted,
                      ),
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        minimumSize: Size.zero,
                        side: const BorderSide(color: CobaltColors.hairline),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(CobaltRadii.sm),
                        ),
                      ),
                      child: const Text(
                        'Replace',
                        style: TextStyle(
                          fontSize: 11,
                          color: CobaltColors.textSecondary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SignaturePreview(pngBytes: _signatureBytes, height: 60),
              ],
            ),
          ),
        ],
      ],
    );
  }
}

class _ContractCard extends StatelessWidget {
  final ContractRegime regime;
  final String profileName;
  final String issuePlace;
  final String templateName;
  final String status;

  const _ContractCard({
    required this.regime,
    required this.profileName,
    required this.issuePlace,
    required this.templateName,
    required this.status,
  });

  @override
  Widget build(BuildContext context) {
    final badgeBg = status == 'active'
        ? CobaltColors.office.withValues(alpha: 0.15)
        : (status == 'upcoming'
            ? CobaltColors.planned.withValues(alpha: 0.15)
            : CobaltColors.elevated.withValues(alpha: 0.8));
    final badgeFg = status == 'active'
        ? CobaltColors.officeSoft
        : (status == 'upcoming'
            ? CobaltColors.plannedSoft
            : CobaltColors.textMuted);

    return CobaltCard(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          regime.label ?? regime.id,
                          style: CobaltText.mono(
                            size: 12,
                            weight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            CobaltFormat.formatEffectiveDate(
                              regime.effectiveFrom,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 11,
                              color: CobaltColors.textMuted,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '${regime.monthlyHours.round()}h/mo · ${regime.hourlyRatePln.round()} PLN/h · $issuePlace',
                      style: CobaltText.mono(
                        size: 12,
                        color: CobaltColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(CobaltRadii.pill),
                ),
                child: Text(
                  status,
                  style: CobaltText.mono(
                    size: 11,
                    weight: FontWeight.w600,
                    color: badgeFg,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.only(top: 8),
            decoration: const BoxDecoration(
              border: Border(top: BorderSide(color: CobaltColors.hairlineSubtle)),
            ),
            child: Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                Text.rich(
                  TextSpan(
                    text: 'Profile: ',
                    style: const TextStyle(
                      fontSize: 11,
                      color: CobaltColors.textMuted,
                    ),
                    children: [
                      TextSpan(
                        text: profileName,
                        style: const TextStyle(color: CobaltColors.textSecondary),
                      ),
                    ],
                  ),
                ),
                Text.rich(
                  TextSpan(
                    text: 'Template: ',
                    style: const TextStyle(
                      fontSize: 11,
                      color: CobaltColors.textMuted,
                    ),
                    children: [
                      TextSpan(
                        text: templateName,
                        style: const TextStyle(color: CobaltColors.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
