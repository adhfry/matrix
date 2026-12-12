import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/format/fmt.dart';
import '../../../core/storage/secure_store.dart';
import '../../../core/widgets/mx.dart';
import '../data/stock_repository.dart';
import 'asset_sheet.dart';

/// QR fasilitas ber-checklist: isi pengecekan hari ini, atau tindak lanjuti temuan.
/// Mengembalikan kalimat konfirmasi, atau null bila ditutup tanpa menyimpan.
Future<String?> showChecklistSheet(
  BuildContext context, {
  required AssetInfo asset,
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => ChecklistSheet(asset: asset),
);

class ChecklistSheet extends ConsumerStatefulWidget {
  const ChecklistSheet({super.key, required this.asset});
  final AssetInfo asset;

  @override
  ConsumerState<ChecklistSheet> createState() => _ChecklistSheetState();
}

class _ChecklistSheetState extends ConsumerState<ChecklistSheet> {
  late AssetInfo _asset = widget.asset;
  late bool _followup = !_c.canCheck;
  final _answers = <String, String>{};
  final _minutes = TextEditingController();
  final _notes = TextEditingController();
  bool _resolved = true;
  File? _photo;
  bool _saving = false;
  String? _error;

  /// Pemanasan genset: waktu mulai disimpan di HP, jadi hitungan tetap benar
  /// walau layar mati atau aplikasi ditutup selama 10-15 menit itu.
  DateTime? _startedAt;
  Timer? _tick;

  ChecklistInfo get _c => _asset.checklist!;

  /// Temuan lama didahulukan; bila tidak ada, catatan ditambahkan ke checklist hari ini.
  ChecklistLogInfo? get _target => _c.openIssue ?? _c.done;

  @override
  void initState() {
    super.initState();
    if (_c.items.any((i) => i.isDuration)) _restoreTimer();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _minutes.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _restoreTimer() async {
    final at = await ref.read(secureStoreProvider).checklistStart(_asset.code);
    // Hitungan yang tertinggal dari hari lain diabaikan.
    if (at == null ||
        DateTime.now().difference(at) > const Duration(hours: 4) ||
        !mounted) {
      return;
    }
    _run(at);
  }

  void _run(DateTime at) {
    _tick?.cancel();
    _tick = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    setState(() => _startedAt = at);
  }

  void _toggleTimer() {
    final store = ref.read(secureStoreProvider);
    final started = _startedAt;
    if (started == null) {
      final now = DateTime.now();
      store.setChecklistStart(_asset.code, now);
      _run(now);
      return;
    }
    _tick?.cancel();
    store.setChecklistStart(_asset.code, null);
    setState(() {
      _minutes.text = '${DateTime.now().difference(started).inMinutes}';
      _startedAt = null;
    });
  }

  Future<void> _takePhoto() async {
    try {
      final x = await ImagePicker().pickImage(
        source: ImageSource.camera,
        maxWidth: 1280,
        maxHeight: 1280,
        imageQuality: 75,
      );
      if (x != null && mounted) setState(() => _photo = File(x.path));
    } on PlatformException {
      if (mounted) {
        setState(
          () =>
              _error = 'Kamera tidak bisa dibuka. Periksa izin kamera MATRIX.',
        );
      }
    }
  }

  String? _problem() {
    if (_followup) {
      return _notes.text.trim().isEmpty
          ? 'Tuliskan tindakan yang dilakukan.'
          : null;
    }
    if (_startedAt != null) {
      return 'Hentikan dulu hitungan waktu pemanasan.';
    }
    for (final item in _c.items) {
      if (item.isDuration && int.tryParse(_minutes.text.trim()) == null) {
        return 'Isi lama pemanasan dalam menit (0 bila tidak menyala).';
      }
      if (!item.isDuration && !_answers.containsKey(item.key)) {
        return 'Pilih kondisi untuk: ${item.label}.';
      }
    }
    return null;
  }

  Future<void> _save() async {
    final problem = _problem();
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final repo = ref.read(stockRepositoryProvider);
    try {
      final res = _followup
          ? await repo.sendFollowup(
              _target!.id,
              notes: _notes.text.trim(),
              resolved: _target!.unresolved && _resolved,
              photo: _photo,
            )
          : await repo.submitChecklist(
              _asset.code,
              answers: {
                ..._answers,
                for (final i in _c.items)
                  if (i.isDuration) i.key: _minutes.text.trim(),
              },
              notes: _notes.text.trim(),
              photo: _photo,
            );
      if (!mounted) return;
      final issue = res.asset.checklist?.openIssue;
      if (_followup || issue == null) {
        Navigator.of(context).pop(res.message);
        return;
      }
      // Ada temuan: tawarkan tindak lanjut saat itu juga. Boleh ditutup untuk petugas berikutnya.
      setState(() {
        _asset = res.asset;
        _followup = true;
        _saving = false;
        _photo = null;
        _notes.clear();
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '$e';
        });
      }
    }
  }

  Future<void> _maintenance() async {
    final res = await showAssetSheet(context, asset: _asset);
    if (res != null && mounted) {
      Navigator.of(context).pop('Perawatan ${res.code} tercatat.');
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.mx;
    final target = _target;
    final tone = switch (_c.status) {
      'done' => Tone.ok,
      'pending' => Tone.alert,
      _ => Tone.neutral,
    };
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(Sp.xl, 0, Sp.xl, Sp.lg),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                _asset.name,
                style: context.text.titleLarge?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
              Text(
                '${_asset.code}, ${_asset.location}',
                style: context.text.bodyMedium?.copyWith(color: c.inkMuted),
              ),
              const SizedBox(height: Sp.md),
              Container(
                padding: const EdgeInsets.all(Sp.md),
                decoration: BoxDecoration(
                  color: tone.bg(c),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _c.statusText,
                  style: context.text.titleSmall?.copyWith(color: tone.fg(c)),
                ),
              ),
              const SizedBox(height: Sp.sm),
              Text(
                'Jadwal wajib: ${_c.scheduleText}',
                style: context.text.bodySmall?.copyWith(color: c.inkMuted),
              ),
              const SizedBox(height: Sp.lg),
              if (_c.canCheck && target != null) ...[
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, label: Text('Checklist')),
                    ButtonSegment(value: true, label: Text('Tindak lanjut')),
                  ],
                  selected: {_followup},
                  onSelectionChanged: _saving
                      ? null
                      : (v) => setState(() {
                          _followup = v.first;
                          _error = null;
                        }),
                ),
                const SizedBox(height: Sp.lg),
              ],
              if (_followup && target != null)
                ..._followupFields(target)
              else if (!_followup)
                for (final item in _c.items) ..._itemField(item),
              if (!_followup || target != null) ..._commonFields(),
              const SizedBox(height: Sp.xs),
              TextButton(
                onPressed: _saving ? null : _maintenance,
                style: TextButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
                child: const Text('Catat servis atau perbaikan'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _followupFields(ChecklistLogInfo log) {
    final c = context.mx;
    return [
      Text(
        log.unresolved ? _c.followupTitle : 'Tambah catatan tindak lanjut',
        style: context.text.titleMedium,
      ),
      const SizedBox(height: Sp.xs),
      if (log.unresolved) ...[
        for (final a in log.findings)
          Text(a, style: context.text.bodyMedium?.copyWith(color: c.pending)),
        if (log.notes != null)
          Text('Catatan: ${log.notes}', style: context.text.bodyMedium),
        Text(
          'Dilaporkan ${log.user}, ${Fmt.date(log.date)}',
          style: context.text.bodySmall?.copyWith(color: c.inkMuted),
        ),
      ],
      const SizedBox(height: Sp.md),
    ];
  }

  List<Widget> _itemField(ChecklistItemInfo item) {
    if (item.isDuration) {
      final started = _startedAt;
      final s = started == null
          ? 0
          : DateTime.now().difference(started).inSeconds;
      return [
        Text(item.label, style: context.text.labelLarge),
        const SizedBox(height: Sp.sm),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _minutes,
                enabled: started == null,
                keyboardType: TextInputType.number,
                inputFormatters: [
                  FilteringTextInputFormatter.digitsOnly,
                  LengthLimitingTextInputFormatter(3),
                ],
                decoration: const InputDecoration(
                  hintText: '0',
                  suffixText: 'menit',
                ),
              ),
            ),
            const SizedBox(width: Sp.sm),
            FilledButton.tonalIcon(
              onPressed: _saving ? null : _toggleTimer,
              style: FilledButton.styleFrom(minimumSize: const Size(132, 52)),
              icon: const Icon(Icons.timer_outlined, size: 20),
              label: Text(
                started == null
                    ? 'Mulai hitung'
                    : 'Berhenti ${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}',
              ),
            ),
          ],
        ),
        const SizedBox(height: Sp.lg),
      ];
    }
    final value = _answers[item.key];
    return [
      Text(item.label, style: context.text.labelLarge),
      const SizedBox(height: Sp.sm),
      SegmentedButton<String>(
        showSelectedIcon: false,
        emptySelectionAllowed: true,
        style: SegmentedButton.styleFrom(
          minimumSize: const Size.fromHeight(48),
        ),
        segments: [
          for (final o in item.options)
            ButtonSegment(
              value: o.value,
              label: Text(o.label, textAlign: TextAlign.center),
            ),
        ],
        selected: {?value},
        onSelectionChanged: (v) => setState(() {
          v.isEmpty ? _answers.remove(item.key) : _answers[item.key] = v.first;
        }),
      ),
      const SizedBox(height: Sp.lg),
    ];
  }

  List<Widget> _commonFields() {
    final c = context.mx;
    final photo = _photo;
    return [
      TextField(
        controller: _notes,
        maxLength: 1000,
        minLines: 2,
        maxLines: 4,
        textCapitalization: TextCapitalization.sentences,
        decoration: InputDecoration(
          labelText: _followup
              ? 'Tindakan yang dilakukan'
              : 'Catatan (opsional)',
        ),
      ),
      if (_followup && (_target?.unresolved ?? false))
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _resolved,
          onChanged: (v) => setState(() => _resolved = v ?? false),
          title: const Text('Masalah sudah selesai ditangani'),
        ),
      const SizedBox(height: Sp.sm),
      if (photo == null)
        OutlinedButton.icon(
          onPressed: _saving ? null : _takePhoto,
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
          icon: const Icon(Icons.photo_camera_outlined, size: 20),
          label: const Text('Ambil foto bukti (opsional)'),
        )
      else
        Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: Image.file(
                photo,
                width: 72,
                height: 72,
                fit: BoxFit.cover,
              ),
            ),
            const SizedBox(width: Sp.md),
            const Expanded(child: Text('Foto bukti siap dikirim')),
            TextButton(
              onPressed: _saving ? null : () => setState(() => _photo = null),
              child: const Text('Hapus'),
            ),
          ],
        ),
      if (_error != null) ...[
        const SizedBox(height: Sp.sm),
        Semantics(
          liveRegion: true,
          child: Text(
            _error!,
            style: context.text.bodyMedium?.copyWith(color: c.alert),
          ),
        ),
      ],
      const SizedBox(height: Sp.md),
      FilledButton(
        onPressed: _saving ? null : _save,
        style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(52)),
        child: _saving
            ? const SizedBox.square(
                dimension: 20,
                child: CircularProgressIndicator(strokeWidth: 2),
              )
            : Text(_followup ? 'Simpan tindak lanjut' : 'Simpan checklist'),
      ),
    ];
  }
}
