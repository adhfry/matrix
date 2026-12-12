import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/format/fmt.dart';
import '../../../core/widgets/finance.dart';
import '../data/stock_repository.dart';

/// QR yang terbaca milik aset: tampilkan identitasnya, lalu catat perawatan.
/// Mengembalikan data aset terbaru, atau null bila ditutup tanpa mencatat.
Future<AssetInfo?> showAssetSheet(
  BuildContext context, {
  required AssetInfo asset,
}) => showModalBottomSheet<AssetInfo>(
  context: context,
  isScrollControlled: true,
  builder: (_) => AssetSheet(asset: asset),
);

class AssetSheet extends ConsumerStatefulWidget {
  const AssetSheet({super.key, required this.asset});
  final AssetInfo asset;

  @override
  ConsumerState<AssetSheet> createState() => _AssetSheetState();
}

class _AssetSheetState extends ConsumerState<AssetSheet> {
  final _description = TextEditingController();
  String _type = 'maintenance';
  DateTime _date = DateUtils.dateOnly(DateTime.now());
  bool _saving = false;
  String? _error;

  AssetInfo get a => widget.asset;

  @override
  void dispose() {
    _description.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(now.year - 1),
      lastDate: now,
    );
    if (d != null && mounted) setState(() => _date = d);
  }

  Future<void> _save() async {
    final text = _description.text.trim();
    if (text.isEmpty) {
      setState(() => _error = 'Tuliskan pekerjaan yang dilakukan.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final res = await ref
          .read(stockRepositoryProvider)
          .recordMaintenance(a.code, type: _type, date: _date, text: text);
      if (mounted) Navigator.of(context).pop(res);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.mx;
    final last = a.lastMaintenance;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Sp.xl, 0, Sp.xl, Sp.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconBadge(
                    Icons.build_outlined,
                    size: 48,
                    background: c.primaryContainer,
                    color: c.primary,
                  ),
                  const SizedBox(width: Sp.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          a.name,
                          style: context.text.titleMedium?.copyWith(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          '${a.code} · Aset · ${a.categoryLabel}',
                          style: context.text.bodySmall?.copyWith(
                            color: c.inkMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: Sp.lg),
              _Row('Lokasi', a.location),
              _Row('Status', a.statusLabel),
              if (a.serialNumber != null) _Row('No. seri', a.serialNumber!),
              _Row(
                'Terakhir dirawat',
                last == null
                    ? 'Belum ada catatan'
                    : [
                        Fmt.date(last.date),
                        last.typeLabel.toLowerCase(),
                        if (last.user != null) 'oleh ${last.user}',
                      ].join(', '),
              ),
              const SizedBox(height: Sp.lg),
              Text('Catat perawatan', style: context.text.labelLarge),
              const SizedBox(height: Sp.sm),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: 'maintenance', label: Text('Rutin')),
                    ButtonSegment(
                      value: 'calibration',
                      label: Text('Kalibrasi'),
                    ),
                    ButtonSegment(value: 'repair', label: Text('Perbaikan')),
                  ],
                  selected: {_type},
                  onSelectionChanged: (v) => setState(() => _type = v.first),
                ),
              ),
              const SizedBox(height: Sp.xs),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Dikerjakan ${Fmt.date(_date)}',
                      style: context.text.bodyMedium,
                    ),
                  ),
                  TextButton(
                    onPressed: _saving ? null : _pickDate,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(64, 48),
                    ),
                    child: const Text('Ubah tanggal'),
                  ),
                ],
              ),
              const SizedBox(height: Sp.xs),
              TextField(
                controller: _description,
                maxLength: 1000,
                minLines: 2,
                maxLines: 4,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Pekerjaan yang dilakukan',
                  hintText: 'Contoh: cuci filter dan cek freon',
                ),
              ),
              if (_error != null) ...[
                const SizedBox(height: Sp.sm),
                Text(
                  _error!,
                  style: context.text.bodyMedium?.copyWith(color: c.alert),
                ),
              ],
              const SizedBox(height: Sp.md),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _saving ? null : _save,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  child: _saving
                      ? const SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Simpan catatan'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value);
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: Sp.xs),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 124,
          child: Text(
            label,
            style: context.text.bodyMedium?.copyWith(
              color: context.mx.inkMuted,
            ),
          ),
        ),
        Expanded(child: Text(value, style: context.text.bodyMedium)),
      ],
    ),
  );
}
