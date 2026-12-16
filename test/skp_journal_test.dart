import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:matrix/app/theme/app_theme.dart';
import 'package:matrix/core/api/api_client.dart';
import 'package:matrix/core/storage/secure_store.dart';
import 'package:matrix/features/skp/data/skp_journal_repository.dart';
import 'package:matrix/features/skp/ui/skp_journal_screen.dart';

class _Repo extends SkpJournalRepository {
  _Repo() : super(ApiClient(SecureStore()));
  final confirmed = <List<int>>[];
  final dismissed = <int>[];
  var list = [
    SkpDraft.fromJson({'id': 1, 'date': '2026-12-14', 'description': 'Pemeriksaan laboratorium klinik sebagai ATLM', 'volume': 12, 'unit': 'Sampel', 'duration': 36, 'rhk': 'Pelayanan pemeriksaan', 'counts_target': true}),
    SkpDraft.fromJson({'id': 2, 'date': '2026-12-14', 'description': 'Validasi hasil', 'volume': 5, 'unit': 'Hasil', 'duration': 15, 'rhk': 'Pelayanan pemeriksaan', 'counts_target': false}),
    SkpDraft.fromJson({'id': 3, 'date': '2026-11-28', 'description': 'Input hasil', 'volume': 3, 'unit': 'Hasil', 'duration': 9, 'locked': 'Jurnal 28 November 2026 terkunci karena penilaian Bulan November 2026 sudah disetujui.'}),
  ];

  @override
  Future<List<SkpDraft>> pending({int days = 14}) async => list;

  @override
  Future<String> confirm(List<int> ids) async {
    confirmed.add(ids);
    list = list.where((d) => !ids.contains(d.id)).toList();
    return '${ids.length} kegiatan masuk jurnal SKP.';
  }

  @override
  Future<String> dismiss(int id) async {
    dismissed.add(id);
    list = list.where((d) => d.id != id).toList();
    return 'Kegiatan tidak dimasukkan ke jurnal.';
  }
}

Future<_Repo> _open(WidgetTester t) async {
  await initializeDateFormatting('id_ID');
  final repo = _Repo();
  await t.pumpWidget(
    ProviderScope(
      overrides: [skpJournalRepositoryProvider.overrideWithValue(repo)],
      child: MaterialApp(theme: AppTheme.light(), home: const SkpJournalScreen()),
    ),
  );
  await t.pumpAndSettle();
  return repo;
}

void main() {
  testWidgets('daftar per hari; draf terkunci tanpa tombol; Benar semua hanya yang terbuka', (t) async {
    final repo = await _open(t);
    expect(find.text('Pemeriksaan laboratorium klinik sebagai ATLM, 12 sampel'), findsOneWidget);
    expect(find.text('Tercatat, tetapi tidak menambah angka target'), findsOneWidget);
    expect(find.textContaining('terkunci karena penilaian'), findsOneWidget);
    expect(find.text('Benar'), findsNWidgets(2));

    await t.tap(find.text('Benar semua (2)'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Benar semua'));
    await t.pumpAndSettle();
    expect(repo.confirmed, [
      [1, 2],
    ]);
    expect(find.text('2 kegiatan masuk jurnal SKP.'), findsOneWidget);
  });

  testWidgets('Bukan saya minta konfirmasi dulu', (t) async {
    final repo = await _open(t);
    await t.tap(find.text('Bukan saya').first);
    await t.pumpAndSettle();
    expect(repo.dismissed, isEmpty);
    await t.tap(find.text('Ya, bukan saya'));
    await t.pumpAndSettle();
    expect(repo.dismissed, [1]);
  });
}
