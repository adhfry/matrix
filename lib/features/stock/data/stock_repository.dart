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

/// QR ruangan (.../scan/ruang/RG01): daftar aset di ruangan itu.
class RoomTarget extends ScanTarget {
  const RoomTarget(this.room);
  final RoomInfo room;
}

/// Keadaan satu aksi aset hari ini di daftar ruangan.
class RoomActionInfo {
  const RoomActionInfo({required this.name, required this.status, this.doneBy, this.hasIssue = false});
  final String name;

  /// pending | needed | optional | waiting | done
  final String status;
  final String? doneBy;
  final bool hasIssue;

  String get label => switch (status) {
    'done' => 'Sudah dicek',
    'pending' => 'Belum dicek',
    'needed' => 'Perlu ditangani',
    'optional' => 'Boleh dicek',
    'waiting' => 'Belum waktunya',
    _ => status,
  };
}

class RoomAssetInfo {
  const RoomAssetInfo({required this.code, required this.name, required this.category, required this.qrUrl, this.inRepair = false, this.actions = const []});
  final String code;
  final String name;
  final String category;
  final String qrUrl;
  final bool inRepair;
  final List<RoomActionInfo> actions;

  /// Perlu dikerjakan hari ini (belum dicek atau ada temuan).
  bool get needsWork => actions.any((a) => a.status == 'pending' || a.status == 'needed' || a.hasIssue);

  factory RoomAssetInfo.fromJson(Map<String, dynamic> j) => RoomAssetInfo(
    code: J.s(j['code']) ?? '-',
    name: J.s(j['name']) ?? 'Aset',
    category: J.s(j['category']) ?? '-',
    qrUrl: J.s(j['qr_url']) ?? J.s(j['code']) ?? '',
    inRepair: J.s(j['status']) == 'in_repair',
    actions: [
      for (final a in J.l(j['actions']))
        RoomActionInfo(
          name: J.s(a['name']) ?? 'Aksi',
          status: J.s(a['status']) ?? '-',
          doneBy: J.s(a['done_by']),
          hasIssue: J.b(a['has_issue']),
        ),
    ],
  );
}

class RoomInfo {
  const RoomInfo({required this.code, required this.name, this.floor, this.assets = const [], this.pending = 0, this.issues = 0, this.assetsCount = 0});
  final String code;
  final String name;
  final String? floor;
  final List<RoomAssetInfo> assets;
  final int pending;
  final int issues;

  /// Jumlah aset dari daftar ruangan (isi lengkap belum dimuat).
  final int assetsCount;

  factory RoomInfo.fromJson(Map<String, dynamic> j) {
    final s = J.m(j['summary']);
    final assets = J.l(j['assets']).map(RoomAssetInfo.fromJson).toList();
    return RoomInfo(
      code: J.s(j['code']) ?? '-',
      name: J.s(j['name']) ?? 'Ruangan',
      floor: J.s(j['floor']),
      assets: assets,
      pending: J.i(s['pending']),
      issues: J.i(s['issues']),
      assetsCount: j.containsKey('assets_count') ? J.i(j['assets_count']) : assets.length,
    );
  }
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

/// "Ahda", "Ahda dan Rafi", "Ahda, Rafi, dan Joni".
String joinNames(List<String> n) => switch (n.length) {
  0 => '',
  1 => n.first,
  2 => '${n[0]} dan ${n[1]}',
  _ => '${n.sublist(0, n.length - 1).join(', ')}, dan ${n.last}',
};

class PersonInfo {
  const PersonInfo(this.id, this.name);
  final int id;
  final String name;
}

/// Satu aksi aset pada periode berjalan (jadwal & status dari server).
/// Satu aset bisa punya beberapa aksi, mis. pagar: buka pagi & kunci malam.
class ChecklistInfo {
  const ChecklistInfo({
    required this.id,
    required this.name,
    required this.status,
    required this.scheduleText,
    required this.followupTitle,
    required this.items,
    this.incidental = false,
    this.due = false,
    this.windowStart,
    this.done,
    this.openIssue,
    this.late = false,
    this.executors = const [],
    this.collaborative = false,
    this.openToAll = true,
    this.assignees = const [],
    this.canCheck = false,
    this.canDo = true,
    this.canJoin = false,
    this.viewerDone = false,
    this.durationMinutes,
  });

  final int id;
  final String name;

  /// Perkiraan lama pengerjaan bawaan aksi (menit); mengisi awal kolom di form.
  final int? durationMinutes;

  /// pending | needed | optional | waiting | done
  final String status;
  final String scheduleText;
  final String followupTitle;
  final List<ChecklistItemInfo> items;
  final bool incidental;

  /// Wajib pada periode berjalan (bukan sewaktu-waktu / di luar jadwal).
  final bool due;
  final String? windowStart;
  final ChecklistLogInfo? done;
  final ChecklistLogInfo? openIssue;
  final bool late;
  final List<String> executors;
  final bool collaborative;
  final bool openToAll;
  final List<PersonInfo> assignees;
  final bool canCheck;
  final bool canDo;

  /// Aksi bersama sudah dikerjakan rekan: pegawai ini bisa menandai ikut.
  final bool canJoin;
  final bool viewerDone;

  String get statusText => switch (status) {
    'done' =>
      'Sudah dikerjakan oleh ${executors.isEmpty ? done?.user : joinNames(executors)} pukul ${done?.time}${late ? ' (terlambat)' : ''}',
    'waiting' => 'Dibuka pukul ${windowStart?.replaceFirst(':', '.')} WIB',
    'needed' => 'Dibutuhkan: ada temuan yang belum ditangani',
    'optional' =>
      incidental
          ? 'Dikerjakan bila dibutuhkan'
          : 'Di luar jadwal rutin (insidentil)',
    _ => 'Belum dikerjakan',
  };

  static ChecklistInfo? parse(Object? v) {
    final j = J.m(v);
    final status = J.s(j['status']);
    if (status == null) return null;
    return ChecklistInfo(
      id: J.i(j['id']),
      name: J.s(j['name']) ?? 'Aksi',
      status: status,
      scheduleText: J.s(j['schedule_text']) ?? '-',
      followupTitle: J.s(j['followup_title']) ?? 'Tindak lanjut',
      incidental: J.s(j['schedule_type']) == 'incidental',
      due: J.b(J.m(j['period'])['due']),
      windowStart: J.s(j['window_start']),
      late: J.b(j['late']),
      executors: [for (final e in J.l(j['executors'])) ?J.s(e['name'])],
      collaborative: J.b(j['allow_collaborative']),
      openToAll: J.b(j['open_to_all']),
      assignees: [
        for (final p in J.l(j['assignees']))
          PersonInfo(J.i(p['id']), J.s(p['name']) ?? '-'),
      ],
      canCheck: J.b(j['can_check']),
      canDo: J.b(j['can_do']),
      canJoin: J.b(j['can_join']),
      viewerDone: J.b(j['viewer_done']),
      durationMinutes: j['duration_minutes'] == null
          ? null
          : J.i(j['duration_minutes']),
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
    this.actions = const [],
  });

  final String code;
  final String name;
  final String categoryLabel;
  final String location;
  final String statusLabel;
  final String? serialNumber;
  final AssetMaintenance? lastMaintenance;

  /// Aksi QR aset ini; kosong bila aset cukup dicatat perawatannya.
  final List<ChecklistInfo> actions;

  ChecklistInfo? action(int id) => actions.where((a) => a.id == id).firstOrNull;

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
      actions: [for (final a in J.l(j['actions'])) ?ChecklistInfo.parse(a)],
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

typedef ActionRow = ({AssetInfo asset, ChecklistInfo action});

/// Semua aksi aset hari ini, urutan aset dari server (paling mendesak dulu).
class ChecklistToday {
  const ChecklistToday(this.facilities);
  final List<AssetInfo> facilities;

  List<ActionRow> get rows => [
    for (final f in facilities)
      for (final a in f.actions) (asset: f, action: a),
  ];
  Iterable<ChecklistInfo> get _due =>
      rows.map((r) => r.action).where((a) => a.due);
  int get pending => _due.where((a) => a.status == 'pending').length;
  int get waiting => _due.where((a) => a.status == 'waiting').length;
  int get done => _due.where((a) => a.status == 'done').length;

  /// Wajib periode ini = yang belum, yang menunggu jam buka, dan yang sudah.
  int get due => pending + waiting + done;
  List<ActionRow> get issues =>
      rows.where((r) => r.action.openIssue != null).toList();
}

class StockRepository {
  StockRepository(this._api);
  static const _p = ApiClient.prefix;
  final ApiClient _api;
  final _rand = Random.secure();

  Future<ScanTarget> scan(String code) async {
    // rooms: aplikasi ini mengenal QR ruangan (server memberi pesan khusus ke versi lama).
    final d = J.m(await _api.post('$_p/stock/scan', data: {'code': code, 'rooms': true}));
    return switch (J.s(d['type'])) {
      'asset' => AssetTarget(AssetInfo.fromJson(J.m(d['asset']))),
      'room' => RoomTarget(RoomInfo.fromJson(J.m(d['room']))),
      _ => StockTarget(StockBatchInfo.fromJson(J.m(d['batch']))),
    };
  }

  /// Semua ruangan aktif (menu Cek aset ruangan).
  Future<List<RoomInfo>> rooms() async {
    final list = J.l(await _api.get('$_p/stock/rooms')).map(RoomInfo.fromJson).toList();
    list.sort((a, b) => a.code.compareTo(b.code));
    return list;
  }

  /// Isi satu ruangan sekarang: aset aktif dan keadaan aksi hari ini.
  Future<RoomInfo> room(String code) async =>
      RoomInfo.fromJson(J.m(await _api.get('$_p/stock/rooms/${Uri.encodeComponent(code)}')));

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
    int actionId, {
    required Map<String, String> answers,
    String notes = '',
    List<int> coExecutors = const [],
    String durationMinutes = '',
    File? photo,
  }) => _saveChecklist('actions/$actionId', {
    for (final a in answers.entries) 'answers[${a.key}]': a.value,
    if (notes.isNotEmpty) 'notes': notes,
    if (durationMinutes.isNotEmpty) 'duration_minutes': durationMinutes,
    for (final (i, id) in coExecutors.indexed) 'co_executor_ids[$i]': '$id',
  }, photo);

  /// Ikut mengerjakan aksi bersama yang sudah disimpan rekan.
  Future<ChecklistSaved> joinChecklist(int logId) =>
      _saveChecklist('logs/$logId/join', const {}, null);

  /// Pegawai aktif untuk pilihan rekan kerja.
  Future<List<PersonInfo>> people() async => [
    for (final p in J.l(await _api.get('$_p/checklists/people')))
      PersonInfo(J.i(p['id']), J.s(p['name']) ?? '-'),
  ];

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

/// Daftar ruangan (menu Cek aset ruangan).
final roomsProvider = FutureProvider.autoDispose<List<RoomInfo>>(
  (ref) => ref.watch(stockRepositoryProvider).rooms(),
);

/// Isi satu ruangan sekarang (aset + keadaan aksi hari ini).
final roomProvider = FutureProvider.autoDispose.family<RoomInfo, String>(
  (ref, code) => ref.watch(stockRepositoryProvider).room(code),
);

final stockHistoryProvider = FutureProvider.autoDispose
    .family<StockHistory, DateTime>(
      (ref, m) => ref.watch(stockRepositoryProvider).history(m),
    );

final checklistTodayProvider = FutureProvider.autoDispose<ChecklistToday>(
  (ref) => ref.watch(stockRepositoryProvider).checklistToday(),
);
