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
import '../../auth/session.dart';
import '../data/stock_repository.dart';
import 'asset_sheet.dart';

/// QR aset beraksi: pilih aksi (bila lebih dari satu), isi, ikut mengerjakan
/// aksi bersama, atau tindak lanjuti temuan. Mengembalikan kalimat konfirmasi,
/// atau null bila ditutup tanpa menyimpan.
Future<String?> showChecklistSheet(
  BuildContext context, {
  required AssetInfo asset,
  int? actionId,
}) => showModalBottomSheet<String>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => ChecklistSheet(asset: asset, actionId: actionId),
);

class ChecklistSheet extends ConsumerStatefulWidget {
  const ChecklistSheet({super.key, required this.asset, this.actionId});
  final AssetInfo asset;
  final int? actionId;

  @override
  ConsumerState<ChecklistSheet> createState() => _ChecklistSheetState();
}

class _ChecklistSheetState extends ConsumerState<ChecklistSheet> {
  late AssetInfo _asset = widget.asset;
  late int? _actionId =
      widget.actionId ??
      (widget.asset.actions.length == 1 ? widget.asset.actions.first.id : null);
  bool _followup = false;
  final _answers = <String, String>{};
  List<PersonInfo> _co = [];
  final _minutes = TextEditingController();

  /// Lama pengerjaan nyata untuk jurnal SKP; terisi perkiraan bawaan aksi, boleh diubah.
  final _work = TextEditingController();
  final _notes = TextEditingController();
  bool _resolved = true;
  File? _photo;
  bool _saving = false;
  String? _error;

  /// Pemanasan genset: waktu mulai disimpan di HP, jadi hitungan tetap benar
  /// walau layar mati atau aplikasi ditutup selama 10-15 menit itu.
  DateTime? _startedAt;
  Timer? _tick;

  ChecklistInfo get _c => _asset.action(_actionId!)!;

  /// Temuan lama didahulukan; bila tidak ada, catatan ditambahkan ke hasil periode ini.
  ChecklistLogInfo? get _target => _c.openIssue ?? _c.done;

  String get _timerKey => '${_asset.code}:${_c.id}';

  @override
  void initState() {
    super.initState();
    if (_actionId != null) _choose(_actionId!);
  }

  void _choose(int id) {
    _tick?.cancel();
    setState(() {
      _actionId = id;
      _followup = !_c.canCheck;
      _answers.clear();
      _minutes.clear();
      _work.text = _c.durationMinutes?.toString() ?? '';
      _notes.clear();
      _co = [];
      _photo = null;
      _startedAt = null;
      _error = null;
    });
    if (_c.items.any((i) => i.isDuration)) _restoreTimer();
  }

  @override
  void dispose() {
    _tick?.cancel();
    _minutes.dispose();
    _work.dispose();
    _notes.dispose();
    super.dispose();
  }

  Future<void> _restoreTimer() async {
    final at = await ref.read(secureStoreProvider).checklistStart(_timerKey);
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
      store.setChecklistStart(_timerKey, now);
      _run(now);
      return;
    }
    _tick?.cancel();
    store.setChecklistStart(_timerKey, null);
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
    final work = _work.text.trim();
    final minutes = int.tryParse(work);
    if (work.isNotEmpty && (minutes == null || minutes < 1 || minutes > 1440)) {
      return 'Isi lama pengerjaan 1 sampai 1440 menit.';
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
              _c.id,
              coExecutors: [for (final p in _co) p.id],
              answers: {
                ..._answers,
                for (final i in _c.items)
                  if (i.isDuration) i.key: _minutes.text.trim(),
              },
              notes: _notes.text.trim(),
              durationMinutes: _work.text.trim(),
              photo: _photo,
            );
      if (!mounted) return;
      final issue = res.asset.action(_c.id)?.openIssue;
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

  Future<void> _join() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final res = await ref
          .read(stockRepositoryProvider)
          .joinChecklist(_c.done!.id);
      if (mounted) Navigator.of(context).pop(res.message);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '$e';
        });
      }
    }
  }

  /// Rekan yang ikut bekerja; masing-masing ikut tercatat di SKP-nya.
  Future<void> _pickCo() async {
    final me = ref.read(currentUserProvider).id;
    List<PersonInfo> people;
    try {
      people = _c.openToAll
          ? await ref.read(stockRepositoryProvider).people()
          : _c.assignees;
    } catch (e) {
      if (mounted) setState(() => _error = '$e');
      return;
    }
    if (!mounted) return;
    final picked = await showDialog<List<PersonInfo>>(
      context: context,
      builder: (_) => _CoDialog(
        people: [
          for (final p in people)
            if (p.id != me) p,
        ],
        initial: {for (final p in _co) p.id},
      ),
    );
    if (picked != null && mounted) setState(() => _co = picked);
  }

  Future<void> _maintenance() async {
    final res = await showAssetSheet(context, asset: _asset);
    if (res != null && mounted) {
      Navigator.of(context).pop('Perawatan ${res.code} tercatat.');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_actionId == null || _asset.action(_actionId!) == null) {
      return _picker(context);
    }
    final c = context.mx;
    final target = _target;
    final tone = actionTone(_c);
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
              if (_asset.actions.length > 1)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _saving
                        ? null
                        : () => setState(() => _actionId = null),
                    icon: const Icon(Icons.arrow_back_rounded, size: 18),
                    label: const Text('Aksi lain'),
                  ),
                ),
              const SizedBox(height: Sp.sm),
              Text(_c.name, style: context.text.titleMedium),
              const SizedBox(height: Sp.sm),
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
                'Jadwal: ${_c.scheduleText}',
                style: context.text.bodySmall?.copyWith(color: c.inkMuted),
              ),
              if (!_c.openToAll)
                Text(
                  'Ditugaskan kepada ${joinNames([for (final p in _c.assignees) p.name])}',
                  style: context.text.bodySmall?.copyWith(color: c.inkMuted),
                ),
              const SizedBox(height: Sp.lg),
              if (_c.canJoin) ...[
                FilledButton(
                  onPressed: _saving ? null : _join,
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(52),
                  ),
                  child: const Text('Saya ikut mengerjakan'),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: Sp.xs, bottom: Sp.lg),
                  child: Text(
                    'Kegiatan ini ikut tercatat di SKP Anda.',
                    style: context.text.bodySmall?.copyWith(color: c.inkMuted),
                  ),
                ),
              ] else if (_c.collaborative && _c.viewerDone)
                Padding(
                  padding: const EdgeInsets.only(bottom: Sp.lg),
                  child: Text(
                    'Anda tercatat ikut mengerjakan; sudah masuk SKP Anda.',
                    style: context.text.bodyMedium?.copyWith(
                      color: Tone.ok.fg(c),
                    ),
                  ),
                ),
              if (!_c.canDo && _c.done == null)
                Padding(
                  padding: const EdgeInsets.only(bottom: Sp.lg),
                  child: Text(
                    'Aksi ini hanya bisa dicatat oleh pegawai yang ditugaskan.',
                    style: context.text.bodyMedium,
                  ),
                ),
              if (_c.canCheck && target != null) ...[
                SegmentedButton<bool>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: false, label: Text('Kerjakan')),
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
              if (!_followup && _c.canCheck && _c.collaborative) ..._coField(),
              if ((!_followup && _c.canCheck) || (_followup && target != null))
                ..._commonFields(),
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
      if (!_followup) ...[
        TextField(
          controller: _work,
          keyboardType: TextInputType.number,
          inputFormatters: [FilteringTextInputFormatter.digitsOnly],
          maxLength: 4,
          decoration: InputDecoration(
            labelText: 'Lama pengerjaan (menit)',
            suffixText: 'menit',
            counterText: '',
            helperText: _c.durationMinutes == null
                ? 'Lama pengerjaan nyata, dicatat ke jurnal SKP.'
                : 'Perkiraan ${_c.durationMinutes} menit. Ubah bila pengerjaan nyata lebih lama atau lebih singkat.',
            helperMaxLines: 2,
          ),
        ),
        const SizedBox(height: Sp.md),
      ],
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
            : Text(_followup ? 'Simpan tindak lanjut' : 'Simpan'),
      ),
    ];
  }

  List<Widget> _coField() {
    final c = context.mx;
    return [
      OutlinedButton.icon(
        onPressed: _saving ? null : _pickCo,
        style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        icon: const Icon(Icons.group_add_outlined, size: 20),
        label: Text(
          _co.isEmpty
              ? 'Dikerjakan bersama rekan? (opsional)'
              : 'Ubah rekan (${_co.length})',
        ),
      ),
      if (_co.isNotEmpty)
        Padding(
          padding: const EdgeInsets.only(top: Sp.xs),
          child: Text(
            'Bersama ${joinNames([for (final p in _co) p.name])}. Tercatat di SKP masing-masing.',
            style: context.text.bodySmall?.copyWith(color: c.inkMuted),
          ),
        ),
      const SizedBox(height: Sp.lg),
    ];
  }

  /// Aset dengan beberapa aksi: pilih dulu yang akan dikerjakan.
  Widget _picker(BuildContext context) {
    final c = context.mx;
    return SafeArea(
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
            Text('Pilih aksi', style: context.text.titleMedium),
            const SizedBox(height: Sp.sm),
            for (final a in _asset.actions)
              Padding(
                padding: const EdgeInsets.only(bottom: Sp.sm),
                child: MxCard(
                  onTap: () => _choose(a.id),
                  padding: const EdgeInsets.symmetric(
                    horizontal: Sp.lg,
                    vertical: Sp.md,
                  ),
                  semanticLabel: '${a.name}, ${a.statusText}',
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(a.name, style: context.text.titleSmall),
                            Text(
                              a.scheduleText,
                              style: context.text.bodySmall?.copyWith(
                                color: c.inkMuted,
                              ),
                            ),
                            const SizedBox(height: Sp.xs),
                            Text(
                              a.statusText,
                              style: context.text.labelMedium?.copyWith(
                                color: actionTone(a).fg(c),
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
              ),
            TextButton(
              onPressed: _maintenance,
              style: TextButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
              child: const Text('Catat servis atau perbaikan'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Warna status aksi, sama di lembar QR dan daftar hari ini.
Tone actionTone(ChecklistInfo a) => switch (a.status) {
  'done' => Tone.ok,
  'pending' => Tone.alert,
  'needed' => Tone.pending,
  _ => Tone.neutral,
};

class _CoDialog extends StatefulWidget {
  const _CoDialog({required this.people, required this.initial});
  final List<PersonInfo> people;
  final Set<int> initial;

  @override
  State<_CoDialog> createState() => _CoDialogState();
}

class _CoDialogState extends State<_CoDialog> {
  late final Set<int> _picked = {...widget.initial};
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final q = _q.trim().toLowerCase();
    final shown = [
      for (final p in widget.people)
        if (q.isEmpty ||
            p.name.toLowerCase().contains(q) ||
            _picked.contains(p.id))
          p,
    ];
    return AlertDialog(
      title: const Text('Rekan yang ikut bekerja'),
      contentPadding: const EdgeInsets.fromLTRB(Sp.lg, Sp.md, Sp.lg, 0),
      content: SizedBox(
        width: double.maxFinite,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.people.length > 8)
              TextField(
                decoration: const InputDecoration(
                  hintText: 'Cari nama',
                  prefixIcon: Icon(Icons.search_rounded),
                ),
                onChanged: (v) => setState(() => _q = v),
              ),
            Flexible(
              child: ListView(
                shrinkWrap: true,
                children: [
                  for (final p in shown)
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: _picked.contains(p.id),
                      title: Text(p.name),
                      onChanged: (v) => setState(
                        () => v == true
                            ? _picked.add(p.id)
                            : _picked.remove(p.id),
                      ),
                    ),
                  if (shown.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(Sp.lg),
                      child: Text('Tidak ada nama yang cocok.'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Batal'),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, [
            for (final p in widget.people)
              if (_picked.contains(p.id)) p,
          ]),
          child: Text(
            _picked.isEmpty ? 'Tanpa rekan' : 'Pilih ${_picked.length}',
          ),
        ),
      ],
    );
  }
}
