import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../app/theme/tokens.dart';
import '../../../core/widgets/mx.dart';
import '../data/stock_repository.dart';
import 'asset_sheet.dart';
import 'checklist_sheet.dart';

/// Cek aset ruangan: pilih ruangan (atau pindai QR ruangan), lihat aset yang
/// ada di sana dan yang belum dicek hari ini, lalu ketuk aset untuk mengisinya.
class RoomListScreen extends ConsumerStatefulWidget {
  const RoomListScreen({super.key});

  @override
  ConsumerState<RoomListScreen> createState() => _RoomListScreenState();
}

class _RoomListScreenState extends ConsumerState<RoomListScreen> {
  final _search = TextEditingController();
  String _q = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(roomsProvider);
    final c = context.mx;
    return Scaffold(
      appBar: AppBar(title: const Text('Cek aset ruangan')),
      body: async.when(
        loading: () => StateView.loading('Memuat ruangan…'),
        error: (e, _) => StateView.error(e, onRetry: () => ref.invalidate(roomsProvider)),
        data: (all) {
          final q = _q.trim().toLowerCase();
          final list = q.isEmpty
              ? all
              : all.where((r) => '${r.code} ${r.name} ${r.floor ?? ''}'.toLowerCase().contains(q)).toList();
          return RefreshIndicator(
            onRefresh: () => ref.refresh(roomsProvider.future),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(Sp.gutter, Sp.sm, Sp.gutter, Sp.xxl),
              children: [
                TextField(
                  controller: _search,
                  onChanged: (v) => setState(() => _q = v),
                  textInputAction: TextInputAction.search,
                  decoration: InputDecoration(
                    hintText: 'Cari ruangan atau kode (RG01)',
                    prefixIcon: const Icon(Icons.search_rounded),
                    suffixIcon: _q.isEmpty
                        ? null
                        : IconButton(
                            tooltip: 'Hapus pencarian',
                            icon: const Icon(Icons.close_rounded),
                            onPressed: () => setState(() {
                              _search.clear();
                              _q = '';
                            }),
                          ),
                  ),
                ),
                const SizedBox(height: Sp.md),
                if (all.isEmpty)
                  StateView.empty(
                    icon: Icons.meeting_room_outlined,
                    title: 'Belum ada ruangan',
                    message: 'Ruangan ditambahkan admin di SiLAKES (Daftar Aset > Ruangan & QR).',
                  )
                else if (list.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: Sp.xl),
                    child: Text('Tidak ada ruangan yang cocok.', textAlign: TextAlign.center, style: context.text.bodyMedium?.copyWith(color: c.inkMuted)),
                  ),
                for (final r in list)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Sp.sm),
                    child: MxCard(
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute<void>(builder: (_) => RoomAssetsScreen(code: r.code, name: r.name)),
                      ),
                      padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
                      semanticLabel: '${r.name}, ${r.assetsCount} aset',
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(r.name, style: context.text.titleSmall),
                                Text(
                                  '${r.code} · ${r.assetsCount} aset${r.floor != null ? ' · ${r.floor}' : ''}',
                                  style: context.text.bodySmall?.copyWith(color: c.inkMuted),
                                ),
                              ],
                            ),
                          ),
                          Icon(Icons.chevron_right_rounded, color: c.inkMuted),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Isi satu ruangan: aset aktif, yang perlu dikerjakan hari ini di atas.
class RoomAssetsScreen extends ConsumerWidget {
  const RoomAssetsScreen({super.key, required this.code, this.name});
  final String code;
  final String? name;

  Future<void> _open(BuildContext context, WidgetRef ref, RoomAssetInfo a) async {
    try {
      final target = await ref.read(stockRepositoryProvider).scan(a.qrUrl);
      if (!context.mounted || target is! AssetTarget) return;
      final asset = target.asset;
      if (asset.actions.isNotEmpty) {
        final message = await showChecklistSheet(context, asset: asset);
        if (message != null && context.mounted) showMxSnack(context, message, tone: Tone.ok);
      } else {
        final res = await showAssetSheet(context, asset: asset);
        if (res != null && context.mounted) showMxSnack(context, 'Perawatan ${res.code} tercatat.', tone: Tone.ok);
      }
    } catch (e) {
      if (context.mounted) showMxSnack(context, '$e', tone: Tone.alert);
    } finally {
      ref.invalidate(roomProvider(code));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final async = ref.watch(roomProvider(code));
    final c = context.mx;
    return Scaffold(
      appBar: AppBar(title: Text(async.value?.name ?? name ?? 'Ruangan')),
      body: async.when(
        loading: () => StateView.loading('Memuat aset ruangan…'),
        error: (e, _) => StateView.error(e, onRetry: () => ref.invalidate(roomProvider(code))),
        data: (room) {
          final assets = [...room.assets]..sort((x, y) {
              final w = (y.needsWork ? 1 : 0) - (x.needsWork ? 1 : 0);
              return w != 0 ? w : x.code.compareTo(y.code);
            });
          final summary = [
            '${room.assets.length} aset',
            if (room.pending > 0) '${room.pending} belum dicek hari ini',
            if (room.issues > 0) '${room.issues} temuan terbuka',
          ].join(', ');
          return RefreshIndicator(
            onRefresh: () => ref.refresh(roomProvider(code).future),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(Sp.gutter, Sp.sm, Sp.gutter, Sp.xxl),
              children: [
                MxCard(
                  semanticLabel: '${room.name}, $summary',
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(room.code, style: context.text.labelMedium?.copyWith(color: c.inkMuted)),
                      Text(room.name, style: context.text.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                      if (room.floor != null) Text(room.floor!, style: context.text.bodySmall?.copyWith(color: c.inkMuted)),
                      const SizedBox(height: Sp.xs),
                      Text(summary, style: context.text.bodySmall),
                    ],
                  ),
                ),
                const SizedBox(height: Sp.lg),
                if (assets.isEmpty)
                  StateView.empty(
                    icon: Icons.inventory_2_outlined,
                    title: 'Belum ada aset di ruangan ini',
                    message: 'Admin bisa memindahkan aset ke ruangan ini dari Daftar Aset SiLAKES.',
                  ),
                for (final a in assets)
                  Padding(
                    padding: const EdgeInsets.only(bottom: Sp.sm),
                    child: MxCard(
                      onTap: () => _open(context, ref, a),
                      padding: const EdgeInsets.symmetric(horizontal: Sp.lg, vertical: Sp.md),
                      semanticLabel: '${a.name}, ${a.actions.isEmpty ? 'tanpa aksi rutin' : a.actions.map((x) => '${x.name} ${x.label}').join(', ')}',
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(a.name, style: context.text.titleSmall),
                                Text(
                                  '${a.code} · ${a.category}${a.inRepair ? ' · dalam perbaikan' : ''}',
                                  style: context.text.bodySmall?.copyWith(color: c.inkMuted),
                                ),
                                const SizedBox(height: Sp.xs),
                                if (a.actions.isEmpty)
                                  Text('Tanpa aksi rutin; ketuk untuk mencatat perawatan.', style: context.text.labelMedium?.copyWith(color: c.inkMuted))
                                else
                                  for (final x in a.actions)
                                    Text(
                                      '${x.name}: ${x.label}${x.doneBy != null ? ' (${x.doneBy})' : ''}${x.hasIssue ? ', ada temuan' : ''}',
                                      style: context.text.labelMedium?.copyWith(
                                        color: x.status == 'done'
                                            ? c.primary
                                            : (x.status == 'pending' || x.status == 'needed' || x.hasIssue)
                                                ? c.pending
                                                : c.inkMuted,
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
              ],
            ),
          );
        },
      ),
    );
  }
}
