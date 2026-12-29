import 'dart:ui' show FontFeature;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../core/api/api_failure.dart';
import '../../../core/theme/tokens.dart';
import '../../../shared/widgets/app_button.dart';
import '../../../shared/widgets/app_card.dart';
import '../../../shared/widgets/app_filter_chip.dart';
import '../../../shared/widgets/app_top_bar.dart';
import '../data/punch_fix_api.dart';
import '../data/punch_fix_models.dart';
import 'punch_fix_editor_screen.dart' show FixEditorArgs, pickerTheme;

/// The attendance fix requests the person may see: their own and, for a
/// manager or admin, their team's, with Approve and Reject on a waiting one.
final punchFixListProvider = FutureProvider.autoDispose
    .family<({List<FixRequest> rows, int count}), String>(
      (ref, status) => ref
          .watch(punchFixApiProvider)
          .requests(status: status.isEmpty ? null : status),
    );

class PunchFixRequestsScreen extends ConsumerStatefulWidget {
  const PunchFixRequestsScreen({super.key});

  @override
  ConsumerState<PunchFixRequestsScreen> createState() => _ListState();
}

class _ListState extends ConsumerState<PunchFixRequestsScreen> {
  String _status = '';

  static const _filters = [
    ('', 'All'),
    ('requested', 'Requested'),
    ('approved', 'Approved'),
    ('rejected', 'Rejected'),
    ('cancelled', 'Cancelled'),
  ];

  Future<void> _open(FixRequest fix) async {
    await context.push('/time/fix', extra: FixEditorArgs(requestId: fix.id));
    ref.invalidate(punchFixListProvider);
  }

  void _say(String text) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _approve(FixRequest fix) async {
    try {
      await ref.read(punchFixApiProvider).answer(fix.id, 'approve');
      _say('The Request Was Approved');
    } on ApiFailure catch (failure) {
      _say(failure.message);
    }
    ref.invalidate(punchFixListProvider);
  }

  Future<void> _reject(FixRequest fix) async {
    final controller = TextEditingController();
    final note = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Reject This Request'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Tell The Employee Why It Is Rejected',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (controller.text.trim().isEmpty) return;
              Navigator.pop(context, controller.text.trim());
            },
            child: const Text('Reject'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (note == null) return;
    try {
      await ref.read(punchFixApiProvider).answer(fix.id, 'reject', note: note);
      _say('The Request Was Rejected');
    } on ApiFailure catch (failure) {
      _say(failure.message);
    }
    ref.invalidate(punchFixListProvider);
  }

  Future<void> _multiple() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: now.subtract(const Duration(days: 366)),
      lastDate: now,
      helpText: 'Request For Multiple Dates',
      builder: pickerTheme,
    );
    if (range == null || !mounted) return;
    await context.push(
      '/time/fix',
      extra: FixEditorArgs(from: range.start, till: range.end),
    );
    ref.invalidate(punchFixListProvider);
  }

  @override
  Widget build(BuildContext context) {
    final list = ref.watch(punchFixListProvider(_status));
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Column(
        children: [
          AppTopBar(
            title: 'Fix Requests',
            onBack: () => context.pop(),
            trailing: PopupMenuButton<String>(
              color: AppColors.surface,
              surfaceTintColor: Colors.transparent,
              shadowColor: const Color(0x33000000),
              elevation: 8,
              offset: const Offset(0, 44),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: AppColors.line),
              ),
              icon: const Icon(Icons.more_vert_rounded, color: AppColors.ink),
              onSelected: (value) async {
                if (value == 'multiple') {
                  await _multiple();
                } else {
                  await context.push(
                    '/time/fix',
                    extra: FixEditorArgs(date: DateTime.now()),
                  );
                  ref.invalidate(punchFixListProvider);
                }
              },
              itemBuilder: (_) => [
                _menuItem('multiple', Icons.date_range_rounded, 'Request For Multiple Dates'),
                const PopupMenuDivider(height: 1),
                _menuItem('one', Icons.today_rounded, 'Request For A Day'),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppSpace.screen,
              AppSpace.x12,
              AppSpace.screen,
              AppSpace.x4,
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (value, label) in _filters) ...[
                    AppFilterChip(
                      label: label,
                      selected: _status == value,
                      onTap: () => setState(() => _status = value),
                    ),
                    const SizedBox(width: AppSpace.x8),
                  ],
                ],
              ),
            ),
          ),
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async => ref.refresh(punchFixListProvider(_status).future),
              child: list.when(
                loading: () => ListView(
                  children: const [
                    Padding(
                      padding: EdgeInsets.all(AppSpace.screen),
                      child: AppCard.skeleton(height: 120),
                    ),
                  ],
                ),
                error: (error, _) => ListView(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(AppSpace.x20),
                      child: Text(
                        error is ApiFailure ? error.message : 'Could not load.',
                      ),
                    ),
                  ],
                ),
                data: (data) => data.rows.isEmpty
                    ? ListView(
                        children: const [
                          Padding(
                            padding: EdgeInsets.all(AppSpace.x28),
                            child: Center(child: Text('No Fix Requests')),
                          ),
                        ],
                      )
                    : ListView(
                        padding: const EdgeInsets.fromLTRB(
                          AppSpace.screen,
                          AppSpace.x8,
                          AppSpace.screen,
                          AppSpace.scrollBottom,
                        ),
                        children: [
                          for (final fix in data.rows)
                            _FixCard(
                              fix: fix,
                              onTap: () => _open(fix),
                              onApprove: fix.canReview && fix.figures.conflicts == 0
                                  ? () => _approve(fix)
                                  : null,
                              onReject: fix.canReview ? () => _reject(fix) : null,
                            ),
                        ],
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

Color _statusColor(String status) => switch (status) {
  'approved' => AppColors.success,
  'rejected' => AppColors.danger,
  'cancelled' => AppColors.ink4,
  _ => AppColors.warning,
};

class _FixCard extends StatelessWidget {
  const _FixCard({
    required this.fix,
    required this.onTap,
    this.onApprove,
    this.onReject,
  });

  final FixRequest fix;
  final VoidCallback onTap;
  final VoidCallback? onApprove;
  final VoidCallback? onReject;

  Widget _stat(String label, String value, {Color? color}) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        decoration: BoxDecoration(
          color: AppColors.bg2,
          borderRadius: BorderRadius.circular(12),
        ),
        child: Column(
          children: [
            Text(
              label,
              style: const TextStyle(fontSize: 10.5, color: AppColors.ink3),
            ),
            const SizedBox(height: 3),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                value,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  fontFeatures: const [FontFeature.tabularFigures()],
                  color: color ?? AppColors.ink,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final f = fix.figures;
    final tone = _statusColor(fix.status);
    final initial = fix.employee.name.isEmpty
        ? '?'
        : fix.employee.name.trim()[0].toUpperCase();
    String hm(String? v) => v == null ? '-' : v.substring(0, v.length >= 5 ? 5 : v.length);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpace.x10),
      child: AppCard(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  alignment: Alignment.center,
                  decoration: const BoxDecoration(
                    color: AppColors.brandTint,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    initial,
                    style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      color: AppColors.brandTintInk,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        fix.employee.name,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 14.5,
                        ),
                      ),
                      const SizedBox(height: 1),
                      Row(
                        children: [
                          const Icon(
                            Icons.event_rounded,
                            size: 13,
                            color: AppColors.ink4,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            DateFormat('EEE, d MMM yyyy').format(fix.day),
                            style: const TextStyle(
                              color: AppColors.ink3,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: tone.withValues(alpha: .12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    fix.status[0].toUpperCase() + fix.status.substring(1),
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: tone,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppSpace.x10),
            Row(
              children: [
                _stat('In', hm(f.firstIn)),
                const SizedBox(width: 6),
                _stat('Out', hm(f.lastOut)),
                const SizedBox(width: 6),
                _stat('Worked', hm(f.worked), color: AppColors.success),
                const SizedBox(width: 6),
                _stat('Pending', hm(f.pending)),
              ],
            ),
            if (fix.reason.isNotEmpty) ...[
              const SizedBox(height: AppSpace.x10),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.chat_bubble_outline_rounded,
                    size: 15,
                    color: AppColors.ink4,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      fix.reason,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.ink2,
                        fontSize: 12.5,
                        height: 1.3,
                      ),
                    ),
                  ),
                ],
              ),
            ],
            if (fix.waiting && fix.canReview) ...[
              const SizedBox(height: AppSpace.x12),
              const Divider(height: 1, color: AppColors.line2),
              const SizedBox(height: AppSpace.x10),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  AppButton(
                    label: 'Reject',
                    tone: AppButtonTone.outlinedDanger,
                    compact: true,
                    expand: false,
                    onPressed: onReject,
                  ),
                  const SizedBox(width: AppSpace.x8),
                  Tooltip(
                    message: onApprove == null
                        ? 'The Punches Conflict, Open It To Correct Them'
                        : '',
                    child: AppButton(
                      label: 'Approve',
                      compact: true,
                      expand: false,
                      onPressed: onApprove,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

PopupMenuItem<String> _menuItem(String value, IconData icon, String label) {
  return PopupMenuItem<String>(
    value: value,
    height: 48,
    child: Row(
      children: [
        Icon(icon, size: 20, color: AppColors.brandStrong),
        const SizedBox(width: 12),
        Text(
          label,
          style: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w600,
            color: AppColors.ink,
          ),
        ),
      ],
    ),
  );
}
