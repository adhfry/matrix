import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/api/api_client.dart';
import '../../../core/format/fmt.dart';
import '../../../core/widgets/mx.dart';
import '../data/skp_journal_repository.dart';

/// Pekerjaan yang dirangkum sistem 14 hari terakhir, menunggu dibenarkan ke jurnal SKP.
/// Sama dengan Jurnal harian di web; lama pengerjaan memakai perkiraan dan bisa diubah di web.
class SkpJournalScreen extends ConsumerStatefulWidget {
  const SkpJournalScreen({super.key});

  @override
  ConsumerState<SkpJournalScreen> createState() => _SkpJournalScreenState();
}

class _SkpJournalScreenState extends ConsumerState<SkpJournalScreen> {
  bool _busy = false;

  Future<void> _run(Future<String> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final msg = await action();
      ref.invalidate(skpPendingProvider);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
    } on ApiException catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.message)));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _confirmAll(List<SkpDraft> open) async {
    final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text('Benarkan ${open.length} pekerjaan?'),
            content: const Text('Semua pekerjaan di daftar ini masuk jurnal SKP dengan lama pengerjaan perkiraan.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Benar semua')),
            ],
          ),
        ) ??
        false;
    if (ok) await _run(() => ref.read(skpJournalRepositoryProvider).confirm([for (final d in open) d.id]));
  }

  Future<void> _dismiss(SkpDraft d) async {
    final ok = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: const Text('Bukan pekerjaan Anda?'),
            content: Text('"${d.description}" tidak dimasukkan ke jurnal dan tidak diusulkan lagi.'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Batal')),
              FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Ya, bukan saya')),
            ],
          ),
        ) ??
        false;
    if (ok) await _run(() => ref.read(skpJournalRepositoryProvider).dismiss(d.id));
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(skpPendingProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Jurnal SKP')),
      body: async.when(
        loading: () => StateView.loading('Memuat pekerjaan…'),
        error: (e, _) => StateView.error(e, onRetry: () => ref.invalidate(skpPendingProvider)),
        data: (list) {
          if (list.isEmpty) {
            return StateView.empty(
              icon: Icons.task_alt_rounded,
              title: 'Tidak ada yang menunggu',
              message: 'Pekerjaan 14 hari terakhir sudah dibenarkan semua.',
            );
          }
          final open = list.where((d) => d.locked == null).toList();
          final days = <DateTime, List<SkpDraft>>{};
          for (final d in list) {
            days.putIfAbsent(DateTime(d.date.year, d.date.month, d.date.day), () => []).add(d);
          }
          return RefreshIndicator(
            onRefresh: () async => ref.invalidate(skpPendingProvider),
            child: ListView(
              padding: const EdgeInsets.only(bottom: Sp.xxl),
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(Sp.gutter, Sp.md, Sp.gutter, Sp.sm),
                  child: Text(
                    'Dirangkum dari pekerjaan Anda yang tercatat di SiLAKES. Periksa angkanya, lalu benarkan agar masuk jurnal SKP.',
                    style: context.text.bodySmall?.copyWith(color: context.mx.inkMuted),
                  ),
                ),
                if (open.length > 1)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: Sp.gutter),
                    child: FilledButton.icon(
                      onPressed: _busy ? null : () => _confirmAll(open),
                      icon: const Icon(Icons.done_all_rounded),
                      label: Text('Benar semua (${open.length})'),
                    ),
                  ),
                for (final e in days.entries) ...[
                  SectionTitle(Fmt.dayLong(e.key)),
                  for (final d in e.value) _DraftTile(
                    draft: d,
                    busy: _busy,
                    onConfirm: () => _run(() => ref.read(skpJournalRepositoryProvider).confirm([d.id])),
                    onDismiss: () => _dismiss(d),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}

class _DraftTile extends StatelessWidget {
  const _DraftTile({required this.draft, required this.busy, required this.onConfirm, required this.onDismiss});

  final SkpDraft draft;
  final bool busy;
  final VoidCallback onConfirm;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final d = draft;
    final muted = context.text.bodySmall?.copyWith(color: context.mx.inkMuted);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: Sp.gutter, vertical: Sp.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('${d.description}, ${Fmt.number(d.volume)} ${d.unit.toLowerCase()}', style: context.text.bodyMedium),
          if (d.booked != null) Text('Bertambah dari ${Fmt.number(d.booked!)} yang sudah Anda benarkan', style: muted),
          Text(d.rhk == null ? 'Tugas tambahan, di luar RHK jabatan' : 'RHK: ${d.rhk}', style: muted, maxLines: 2, overflow: TextOverflow.ellipsis),
          if (d.rhk != null && !d.countsTarget) Text('Tercatat, tetapi tidak menambah angka target', style: muted),
          Text('Lama perkiraan ${d.duration} menit', style: muted),
          if (d.locked != null)
            Padding(
              padding: const EdgeInsets.only(top: Sp.xs),
              child: Text(d.locked!, style: muted?.copyWith(color: context.mx.pending)),
            )
          else
            Wrap(
              spacing: Sp.sm,
              children: [
                OutlinedButton(onPressed: busy ? null : onConfirm, child: const Text('Benar')),
                TextButton(onPressed: busy ? null : onDismiss, child: const Text('Bukan saya')),
              ],
            ),
        ],
      ),
    );
  }
}
