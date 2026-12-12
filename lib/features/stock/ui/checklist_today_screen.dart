import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/format/fmt.dart';
import '../../../core/widgets/mx.dart';
import '../data/stock_repository.dart';
import 'checklist_sheet.dart';

/// Checklist fasilitas hari ini untuk semua pegawai: mana yang belum, mana
/// yang sudah dikerjakan dan oleh siapa. Ketuk satu fasilitas untuk mengisi.
class ChecklistTodayScreen extends ConsumerWidget {
  const ChecklistTodayScreen({super.key});

  Future<void> _open(BuildContext context, WidgetRef ref, AssetInfo a) async {
    final message = await showChecklistSheet(context, asset: a);
    ref.invalidate(checklistTodayProvider);
    if (message != null && context.mounted) {
      showMxSnack(context, message, tone: Tone.ok);
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(checklistTodayProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Checklist hari ini')),
      body: async.when(
        loading: () => StateView.loading('Memuat checklist…'),
        error: (e, _) => StateView.error(
          e,
          onRetry: () => ref.invalidate(checklistTodayProvider),
        ),
        data: (t) => t.facilities.isEmpty
            ? StateView.empty(
                icon: Icons.checklist_rounded,
                title: 'Belum ada fasilitas dengan checklist harian',
                message:
                    'Fasilitas akan tampil di sini setelah diberi checklist harian di SiLAKES.',
              )
            : RefreshIndicator(
                onRefresh: () async => ref.invalidate(checklistTodayProvider),
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    Sp.gutter,
                    Sp.sm,
                    Sp.gutter,
                    Sp.xxl,
                  ),
                  children: [
                    _Summary(today: t),
                    if (t.issues.isNotEmpty) ...[
                      const SizedBox(height: Sp.lg),
                      const SectionTitle(
                        'Perlu tindak lanjut',
                        subtitle: 'Temuan yang belum dinyatakan selesai.',
                      ),
                      for (final a in t.issues)
                        _IssueRow(
                          asset: a,
                          onTap: () => _open(context, ref, a),
                        ),
                    ],
                    const SizedBox(height: Sp.lg),
                    const SectionTitle('Fasilitas'),
                    for (final a in t.facilities)
                      if (a.checklist != null)
                        _Row(asset: a, onTap: () => _open(context, ref, a)),
                  ],
                ),
              ),
      ),
    );
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.today});
  final ChecklistToday today;

  @override
  Widget build(BuildContext context) {
    final c = context.mx;
    final t = today;
    final lines = [
      if (t.pending > 0) '${t.pending} belum dikerjakan',
      if (t.waiting > 0) '${t.waiting} dibuka nanti',
      if (t.pending == 0 && t.waiting == 0)
        'Semua checklist wajib sudah dikerjakan',
    ];
    return MxCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${t.done} dari ${t.due} sudah dikerjakan',
            style: context.text.titleMedium?.copyWith(
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: Sp.sm),
          MxProgress(
            value: t.due == 0 ? 1 : t.done / t.due,
            semanticLabel: 'Checklist wajib hari ini',
          ),
          const SizedBox(height: Sp.sm),
          Text(
            lines.join(', '),
            style: context.text.bodySmall?.copyWith(color: c.inkMuted),
          ),
        ],
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.asset, required this.onTap});
  final AssetInfo asset;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.mx;
    final k = asset.checklist!;
    final tone = switch (k.status) {
      'done' => Tone.ok,
      'pending' => Tone.alert,
      _ => Tone.neutral,
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.sm),
      child: MxCard(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
        semanticLabel: '${asset.name}, ${k.statusText}',
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(asset.name, style: context.text.titleSmall),
                  Text(
                    asset.location == '-'
                        ? asset.code
                        : '${asset.code}, ${asset.location}',
                    style: context.text.bodySmall?.copyWith(color: c.inkMuted),
                  ),
                  const SizedBox(height: Sp.xs),
                  Text(
                    k.statusText,
                    style: context.text.labelMedium?.copyWith(
                      color: tone.fg(c),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: c.inkMuted),
          ],
        ),
      ),
    );
  }
}

class _IssueRow extends StatelessWidget {
  const _IssueRow({required this.asset, required this.onTap});
  final AssetInfo asset;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.mx;
    final issue = asset.checklist!.openIssue!;
    final found = issue.findings.isEmpty
        ? 'Ada temuan'
        : issue.findings.join(', ');
    final now = DateTime.now();
    final d = issue.date;
    final when = d.year == now.year && d.month == now.month && d.day == now.day
        ? 'hari ini'
        : Fmt.date(d);
    return Padding(
      padding: const EdgeInsets.only(bottom: Sp.sm),
      child: MxCard(
        onTap: onTap,
        padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
        semanticLabel: '${asset.name}, perlu tindak lanjut: $found',
        child: Row(
          children: [
            Icon(Icons.report_problem_outlined, color: c.pending),
            const SizedBox(width: Sp.md),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(asset.name, style: context.text.titleSmall),
                  Text(
                    found,
                    style: context.text.bodySmall?.copyWith(color: c.inkMuted),
                  ),
                  Text(
                    'Dicatat ${issue.user}, $when pukul ${issue.time}',
                    style: context.text.bodySmall?.copyWith(color: c.inkMuted),
                  ),
                ],
              ),
            ),
            Icon(Icons.chevron_right_rounded, color: c.inkMuted),
          ],
        ),
      ),
    );
  }
}
