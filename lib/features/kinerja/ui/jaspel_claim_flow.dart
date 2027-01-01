import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/api/api_client.dart';
import '../../../core/format/fmt.dart';
import '../../../core/widgets/finance.dart';
import '../../../core/widgets/mx.dart';
import '../../../core/widgets/signature_pad.dart';
import '../../auth/ui/auth_scaffold.dart';
import '../data/kinerja_repository.dart';

/// Klaim jaspel (2027): lembar Syarat dan Ketentuan (gulir, centang di akhir)
/// -> Selanjutnya -> layar tanda tangan persetujuan pencairan. Mengembalikan
/// pesan server bila klaim terkirim, null bila dibatalkan.
Future<String?> startJaspelClaim(
  BuildContext context,
  WidgetRef ref, {
  required int payrollId,
  required DateTime month,
  required double amount,
}) async {
  final repo = ref.read(kinerjaRepositoryProvider);
  ({String title, List<String> items, String version}) terms;
  try {
    terms = await repo.claimTerms();
  } on ApiException catch (e) {
    if (context.mounted) showMxSnack(context, e.message, tone: Tone.alert);
    return null;
  }
  if (!context.mounted) return null;

  final agreed = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _TermsSheet(
      title: terms.title,
      items: terms.items,
      month: month,
      amount: amount,
    ),
  );
  if (agreed != true || !context.mounted) return null;

  return Navigator.of(context).push<String>(
    MaterialPageRoute(
      builder: (_) => JaspelClaimSignScreen(
        payrollId: payrollId,
        month: month,
        amount: amount,
        termsVersion: terms.version,
      ),
    ),
  );
}

class _TermsSheet extends StatefulWidget {
  const _TermsSheet({
    required this.title,
    required this.items,
    required this.month,
    required this.amount,
  });

  final String title;
  final List<String> items;
  final DateTime month;
  final double amount;

  @override
  State<_TermsSheet> createState() => _TermsSheetState();
}

class _TermsSheetState extends State<_TermsSheet> {
  bool _agree = false;

  @override
  Widget build(BuildContext context) {
    final c = context.mx;
    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.86,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      builder: (ctx, scroll) => Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(Sp.xl, 0, Sp.xl, Sp.md),
            child: Row(
              children: [
                IconBadge(
                  Icons.fact_check_outlined,
                  size: 44,
                  background: c.primaryContainer,
                  color: c.primary,
                ),
                const SizedBox(width: Sp.md),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.title, style: context.text.titleMedium),
                      Text(
                        'Jaspel ${Fmt.monthYear(widget.month)} · ${Fmt.rupiah(widget.amount)}',
                        style: context.text.bodySmall?.copyWith(
                          color: c.inkMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: c.line),
          Expanded(
            child: ListView(
              controller: scroll,
              padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.lg, Sp.xl, Sp.lg),
              children: [
                for (var i = 0; i < widget.items.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Sp.md),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 26,
                          child: Text(
                            '${i + 1}.',
                            style: context.text.bodyMedium?.copyWith(
                              fontWeight: FontWeight.w700,
                              color: c.primary,
                            ),
                          ),
                        ),
                        Expanded(
                          child: Text(
                            widget.items[i],
                            style: context.text.bodyMedium?.copyWith(
                              height: 1.45,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                const SizedBox(height: Sp.sm),
                // Centang persetujuan ada di akhir: terbaca setelah semua poin.
                Material(
                  color: _agree ? c.primaryContainer : c.canvas,
                  borderRadius: BorderRadius.circular(Radii.control),
                  child: CheckboxListTile(
                    value: _agree,
                    onChanged: (v) => setState(() => _agree = v ?? false),
                    controlAffinity: ListTileControlAffinity.leading,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(Radii.control),
                      side: BorderSide(color: _agree ? c.primary : c.line),
                    ),
                    title: Text(
                      'Saya sudah membaca dan menyetujui Syarat dan Ketentuan Klaim Jaspel.',
                      style: context.text.bodyMedium,
                    ),
                  ),
                ),
              ],
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(Sp.xl, Sp.sm, Sp.xl, Sp.md),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _agree ? () => Navigator.pop(context, true) : null,
                  child: Text(
                    _agree ? 'Selanjutnya' : 'Centang persetujuan di akhir',
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Tanda tangan persetujuan pencairan; dipakai sebagai tanda tangan penerima di slip.
class JaspelClaimSignScreen extends ConsumerStatefulWidget {
  const JaspelClaimSignScreen({
    super.key,
    required this.payrollId,
    required this.month,
    required this.amount,
    required this.termsVersion,
  });

  final int payrollId;
  final DateTime month;
  final double amount;
  final String termsVersion;

  @override
  ConsumerState<JaspelClaimSignScreen> createState() =>
      _JaspelClaimSignScreenState();
}

class _JaspelClaimSignScreenState extends ConsumerState<JaspelClaimSignScreen> {
  final _pad = SignatureController();
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _pad.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _pad.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final msg = await ref
          .read(kinerjaRepositoryProvider)
          .claim(
            widget.payrollId,
            signature: await _pad.toPng(),
            termsVersion: widget.termsVersion,
          );
      if (mounted) Navigator.of(context).pop(msg);
    } on ApiException catch (e) {
      setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.mx;
    return Scaffold(
      appBar: AppBar(title: const Text('Tanda tangan pencairan')),
      // Tidak bergulir: menggeser di kanvas tidak boleh menggulir halaman.
      body: Padding(
        padding: const EdgeInsets.fromLTRB(Sp.gutter, 0, Sp.gutter, Sp.xl),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MxCard(
              child: Row(
                children: [
                  IconBadge(
                    Icons.payments_outlined,
                    background: c.primaryContainer,
                    color: c.primary,
                  ),
                  const SizedBox(width: Sp.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Jaspel ${Fmt.monthYear(widget.month)}',
                          style: context.text.labelMedium?.copyWith(
                            color: c.inkMuted,
                          ),
                        ),
                        Text(
                          Fmt.rupiah(widget.amount),
                          style: context.text.titleLarge,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: Sp.lg),
            Text(
              'Dengan tanda tangan ini, Anda menyetujui pencairan jaspel ke rekening Anda. Tanda tangan dipakai sebagai tanda tangan penerima di slip jaspel.',
              style: context.text.bodyMedium?.copyWith(color: c.inkMuted),
            ),
            const SizedBox(height: Sp.lg),
            SignaturePad(controller: _pad),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                onPressed: _pad.isEmpty ? null : _pad.clear,
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Ulangi'),
              ),
            ),
            if (_error != null) ...[
              const SizedBox(height: Sp.sm),
              InlineError(_error!),
            ],
            const Spacer(),
            BusyButton(
              label: 'Setujui & kirim klaim',
              busyLabel: 'Mengirim klaim…',
              busy: _busy,
              onPressed: _pad.isEmpty ? null : _send,
            ),
          ],
        ),
      ),
    );
  }
}
