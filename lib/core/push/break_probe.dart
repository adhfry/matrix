import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';

import '../api/api_client.dart';
import '../storage/secure_store.dart';

/// Cek lokasi istirahat dari server (pesan data FCM 'break_probe', tanpa
/// notifikasi). Dikirim hanya di jendela istirahat kepada pegawai yang sudah
/// check-in tetapi belum istirahat. MATRIX menjawab posisi saat itu sekali;
/// server menghitung jarak ke Labkesda (koordinat tidak disimpan) dan bila
/// dua kali terbukti di luar radius, istirahat dimulai otomatis.
bool isBreakProbe(Map<String, dynamic> data) => data['type'] == 'break_probe';

Future<void> answerBreakProbe(
  Map<String, dynamic> data, {
  ApiClient? api,
}) async {
  final probe = '${data['probe'] ?? ''}';
  if (probe.isEmpty) return;
  final body = <String, dynamic>{'probe': probe};
  try {
    final perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      body['error'] = 'denied';
    } else if (!await Geolocator.isLocationServiceEnabled()) {
      body['error'] = 'gps_off';
    } else {
      // Hemat daya dulu (jaringan/Wi-Fi); GPS akurat hanya untuk konfirmasi
      // dari server atau bila hasil pertama kurang akurat.
      final precise = data['precise'] == '1';
      var p = await _position(
        precise ? LocationAccuracy.high : LocationAccuracy.medium,
      );
      if (!precise && p.accuracy > 60) {
        p = await _position(LocationAccuracy.high);
      }
      body.addAll({
        'lat': p.latitude,
        'long': p.longitude,
        'accuracy': p.accuracy,
        'mocked': p.isMocked,
      });
    }
  } catch (e) {
    debugPrint('[istirahat] lokasi gagal: $e');
    body['error'] = 'failed';
  }
  try {
    await (api ?? ApiClient(SecureStore())).post(
      '${ApiClient.prefix}/attendance/break-probe',
      data: body,
    );
  } catch (e) {
    debugPrint('[istirahat] kirim jawaban gagal: $e');
  }
}

Future<Position> _position(LocationAccuracy accuracy) =>
    Geolocator.getCurrentPosition(
      locationSettings: LocationSettings(
        accuracy: accuracy,
        timeLimit: const Duration(seconds: 25),
      ),
    );
