import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/app/theme/app_theme.dart';
import 'package:matrix/core/api/api_client.dart';
import 'package:matrix/core/storage/secure_store.dart';
import 'package:matrix/features/stock/data/stock_repository.dart';
import 'package:matrix/features/stock/ui/room_screens.dart';

/// Cek aset ruangan: daftar ruangan dengan pencarian, isi ruangan dengan yang perlu dicek di atas.
class _Repo extends StockRepository {
  _Repo() : super(ApiClient(SecureStore()));

  @override
  Future<List<RoomInfo>> rooms() async => [
    RoomInfo.fromJson({'code': 'RG01', 'name': 'Ruang Kepala UPTD LABKESDA', 'assets_count': 3}),
    RoomInfo.fromJson({'code': 'RG02', 'name': 'Ruang Tata Usaha Lantai 1', 'floor': 'Lantai 1', 'assets_count': 2}),
  ];

  @override
  Future<RoomInfo> room(String code) async => RoomInfo.fromJson({
    'code': code,
    'name': 'Ruang Tata Usaha Lantai 1',
    'summary': {'assets': 2, 'pending': 1, 'issues': 0},
    'assets': [
      {'code': 'AC-01', 'name': 'AC Ruang TU', 'category': 'Sarana Prasarana', 'status': 'active', 'qr_url': 'https://x/scan/asset/AC-01', 'actions': []},
      {
        'code': 'PRINTER-01', 'name': 'Printer L121', 'category': 'Elektronik & IT', 'status': 'active', 'qr_url': 'https://x/scan/asset/PRINTER-01',
        'actions': [{'name': 'Pengecekan CPU', 'status': 'pending', 'has_issue': false}],
      },
    ],
  });
}

Future<void> _pump(WidgetTester t, Widget home) async {
  await t.pumpWidget(
    ProviderScope(
      overrides: [stockRepositoryProvider.overrideWithValue(_Repo())],
      child: MaterialApp(theme: AppTheme.light(), home: home),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  test('data ruangan dari server: ringkasan, aset, dan yang perlu dikerjakan', () async {
    final r = await _Repo().room('RG02');
    expect(r.pending, 1);
    expect(r.assets.length, 2);
    expect(r.assets.last.needsWork, isTrue);
    expect(r.assets.first.needsWork, isFalse);
    expect(r.assets.last.actions.single.label, 'Belum dicek');
  });

  testWidgets('daftar ruangan bisa dicari dan membuka isi ruangan', (t) async {
    await _pump(t, const RoomListScreen());
    expect(find.text('Ruang Kepala UPTD LABKESDA'), findsOneWidget);
    expect(find.text('RG02 · 2 aset · Lantai 1'), findsOneWidget);

    await t.enterText(find.byType(TextField), 'tata');
    await t.pumpAndSettle();
    expect(find.text('Ruang Kepala UPTD LABKESDA'), findsNothing);

    await t.tap(find.text('Ruang Tata Usaha Lantai 1'));
    await t.pumpAndSettle();
    expect(find.text('2 aset, 1 belum dicek hari ini'), findsOneWidget);
    expect(find.text('Pengecekan CPU: Belum dicek'), findsOneWidget);
    expect(find.text('Tanpa aksi rutin; ketuk untuk mencatat perawatan.'), findsOneWidget);
    // Yang perlu dikerjakan tampil di atas.
    expect(t.getTopLeft(find.text('Printer L121')).dy, lessThan(t.getTopLeft(find.text('AC Ruang TU')).dy));
  });
}
