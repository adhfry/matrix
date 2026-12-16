import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/format/fmt.dart';

/// Satu pekerjaan yang dirangkum sistem dan menunggu dibenarkan (pegawai + tanggal + jenis).
class SkpDraft {
  SkpDraft({
    required this.id,
    required this.date,
    required this.description,
    required this.volume,
    required this.unit,
    required this.duration,
    this.rhk,
    this.countsTarget = true,
    this.booked,
    this.locked,
  });

  factory SkpDraft.fromJson(Map<String, dynamic> j) => SkpDraft(
    id: J.i(j['id']),
    date: DateTime.tryParse(J.s(j['date']) ?? '') ?? DateTime.now(),
    description: J.s(j['description']) ?? '',
    volume: J.i(j['volume']),
    unit: J.s(j['unit']) ?? '',
    duration: J.i(j['duration']),
    rhk: J.s(j['rhk']),
    countsTarget: j['counts_target'] == null || J.b(j['counts_target']),
    booked: j['booked'] == null ? null : J.i(j['booked']),
    locked: J.s(j['locked']),
  );

  final int id;
  final DateTime date;
  final String description;
  final int volume;
  final String unit;

  /// Perkiraan lama pengerjaan (menit) yang dipakai bila tidak diubah di web.
  final int duration;
  final String? rhk;
  final bool countsTarget;
  final int? booked;

  /// Alasan bila periodenya sudah dinilai; draf terkunci tidak bisa dibenarkan.
  final String? locked;
}

/// Jurnal SKP otomatis. Endpoint memakai controller yang sama dengan web, jadi validasi,
/// idempotensi, dan penguncian periode ditentukan server.
class SkpJournalRepository {
  SkpJournalRepository(this._api);

  final ApiClient _api;
  static const _p = ApiClient.prefix;

  /// Draf [days] hari terakhir sampai hari ini.
  Future<List<SkpDraft>> pending({int days = 14}) async => J
      .l(await _api.get('$_p/skp/journal/pending', query: {'days': days}))
      .map(SkpDraft.fromJson)
      .toList();

  Future<String> confirm(List<int> ids) async {
    final res = await _api.postWithMessage(
      '$_p/skp/journal/confirm',
      data: {
        'items': [for (final id in ids) {'id': id}],
      },
    );
    return res.message ?? '${ids.length} kegiatan masuk jurnal SKP.';
  }

  Future<String> dismiss(int id) async {
    final res = await _api.postWithMessage('$_p/skp/journal/$id/dismiss');
    return res.message ?? 'Kegiatan tidak dimasukkan ke jurnal.';
  }
}

final skpJournalRepositoryProvider = Provider<SkpJournalRepository>(
  (ref) => SkpJournalRepository(ref.watch(apiClientProvider)),
);

final skpPendingProvider = FutureProvider.autoDispose<List<SkpDraft>>(
  (ref) => ref.watch(skpJournalRepositoryProvider).pending(),
);
