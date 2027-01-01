import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/clock.dart';
import '../../../core/format/fmt.dart';
import '../data/attendance_models.dart';

/// Istirahat 2 sesi di Beranda: jendela & jatah, hitung mundur saat istirahat,
/// ringkasan setelah kembali, dan bank waktu bulan ini (istirahat tak dipakai).
class BreakCard extends ConsumerWidget {
  const BreakCard({super.key, required this.info, this.bankSeconds = 0});

  final BreakInfo info;
  final int bankSeconds;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.mx;
    final now = ref.watch(clockProvider).value ?? DateTime.now();
    final total = info.durationMinutes * 60;

    Widget body;
    if (info.onBreak && info.breakOutAt != null && info.returnBy != null) {
      final left = info.returnBy!.difference(now).inSeconds;
      final used = now.difference(info.breakOutAt!).inSeconds.clamp(0, total);
      final over = left < 0;
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Text(
                  over ? 'Lewat ${Fmt.hmLong(-left)}' : Fmt.clock(left),
                  style: context.text.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: over ? c.alert : c.ink,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              Text(
                'kembali ${Fmt.timeOf(info.returnBy!)}',
                style: context.text.labelLarge?.copyWith(color: c.inkMuted),
              ),
            ],
          ),
          const SizedBox(height: Sp.sm),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: total == 0 ? 0 : used / total,
              minHeight: 8,
              backgroundColor: c.line,
              color: over ? c.alert : (left <= 300 ? c.pending : c.primary),
              semanticsLabel: 'Istirahat terpakai',
            ),
          ),
          const SizedBox(height: Sp.sm),
          Text(
            over
                ? 'Jatah ${info.durationMinutes} menit habis. Kelebihan istirahat memotong jam kerja per detik.'
                : 'Mulai ${Fmt.timeOf(info.breakOutAt!)}. Check-in sesi 2 di Labkesda sebelum waktunya habis.',
            style: context.text.bodySmall?.copyWith(
              color: over ? c.alert : c.inkMuted,
            ),
          ),
        ],
      );
    } else if (info.done && info.breakOutAt != null && info.breakInAt != null) {
      final taken = info.breakInAt!.difference(info.breakOutAt!).inSeconds;
      final over = taken - total;
      final spare = total - taken;
      body = Text(
        'Istirahat ${Fmt.timeOf(info.breakOutAt!)}–${Fmt.timeOf(info.breakInAt!)} '
        '(${Fmt.hmLong(taken)}).'
        '${over > 0
            ? ' Lebih ${Fmt.hmLong(over)} dari jatah.'
            : spare >= 60
            ? ' Sisa ${Fmt.hmLong(spare)} masuk bank waktu.'
            : ''}',
        style: context.text.bodyMedium?.copyWith(
          color: over > 0 ? c.alert : c.ink,
        ),
      );
    } else if (info.state == 'not_returned') {
      body = Text(
        'Tidak check-in kembali setelah istirahat. Pulang dicatat di jam mulai istirahat.',
        style: context.text.bodyMedium?.copyWith(color: c.alert),
      );
    } else {
      body = Text(
        'Jatah ${info.durationMinutes} menit di jendela ${info.windowStart}–${info.windowEnd}'
        '${info.suggestedStart != null ? ', disarankan mulai ${info.suggestedStart}' : ''}. '
        'Tidak istirahat? Sisanya masuk bank waktu.',
        style: context.text.bodyMedium?.copyWith(color: c.inkMuted),
      );
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(Sp.md),
      decoration: BoxDecoration(
        color: c.canvas,
        borderRadius: BorderRadius.circular(Radii.control),
        border: Border.all(color: c.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.free_breakfast_rounded, size: 18, color: c.primary),
              const SizedBox(width: Sp.xs),
              Expanded(
                child: Text(
                  info.onBreak ? 'Sedang istirahat' : 'Istirahat',
                  style: context.text.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (bankSeconds > 0)
                Semantics(
                  label: 'Bank waktu bulan ini ${Fmt.hmLong(bankSeconds)}',
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: Sp.sm,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: c.primaryContainer,
                      borderRadius: BorderRadius.circular(99),
                    ),
                    child: Text(
                      'Bank waktu ${Fmt.hm(bankSeconds)}',
                      style: context.text.labelSmall?.copyWith(
                        color: c.primary,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: Sp.sm),
          body,
        ],
      ),
    );
  }
}
