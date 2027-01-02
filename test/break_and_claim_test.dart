import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:matrix/app/theme/app_theme.dart';
import 'package:matrix/core/clock.dart';
import 'package:matrix/features/attendance/data/attendance_models.dart';
import 'package:matrix/features/attendance/ui/break_card.dart';
import 'package:matrix/features/kinerja/data/kinerja_repository.dart';
import 'package:matrix/features/kinerja/ui/jaspel_claim_flow.dart';

/// Istirahat 2 sesi (config server) dan alur klaim jaspel S&K -> tanda tangan.
Map<String, dynamic> _config({Map<String, dynamic>? brk, int bank = 0}) => {
  'user': {'name': 'Uji', 'attendance_mode': 'Fixed'},
  'next_action': 'CHECK_OUT',
  'can_attend': {'allowed': true},
  'current_time': '2027-01-04 12:10:00',
  'break': brk,
  'time_bank': {'month_seconds': bank},
};

class _FakeRepo extends Fake implements KinerjaRepository {
  int claims = 0;

  @override
  Future<({String title, List<String> items, String version})>
  claimTerms() async => (
    title: 'Syarat dan Ketentuan Klaim Jaspel',
    items: List.generate(7, (i) => 'Poin ketentuan nomor ${i + 1}.'),
    version: 'v1',
  );

  @override
  Future<String> claim(
    int payrollId, {
    required Uint8List signature,
    required String termsVersion,
  }) async {
    claims++;
    return 'ok';
  }
}

Future<void> _pumpCard(WidgetTester tester, BreakInfo info) =>
    tester.pumpWidget(
      ProviderScope(
        overrides: [
          clockProvider.overrideWith(
            (ref) => Stream.value(DateTime(2027, 1, 4, 13, 0)),
          ),
        ],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: BreakCard(info: info),
          ),
        ),
      ),
    );

void main() {
  setUpAll(() => initializeDateFormatting('id_ID'));

  test(
    'config: next_action tetap CHECK_OUT, tombol istirahat dari break.action',
    () {
      final start = AttendanceConfig.fromJson(
        _config(
          brk: {
            'duration_minutes': 90,
            'window_start': '11:00',
            'window_end': '13:00',
            'window_open': true,
            'state': 'none',
            'action': 'BREAK_START',
          },
          bank: 5400,
        ),
      );
      expect(start.isCheckOut, isTrue); // APK lama tetap bisa absen
      expect(start.isBreakStart, isTrue);
      expect(start.isBreakEnd, isFalse);

      final plain = AttendanceConfig.fromJson(_config());
      expect(plain.breakInfo, isNull);
      expect(plain.isBreakStart, isFalse);
    },
  );

  testWidgets('sedang istirahat: hitung mundur sampai jam kembali', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      BreakInfo.fromJson({
        'duration_minutes': 90,
        'window_start': '11:00',
        'window_end': '13:00',
        'state': 'on_break',
        'action': 'BREAK_END',
        'break_out_at': '2027-01-04 12:00:00',
        'return_by': '2027-01-04 13:30:00',
      }),
    );
    await tester.pump();
    expect(find.text('Sedang istirahat'), findsOneWidget);
    expect(find.text('00:30:00'), findsOneWidget);
    expect(find.text('kembali 13.30'), findsOneWidget);
    expect(find.textContaining('Bank waktu'), findsNothing);
  });

  testWidgets('istirahat otomatis karena di luar area Labkesda', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      BreakInfo.fromJson({
        'duration_minutes': 90,
        'window_start': '11:00',
        'window_end': '13:00',
        'state': 'on_break',
        'break_out_at': '2027-01-04 12:10:00',
        'return_by': '2027-01-04 13:40:00',
        'auto_started': true,
      }),
    );
    await tester.pump();
    expect(find.textContaining('Dimulai otomatis 12.10'), findsOneWidget);
  });

  testWidgets('jendela tutup tanpa istirahat: Tidak Beristirahat', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      BreakInfo.fromJson({
        'duration_minutes': 90,
        'window_start': '11:00',
        'window_end': '13:00',
        'state': 'none',
        'skipped': true,
      }),
    );
    await tester.pump();
    expect(find.textContaining('Tidak Beristirahat'), findsOneWidget);
  });

  testWidgets('selesai lebih cepat: tanpa menyebut bank waktu', (
    tester,
  ) async {
    await _pumpCard(
      tester,
      BreakInfo.fromJson({
        'duration_minutes': 90,
        'window_start': '11:00',
        'window_end': '13:00',
        'state': 'done',
        'break_out_at': '2027-01-04 12:00:00',
        'break_in_at': '2027-01-04 13:00:00',
      }),
    );
    await tester.pump();
    expect(find.textContaining('(1 jam)'), findsOneWidget);
    expect(find.textContaining('bank waktu'), findsNothing);
  });

  testWidgets('klaim: S&K wajib dicentang di akhir, lalu layar tanda tangan', (
    tester,
  ) async {
    final repo = _FakeRepo();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [kinerjaRepositoryProvider.overrideWithValue(repo)],
        child: MaterialApp(
          theme: AppTheme.light(),
          home: Consumer(
            builder: (context, ref, _) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => startJaspelClaim(
                    context,
                    ref,
                    payrollId: 1,
                    month: DateTime(2026, 12),
                    amount: 1500000,
                  ),
                  child: const Text('Klaim'),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Klaim'));
    await tester.pumpAndSettle();
    expect(find.text('Syarat dan Ketentuan Klaim Jaspel'), findsOneWidget);
    final next = find.widgetWithText(
      FilledButton,
      'Centang persetujuan di akhir',
    );
    expect(tester.widget<FilledButton>(next).onPressed, isNull);

    final box = find.byType(CheckboxListTile);
    await tester.scrollUntilVisible(
      box,
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(box);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Selanjutnya'));
    await tester.pumpAndSettle();

    expect(find.text('Tanda tangan pencairan'), findsOneWidget);
    expect(repo.claims, 0); // belum tanda tangan, belum terkirim
  });
}
