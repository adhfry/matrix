import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:matrix/app/theme/app_theme.dart';
import 'package:matrix/core/api/api_client.dart';
import 'package:matrix/core/storage/secure_store.dart';
import 'package:matrix/features/stock/data/stock_repository.dart';
import 'package:matrix/features/stock/ui/checklist_sheet.dart';
import 'package:matrix/features/stock/ui/checklist_today_screen.dart';
import 'package:matrix/features/stock/ui/scan_brackets.dart';
import 'package:matrix/features/stock/ui/stock_history_screen.dart';
import 'package:matrix/features/stock/ui/stock_scan_screen.dart';
import 'package:matrix/features/stock/ui/stock_take_sheet.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

StockBatchInfo _batch({int remaining = 5, bool expired = false}) =>
    StockBatchInfo.fromJson({
      'id': 3,
      'batch_number': 'B-001',
      'status': 'active',
      'remaining': remaining,
      'expiry_date': expired ? '2026-10-01' : '2027-01-31',
      'expired': expired,
      'item': {'name': 'Reagen HIV Rapid', 'code': 'HIV-01', 'unit': 'Test'},
    });

AssetInfo _asset(String code) => AssetInfo.fromJson({
  'code': code,
  'name': 'AC (Pendingin Ruangan)',
  'category_label': 'Sarana Prasarana Gedung',
  'location': 'Ruang Sampling',
  'status_label': 'Aktif',
  'serial_number': null,
  'last_maintenance': {
    'type_label': 'Kalibrasi',
    'date': '2026-12-01',
    'user': 'Uji',
  },
});

Map<String, dynamic> _log({required bool ok, bool resolved = false}) => {
  'id': 7,
  'user': 'Uji',
  'date': '2026-12-12',
  'time': '08:05',
  'has_issue': !ok,
  'resolved': resolved,
  'answers': [
    {
      'key': 'air',
      'label': 'Kejernihan dan kebersihan air',
      'text': ok ? 'Bersih' : 'Kotor',
      'ok': ok,
    },
  ],
};

/// KOLAM = pilihan (aksi 1), GENSET = butir lama waktu (aksi 2).
int _actionId(String code) => code.startsWith('GENSET') ? 2 : 1;

Map<String, dynamic> _action(
  String code, {
  String status = 'pending',
  Map<String, dynamic>? done,
  Map<String, dynamic>? issue,
}) => {
  'id': _actionId(code),
  'name': code.startsWith('GENSET') ? 'Pemanasan Genset' : 'Cek Air Kolam',
  'status': status,
  'schedule_type': 'daily',
  'schedule_text': 'Setiap hari',
  'followup_title': 'Tindakan Pembersihan Kolam',
  'window_start': null,
  'period': {'due': status != 'optional'},
  'open_to_all': true,
  'can_do': true,
  'can_check': ['pending', 'optional', 'needed'].contains(status),
  'executors': [
    if (done != null) {'id': 9, 'name': 'Uji', 'role': 'executor'},
  ],
  'items': [
    if (code.startsWith('GENSET'))
      {'key': 'durasi', 'label': 'Pemanasan mesin', 'type': 'duration'}
    else
      {
        'key': 'air',
        'label': 'Kejernihan dan kebersihan air',
        'type': 'choice',
        'options': [
          {'value': 'baik', 'label': 'Bersih', 'ok': true},
          {'value': 'buruk', 'label': 'Kotor', 'ok': false},
        ],
      },
  ],
  'done': done,
  'open_issue': issue,
};

AssetInfo _facility(
  String code, {
  String status = 'pending',
  Map<String, dynamic>? done,
  Map<String, dynamic>? issue,
  List<Map<String, dynamic>> more = const [],
}) => AssetInfo.fromJson({
  'code': code,
  'name': code.startsWith('GENSET') ? 'Genset Utama' : 'Kolam Kantor',
  'location': 'Halaman',
  'actions': [_action(code, status: status, done: done, issue: issue), ...more],
});

class _FakeRepo extends StockRepository {
  _FakeRepo() : super(ApiClient(SecureStore()));
  final takes = <(int, String?, bool)>[];
  final undone = <int>[];
  final scanned = <String>[];
  final maintained = <(String, String, String)>[];
  final checks = <(int, Map<String, String>, String)>[];
  final joins = <int>[];
  final followups = <(int, String, bool)>[];
  AssetInfo? facility;
  ChecklistToday today = const ChecklistToday([]);
  int todayLoads = 0;

  @override
  Future<ChecklistToday> checklistToday() async {
    todayLoads++;
    return today;
  }

  @override
  Future<ChecklistSaved> submitChecklist(
    int actionId, {
    required Map<String, String> answers,
    String notes = '',
    List<int> coExecutors = const [],
    String durationMinutes = '',
    File? photo,
  }) async {
    checks.add((actionId, answers, notes));
    final ok = answers['air'] != 'buruk';
    final log = _log(ok: ok);
    final code = actionId == 2 ? 'GENSET-01' : 'KOLAM-01';
    return (
      asset: _facility(code, status: 'done', done: log, issue: ok ? null : log),
      message: 'Aksi $code tersimpan.',
    );
  }

  @override
  Future<ChecklistSaved> joinChecklist(int logId) async {
    joins.add(logId);
    return (asset: _facility('KOLAM-01'), message: 'Anda tercatat ikut.');
  }

  @override
  Future<ChecklistSaved> sendFollowup(
    int logId, {
    required String notes,
    required bool resolved,
    File? photo,
  }) async {
    followups.add((logId, notes, resolved));
    return (asset: _facility('KOLAM-01'), message: 'Tindak lanjut tersimpan.');
  }

  @override
  Future<ScanTarget> scan(String code) async {
    scanned.add(code);
    if (facility != null) return AssetTarget(facility!);
    return code.startsWith('AC-')
        ? AssetTarget(_asset(code))
        : StockTarget(_batch());
  }

  @override
  Future<AssetInfo> recordMaintenance(
    String code, {
    required String type,
    required DateTime date,
    required String text,
  }) async {
    maintained.add((code, type, text));
    return _asset(code);
  }

  @override
  Future<StockTakeResult> take(
    String code, {
    int quantity = 1,
    String? notes,
    bool quick = false,
  }) async {
    if (code.startsWith('AC-') || facility != null) {
      throw ApiException('Ini label aset.', code: 'asset_label');
    }
    takes.add((quantity, notes, quick));
    return StockTakeResult(
      transactionId: 9 + takes.length,
      undoUntil: DateTime.now().add(const Duration(minutes: 10)),
      quantity: quantity,
      batch: _batch(remaining: 5 - quantity),
    );
  }

  @override
  Future<StockBatchInfo> undo(int transactionId) async {
    undone.add(transactionId);
    return _batch();
  }
}

class _Store extends SecureStore {
  _Store(this.quick);
  bool quick;
  @override
  Future<bool> quickScan() async => quick;
  @override
  Future<void> setQuickScan(bool v) async => quick = v;
  DateTime? start;
  @override
  Future<DateTime?> checklistStart(String code) async => start;
  @override
  Future<void> setChecklistStart(String code, DateTime? at) async => start = at;
}

BarcodeCapture _capture(String code) => BarcodeCapture(
  size: const Size(360, 640),
  barcodes: [
    Barcode(
      rawValue: code,
      corners: const [
        Offset(120, 220),
        Offset(240, 220),
        Offset(240, 340),
        Offset(120, 340),
      ],
    ),
  ],
);

/// Scan barang SENTRA: bingkai siku mengikuti QR, lembar ambil (mode biasa),
/// dan riwayat ambil barang.
void main() {
  setUpAll(() => initializeDateFormatting('id_ID'));

  test('sudut QR dipetakan ke layar dan bingkai diam ada di tengah', () {
    const screen = Size(360, 640);
    final idle = idleQuad(screen);
    expect((idle[0] + idle[2]) / 2, const Offset(180, 640 * 0.44));
    expect(idle[1].dx - idle[0].dx, closeTo(360 * 0.64, 0.01));

    // Gambar kamera seukuran layar: titik sama, lalu diberi ruang 12%.
    const corners = [
      Offset(100, 200),
      Offset(200, 200),
      Offset(200, 300),
      Offset(100, 300),
    ];
    final quad = quadOnScreen(
      const Barcode(corners: corners, rawValue: 'x'),
      screen,
      screen,
    )!;
    expect(quad[0].dx, closeTo(94, 0.01));
    expect(quad[2].dy, closeTo(306, 0.01));
    expect(quadOnScreen(const Barcode(rawValue: 'x'), screen, screen), isNull);
    expect(lerpQuad(idle, quad, 1), quad);
  });

  Future<_FakeRepo> pumpSheet(WidgetTester tester, StockBatchInfo batch) async {
    final repo = _FakeRepo();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [stockRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: StockTakeSheet(code: 'qr', batch: batch),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return repo;
  }

  testWidgets(
    'lembar ambil: jumlah dibatasi sisa stok, catatan ikut terkirim',
    (tester) async {
      final repo = await pumpSheet(tester, _batch(remaining: 2));
      expect(find.text('Reagen HIV Rapid'), findsOneWidget);
      expect(find.text('2 Test'), findsOneWidget);
      expect(find.text('Ambil 1 Test'), findsOneWidget);

      await tester.tap(find.byTooltip('Tambah jumlah'));
      await tester.pump();
      await tester.tap(find.byTooltip('Tambah jumlah')); // sudah maksimal
      await tester.pump();
      expect(find.text('Ambil 2 Test'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Pemeriksaan VCT');
      await tester.tap(find.text('Ambil 2 Test'));
      await tester.pumpAndSettle();
      expect(repo.takes.single, (2, 'Pemeriksaan VCT', false));
    },
  );

  group('checklist fasilitas', () {
    late _FakeRepo repo;
    late _Store store;

    Future<void> pumpChecklist(WidgetTester tester, AssetInfo asset) async {
      // Layar HP kecil: isian tidak boleh melebar keluar.
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      repo = _FakeRepo();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stockRepositoryProvider.overrideWithValue(repo),
            secureStoreProvider.overrideWithValue(store),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(body: ChecklistSheet(asset: asset)),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> press(WidgetTester tester, String text) async {
      await tester.ensureVisible(find.text(text));
      await tester.pumpAndSettle();
      await tester.tap(find.text(text));
      await tester.pump();
    }

    setUp(() => store = _Store(false));

    testWidgets('semua butir wajib; Kotor langsung menawarkan tindak lanjut', (
      tester,
    ) async {
      await pumpChecklist(tester, _facility('KOLAM-01'));
      expect(find.text('Belum dikerjakan'), findsOneWidget);
      await press(tester, 'Simpan');
      expect(
        find.text('Pilih kondisi untuk: Kejernihan dan kebersihan air.'),
        findsOneWidget,
      );
      expect(repo.checks, isEmpty);

      await press(tester, 'Kotor');
      await press(tester, 'Simpan');
      await tester.pumpAndSettle();
      expect(repo.checks.single.$1, 1);
      expect(repo.checks.single.$2, {'air': 'buruk'});
      expect(
        find.text('Sudah dikerjakan oleh Uji pukul 08.05'),
        findsOneWidget,
      );
      expect(find.text('Tindakan Pembersihan Kolam'), findsOneWidget);

      await press(tester, 'Simpan tindak lanjut');
      expect(find.text('Tuliskan tindakan yang dilakukan.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'Kolam dikuras');
      await press(tester, 'Simpan tindak lanjut');
      await tester.pumpAndSettle();
      expect(repo.followups, [(7, 'Kolam dikuras', true)]);
    });

    testWidgets('sudah dikerjakan tanpa temuan: hanya catatan tambahan', (
      tester,
    ) async {
      await pumpChecklist(
        tester,
        _facility('KOLAM-01', status: 'done', done: _log(ok: true)),
      );
      expect(find.text('Simpan'), findsNothing);
      expect(find.text('Masalah sudah selesai ditangani'), findsNothing);
      await tester.enterText(find.byType(TextField), 'Air ditambah');
      await press(tester, 'Simpan tindak lanjut');
      await tester.pumpAndSettle();
      expect(repo.followups, [(7, 'Air ditambah', false)]);
    });

    testWidgets('daftar hari ini: siapa sudah mengerjakan, ketuk untuk mengisi', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(360, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      repo = _FakeRepo()
        ..today = ChecklistToday([
          _facility('KOLAM-01', issue: _log(ok: false)),
          _facility('GENSET-01', status: 'done', done: _log(ok: true)),
        ]);
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stockRepositoryProvider.overrideWithValue(repo),
            secureStoreProvider.overrideWithValue(store),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: const ChecklistTodayScreen(),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('1 dari 2 sudah dikerjakan'), findsOneWidget);
      expect(find.text('1 belum dikerjakan'), findsOneWidget);
      expect(find.text('Perlu tindak lanjut'), findsOneWidget);
      expect(
        find.text('Sudah dikerjakan oleh Uji pukul 08.05'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Belum dikerjakan'));
      await tester.pumpAndSettle();
      expect(find.text('Jadwal: Setiap hari'), findsOneWidget);

      // Lembar ditutup: daftar dimuat ulang supaya nama pengerja terbaru tampil.
      final loads = repo.todayLoads;
      Navigator.of(tester.element(find.byType(ChecklistSheet))).pop();
      await tester.pumpAndSettle();
      expect(repo.todayLoads, loads + 1);
    });

    testWidgets('hitungan genset diteruskan saat lembar dibuka lagi', (
      tester,
    ) async {
      store.start = DateTime.now().subtract(const Duration(minutes: 12));
      await pumpChecklist(tester, _facility('GENSET-01', status: 'optional'));
      expect(find.text('Di luar jadwal rutin (insidentil)'), findsOneWidget);
      await press(tester, 'Simpan');
      expect(
        find.text('Hentikan dulu hitungan waktu pemanasan.'),
        findsOneWidget,
      );
      await tester.tap(find.textContaining('Berhenti 12:'));
      await tester.pump();
      expect(store.start, isNull);
      await press(tester, 'Simpan');
      await tester.pumpAndSettle();
      expect(repo.checks.single.$2, {'durasi': '12'});
    });

    testWidgets('beberapa aksi: pilih dulu; aksi bersama bisa diikuti', (
      tester,
    ) async {
      final bersih = {
        ..._action('KOLAM-01', status: 'done', done: _log(ok: true)),
        'id': 5,
        'name': 'Pengurasan Kolam',
        'schedule_type': 'incidental',
        'schedule_text': 'Sewaktu-waktu, bila dibutuhkan',
        'allow_collaborative': true,
        'can_join': true,
        'can_check': false,
      };
      await pumpChecklist(tester, _facility('KOLAM-01', more: [bersih]));
      expect(find.text('Pilih aksi'), findsOneWidget);
      expect(find.text('Cek Air Kolam'), findsOneWidget);

      await press(tester, 'Pengurasan Kolam');
      await tester.pumpAndSettle();
      expect(
        find.text('Sudah dikerjakan oleh Uji pukul 08.05'),
        findsOneWidget,
      );
      await press(tester, 'Saya ikut mengerjakan');
      await tester.pumpAndSettle();
      expect(repo.joins, [7]);
    });
  });

  testWidgets('lembar ambil: batch kedaluwarsa diberi peringatan', (
    tester,
  ) async {
    await pumpSheet(tester, _batch(expired: true));
    expect(find.text('Kedaluwarsa sejak'), findsOneWidget);
    expect(find.textContaining('melewati tanggal kedaluwarsa'), findsOneWidget);
  });

  testWidgets('riwayat: ringkasan per barang, Scan Cepat, batalkan', (
    tester,
  ) async {
    final repo = _FakeRepo();
    final now = DateTime.now();
    final history = StockHistory(
      total: 3,
      summary: const [
        StockSummaryRow(
          item: 'Reagen HIV Rapid',
          total: 3,
          times: 2,
          unit: 'Test',
        ),
      ],
      items: [
        StockHistoryItem(
          id: 11,
          item: 'Reagen HIV Rapid',
          quantity: 1,
          at: now,
          unit: 'Test',
          batchNumber: 'B-001',
          notes: 'Scan Cepat',
          quick: true,
          undoUntil: now.add(const Duration(minutes: 9)),
        ),
        StockHistoryItem(
          id: 10,
          item: 'Reagen HIV Rapid',
          quantity: 2,
          at: now.subtract(const Duration(hours: 1)),
          unit: 'Test',
          notes: 'Pemeriksaan VCT',
        ),
      ],
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          stockRepositoryProvider.overrideWithValue(repo),
          stockHistoryProvider.overrideWith((ref, m) async => history),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: const StockHistoryScreen(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('3 unit dari 1 barang'), findsOneWidget);
    expect(find.text('3 Test · 2×'), findsOneWidget);
    expect(find.text('Scan Cepat'), findsOneWidget);
    expect(find.textContaining('Pemeriksaan VCT'), findsOneWidget);
    // Hanya pengambilan 10 menit terakhir yang bisa dibatalkan.
    expect(find.text('Batalkan'), findsOneWidget);

    await tester.tap(find.text('Batalkan'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Batalkan pengambilan'));
    await tester.pumpAndSettle();
    expect(repo.undone, [11]);
  });

  group('layar scan (kamera diganti tes)', () {
    late _FakeRepo repo;
    late void Function(BarcodeCapture) detect;
    late DateTime now;
    var beeps = 0;

    Future<void> pumpScreen(WidgetTester tester, {required bool quick}) async {
      tester.view.physicalSize = const Size(720, 1280);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.reset);
      repo = _FakeRepo();
      now = DateTime(2026, 10, 21, 9);
      beeps = 0;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            stockRepositoryProvider.overrideWithValue(repo),
            secureStoreProvider.overrideWithValue(_Store(quick)),
          ],
          child: MaterialApp(
            theme: AppTheme.light(),
            home: StockScanScreen(
              debugScanner: (onDetect) {
                detect = onDetect;
                return const ColoredBox(color: Colors.black);
              },
              debugBeep: () => beeps++,
              debugNow: () => now,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets(
      'Scan Cepat: langsung -1, QR yang masih di bingkai tidak dihitung lagi',
      (tester) async {
        await pumpScreen(tester, quick: true);
        expect(find.text('Scan Cepat'), findsOneWidget);

        detect(_capture('qr-a'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));
        expect(repo.takes, [(1, null, true)]);
        expect(beeps, 1);
        expect(find.text('Diambil di sesi ini: 1 unit'), findsOneWidget);
        expect(find.text('Reagen HIV Rapid'), findsOneWidget);

        // Masih terlihat terus: tidak dihitung lagi.
        now = now.add(const Duration(milliseconds: 300));
        detect(_capture('qr-a'));
        await tester.pump(const Duration(milliseconds: 100));
        expect(repo.takes, hasLength(1));

        // Keluar bingkai (bingkai dilepas) lalu diarahkan lagi: dihitung.
        await tester.pump(const Duration(milliseconds: 600));
        now = now.add(const Duration(seconds: 2));
        detect(_capture('qr-a'));
        await tester.pump(const Duration(milliseconds: 300));
        expect(repo.takes, hasLength(2));
        expect(beeps, 2);
        expect(find.text('Diambil di sesi ini: 2 unit'), findsOneWidget);

        await tester.tap(find.text('Batalkan'));
        await tester.pump(const Duration(milliseconds: 300));
        expect(repo.undone, [11]);
        expect(find.text('Diambil di sesi ini: 1 unit'), findsOneWidget);
        await tester.pump(const Duration(seconds: 5));
      },
    );

    testWidgets('mode biasa: QR terbaca membuka lembar ambil', (tester) async {
      await pumpScreen(tester, quick: false);
      detect(_capture('qr-b'));
      await tester.pumpAndSettle();
      expect(repo.scanned, ['qr-b']);
      expect(repo.takes, isEmpty);
      expect(find.text('Ambil 1 Test'), findsOneWidget);

      await tester.tap(find.text('Ambil 1 Test'));
      await tester.pumpAndSettle();
      expect(repo.takes, [(1, null, false)]);
      expect(find.text('Diambil di sesi ini: 1 unit'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    for (final quick in [false, true]) {
      testWidgets(
        'QR aset membuka catatan perawatan, stok tidak berkurang (Scan Cepat: $quick)',
        (tester) async {
          await pumpScreen(tester, quick: quick);
          detect(_capture('AC-02'));
          await tester.pumpAndSettle();
          expect(find.text('AC (Pendingin Ruangan)'), findsOneWidget);
          expect(find.text('Ruang Sampling'), findsOneWidget);
          expect(find.text('1 Des 2026, kalibrasi, oleh Uji'), findsOneWidget);

          // Tanpa keterangan: belum dikirim.
          await tester.ensureVisible(find.text('Simpan catatan'));
          await tester.tap(find.text('Simpan catatan'));
          await tester.pump();
          expect(
            find.text('Tuliskan pekerjaan yang dilakukan.'),
            findsOneWidget,
          );
          expect(repo.maintained, isEmpty);

          await tester.tap(find.text('Perbaikan'));
          await tester.enterText(find.byType(TextField), 'Ganti kapasitor');
          await tester.ensureVisible(find.text('Simpan catatan'));
          await tester.tap(find.text('Simpan catatan'));
          await tester.pumpAndSettle();
          expect(repo.maintained, [('AC-02', 'repair', 'Ganti kapasitor')]);
          expect(repo.takes, isEmpty);
          expect(find.text('Perawatan AC-02 tercatat.'), findsOneWidget);
          await tester.pump(const Duration(seconds: 5));
        },
      );
    }

    testWidgets('QR fasilitas membuka checklist walau Scan Cepat aktif', (
      tester,
    ) async {
      await pumpScreen(tester, quick: true);
      repo.facility = _facility('KOLAM-01');
      detect(_capture('https://contoh.test/scan/asset/KOLAM-01'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Bersih'));
      await tester.pump();
      await tester.ensureVisible(find.text('Simpan'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Simpan'));
      await tester.pumpAndSettle();
      expect(repo.takes, isEmpty);
      expect(repo.checks.single.$2, {'air': 'baik'});
      expect(find.text('Aksi KOLAM-01 tersimpan.'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
    });

    testWidgets('tanda tanya menjelaskan Scan Cepat', (tester) async {
      await pumpScreen(tester, quick: false);
      await tester.tap(find.bySemanticsLabel('Tentang Scan Cepat'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(
        find.textContaining('langsung mengurangi stok 1 unit'),
        findsWidgets,
      );
      await tester.pump(const Duration(seconds: 11));
    });
  });
}
