import 'dart:io';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/api_client.dart';
import '../../../core/format/fmt.dart';

/// Batch barang SENTRA dari label QR.
class StockBatchInfo {
  const StockBatchInfo({
    required this.id,
    required this.batchNumber,
    required this.status,
    required this.remaining,
    required this.itemName,
    this.itemCode,
    this.unit,
    this.expiry,
    this.expired = false,
  });

  final int id;
  final String batchNumber;
  final String status;
  final int remaining;
  final String itemName;
  final String? itemCode;
  final String? unit;
  final DateTime? expiry;
  final bool expired;

  bool get active => status == 'active';
  String get unitLabel => unit ?? 'unit';

  factory StockBatchInfo.fromJson(Map<String, dynamic> j) {
    final item = J.m(j['item']);
    return StockBatchInfo(
      id: J.i(j['id']),
      batchNumber: J.s(j['batch_number']) ?? '-',
      status: J.s(j['status']) ?? 'active',
      remaining: J.i(j['remaining']),
      itemName: J.s(item['name']) ?? 'Barang',
      itemCode: J.s(item['code']),
      unit: J.s(item['unit']),
      expiry: J.date(j['expiry_date']),
      expired: J.b(j['expired']),
    );
  }
}

/// Hasil pindai: label barang stok atau label aset, dikenali oleh server.
sealed class ScanTarget {
  const ScanTarget();
}

class StockTarget extends ScanTarget {
  const StockTarget(this.batch);
  final StockBatchInfo batch;
}

class AssetTarget extends ScanTarget {
  const AssetTarget(this.asset);
  final AssetInfo asset;
}

class AssetMaintenance {
  const AssetMaintenance({
    required this.typeLabel,
    required this.date,
    this.user,
  });
  final String typeLabel;
  final DateTime date;
  final String? user;
}

class ChecklistOptionInfo {
  const ChecklistOptionInfo(this.value, this.label);
  final String value;
  final String label;
}

/// Satu butir pemeriksaan: pilihan kondisi, atau lama waktu dalam menit.
class ChecklistItemInfo {
  const ChecklistItemInfo({
    required this.key,
    required this.label,
    required this.isDuration,
    this.options = const [],
  });
  final String key;
  final String label;
  final bool isDuration;
  final List<ChecklistOptionInfo> options;
}

/// Satu pengecekan yang sudah tersimpan.
class ChecklistLogInfo {
  const ChecklistLogInfo({
    required this.id,
    required this.user,
    required this.date,
    required this.time,
    required this.unresolved,
    required this.findings,
    this.notes,
  });
  final int id;
  final String user;
  final DateTime date;
  final String time;

  /// Ada temuan yang belum ditangani.
  final bool unresolved;
  final List<String> findings;
  final String? notes;

  static ChecklistLogInfo? parse(Object? v) {
    final j = J.m(v);
    final date = J.date(j['date']);
    if (date == null) return null;
    return ChecklistLogInfo(
      id: J.i(j['id']),
      user: J.s(j['user']) ?? 'pegawai',
      date: date,
      time: (J.s(j['time']) ?? '').replaceFirst(':', '.'),
      unresolved: J.b(j['has_issue']) && !J.b(j['resolved']),
      findings: [
        for (final a in J.l(j['answers']))
          if (!J.b(a['ok'])) '${J.s(a['label'])}: ${J.s(a['text'])}',
      ],
      notes: J.s(j['notes']),
    );
  }
}

/// Keadaan checklist harian satu fasilitas saat ini (jam mengikuti server).
class ChecklistInfo {
  const ChecklistInfo({
    required this.status,
    required this.scheduleText,
    required this.followupTitle,
    required this.items,
    this.opensAt,
    this.done,
    this.openIssue,
  });

  /// pending | optional | waiting | done
  final String status;
  final String scheduleText;
  final String followupTitle;
  final List<ChecklistItemInfo> items;
  final String? opensAt;
  final ChecklistLogInfo? done;
  final ChecklistLogInfo? openIssue;

  bool get canCheck => status == 'pending' || status == 'optional';

  String get statusText => switch (status) {
    'done' => 'Sudah dikerjakan oleh ${done?.user} pukul ${done?.time}',
    'waiting' => 'Dibuka pukul ${opensAt?.replaceFirst(':', '.')} WIB',
    'optional' => 'Di luar jadwal rutin (insidentil)',
    _ => 'Belum dikerjakan',
  };

  static ChecklistInfo? parse(Object? v) {
    final j = J.m(v);
    final status = J.s(j['status']);
    if (status == null) return null;
    return ChecklistInfo(
      status: status,
      scheduleText: J.s(j['schedule_text']) ?? '-',
      followupTitle: J.s(j['followup_title']) ?? 'Tindak lanjut',
      opensAt: J.s(j['opens_at']),
      items: [
        for (final i in J.l(j['items']))
          ChecklistItemInfo(
            key: J.s(i['key']) ?? '',
            label: J.s(i['label']) ?? '-',
            isDuration: J.s(i['type']) == 'duration',
            options: [
              for (final o in J.l(i['options']))
                ChecklistOptionInfo(
                  J.s(o['value']) ?? '',
                  J.s(o['label']) ?? '-',
                ),
            ],
          ),
      ],
      done: ChecklistLogInfo.parse(j['done']),
      openIssue: ChecklistLogInfo.parse(j['open_issue']),
    );
  }
}

typedef ChecklistSaved = ({AssetInfo asset, String message});

/// Satu unit aset atau titik fasilitas SENTRA.
class AssetInfo {
  const AssetInfo({
    required this.code,
    required this.name,
    required this.categoryLabel,
    required this.location,
    required this.statusLabel,
    this.serialNumber,
    this.lastMaintenance,
    this.checklist,
  });

  final String code;
  final String name;
  final String categoryLabel;
  final String location;
  final String statusLabel;
  final String? serialNumber;
  final AssetMaintenance? lastMaintenance;

  /// Null bila aset tidak memakai checklist harian.
  final ChecklistInfo? checklist;

  factory AssetInfo.fromJson(Map<String, dynamic> j) {
    final last = J.m(j['last_maintenance']);
    final date = J.date(last['date']);
    return AssetInfo(
      code: J.s(j['code']) ?? '-',
      name: J.s(j['name']) ?? 'Aset',
      categoryLabel: J.s(j['category_label']) ?? '-',
      location: J.s(j['location']) ?? '-',
      statusLabel: J.s(j['status_label']) ?? '-',
      serialNumber: J.s(j['serial_number']),
      checklist: ChecklistInfo.parse(j['checklist']),
      lastMaintenance: date == null
          ? null
          : AssetMaintenance(
              typeLabel: J.s(last['type_label']) ?? 'Perawatan',
              date: date,
              user: J.s(last['user']),
            ),
    );
  }
}

class StockTakeResult {
  const StockTakeResult({
    required this.transactionId,
    required this.quantity,
    required this.batch,
    this.undoUntil,
  });

  final int transactionId;
  final int quantity;
  final StockBatchInfo batch;
  final DateTime? undoUntil;

  factory StockTakeResult.fromJson(Map<String, dynamic> j) => StockTakeResult(
    transactionId: J.i(j['transaction_id']),
    quantity: J.i(j['quantity']),
    batch: StockBatchInfo.fromJson(J.m(j['batch'])),
    undoUntil: J.dt(j['undo_until'])?.toLocal(),
  );
}

class StockHistoryItem {
  const StockHistoryItem({
    required this.id,
    required this.item,
    required this.quantity,
    required this.at,
    this.unit,
    this.batchNumber,
    this.notes,
    this.quick = false,
    this.undoUntil,
  });

  final int id;
  final String item;
  final int quantity;
  final DateTime at;
  final String? unit;
  final String? batchNumber;
  final String? notes;
  final bool quick;
  final DateTime? undoUntil;

  bool get undoable => undoUntil != null && undoUntil!.isAfter(DateTime.now());

  factory StockHistoryItem.fromJson(Map<String, dynamic> j) => StockHistoryItem(
    id: J.i(j['id']),
    item: J.s(j['item']) ?? 'Barang',
    quantity: J.i(j['quantity']),
    at: J.dt(j['at'])!.toLocal(),
    unit: J.s(j['unit']),
    batchNumber: J.s(j['batch_number']),
    notes: J.s(j['notes']),
    quick: J.b(j['quick']),
    undoUntil: J.dt(j['undo_until'])?.toLocal(),
  );
}

class StockSummaryRow {
  const StockSummaryRow({
    required this.item,
    required this.total,
    required this.times,
    this.unit,
  });
  final String item;
  final int total;
  final int times;
  final String? unit;
}

class StockHistory {
  const StockHistory({
    required this.total,
    required this.summary,
    required this.items,
  });
  final int total;
  final List<StockSummaryRow> summary;
  final List<StockHistoryItem> items;
}

/// Semua titik fasilitas berchecklist hari ini, urutan dari server:
/// belum dikerjakan dulu, lalu menunggu jam buka, insidentil, selesai.
class ChecklistToday {
  const ChecklistToday(this.facilities);
  final List<AssetInfo> facilities;

  Iterable<AssetInfo> get _rows => facilities.where((a) => a.checklist != null);
  int get pending =>
      _rows.where((a) => a.checklist!.status == 'pending').length;
  int get waiting =>
      _rows.where((a) => a.checklist!.status == 'waiting').length;
  int get done => _rows.where((a) => a.checklist!.status == 'done').length;

  /// Wajib hari ini = yang belum, yang menunggu jam buka, dan yang sudah.
  int get due => pending + waiting + done;
  List<AssetInfo> get issues =>
      _rows.where((a) => a.checklist!.openIssue != null).toList();
}

class StockRepository {
  StockRepository(this._api);
  static const _p = ApiClient.prefix;
  final ApiClient _api;
  final _rand = Random.secure();

  Future<ScanTarget> scan(String code) async {
    final d = J.m(await _api.post('$_p/stock/scan', data: {'code': code}));
    return J.s(d['type']) == 'asset'
        ? AssetTarget(AssetInfo.fromJson(J.m(d['asset'])))
        : StockTarget(StockBatchInfo.fromJson(J.m(d['batch'])));
  }

  Future<AssetInfo> recordMaintenance(
    String code, {
    required String type,
    required DateTime date,
    required String text,
  }) async {
    final res = await _api.post(
      '$_p/stock/assets/${Uri.encodeComponent(code)}/maintenance',
      data: {
        'activity_type': type,
        'activity_date':
            '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
        'description': text,
      },
    );
    return AssetInfo.fromJson(J.m(res));
  }

  Future<ChecklistToday> checklistToday() async {
    final d = J.m(await _api.get('$_p/checklists/today'));
    return ChecklistToday(
      J.l(d['facilities']).map(AssetInfo.fromJson).toList(),
    );
  }

  Future<ChecklistSaved> submitChecklist(
    String code, {
    required Map<String, String> answers,
    String notes = '',
    File? photo,
  }) => _saveChecklist('assets/${Uri.encodeComponent(code)}', {
    for (final a in answers.entries) 'answers[${a.key}]': a.value,
    if (notes.isNotEmpty) 'notes': notes,
  }, photo);

  Future<ChecklistSaved> sendFollowup(
    int logId, {
    required String notes,
    required bool resolved,
    File? photo,
  }) => _saveChecklist('logs/$logId/followups', {
    'notes': notes,
    'resolved': resolved ? '1' : '0',
  }, photo);

  Future<ChecklistSaved> _saveChecklist(
    String path,
    Map<String, String> fields,
    File? photo,
  ) async {
    final res = await _api.postWithMessage(
      '$_p/checklists/$path',
      data: FormData.fromMap({
        ...fields,
        if (photo != null)
          'photo': await MultipartFile.fromFile(
            photo.path,
            filename: 'bukti.jpg',
          ),
      }),
    );
    return (
      asset: AssetInfo.fromJson(J.m(res.data)),
      message: res.message ?? 'Tersimpan.',
    );
  }

  /// [quick] = Scan Cepat: 1 unit, catatan diisi server "Scan Cepat".
  Future<StockTakeResult> take(
    String code, {
    int quantity = 1,
    String? notes,
    bool quick = false,
  }) async {
    final res = await _api.post(
      '$_p/stock/take',
      data: {
        'code': code,
        'quantity': quantity,
        'notes': ?notes,
        'quick': quick,
        // Pengaman kirim ulang: server tidak mengurangi stok dua kali.
        'client_ref':
            '${DateTime.now().microsecondsSinceEpoch}-${_rand.nextInt(1 << 31)}',
      },
    );
    return StockTakeResult.fromJson(J.m(res));
  }

  Future<StockBatchInfo> undo(int transactionId) async =>
      StockBatchInfo.fromJson(
        J.m(await _api.delete('$_p/stock/take/$transactionId')),
      );

  Future<StockHistory> history(DateTime month) async {
    final m = '${month.year}-${month.month.toString().padLeft(2, '0')}';
    final d = J.m(await _api.get('$_p/stock/history', query: {'month': m}));
    return StockHistory(
      total: J.i(d['total']),
      summary: J
          .l(d['summary'])
          .map(
            (s) => StockSummaryRow(
              item: J.s(s['item']) ?? 'Barang',
              total: J.i(s['total']),
              times: J.i(s['times']),
              unit: J.s(s['unit']),
            ),
          )
          .toList(),
      items: J.l(d['items']).map(StockHistoryItem.fromJson).toList(),
    );
  }
}

final stockRepositoryProvider = Provider<StockRepository>(
  (ref) => StockRepository(ref.watch(apiClientProvider)),
);

final stockHistoryProvider = FutureProvider.autoDispose
    .family<StockHistory, DateTime>(
      (ref, m) => ref.watch(stockRepositoryProvider).history(m),
    );

final checklistTodayProvider = FutureProvider.autoDispose<ChecklistToday>(
  (ref) => ref.watch(stockRepositoryProvider).checklistToday(),
);
