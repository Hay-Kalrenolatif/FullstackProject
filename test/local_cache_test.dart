/// Uji cache lokal (Hive) — jalur yang dipakai perangkat saat offline.
///
/// Cache ini bukan sumber kebenaran, tapi kalau salah, pengguna offline
/// melihat data yang sudah dihapus dari cloud atau kehilangan kolom. Dua
/// sifat yang dijaga di sini: `replaceAll` menimpa **penuh** (bukan merge),
/// dan baris yang ditulis bisa dibaca kembali sebagai model.
library;

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_ce_flutter/hive_ce_flutter.dart';
import 'package:sibal/models/asset_enums.dart';
import 'package:sibal/models/assets.dart';
import 'package:sibal/services/local_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;

  setUpAll(() async {
    dir = Directory.systemTemp.createTempSync('sibal_cache_');
    // `Hive.initFlutter()` meminta direktori lewat path_provider. Di `flutter
    // test` tidak ada plugin, jadi channel-nya dijawab dengan direktori temp.
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => dir.path,
    );
    await LocalCache.instance.init();
  });

  tearDownAll(() async {
    await Hive.close();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      null,
    );
  });

  final cache = LocalCache.instance;

  test('replaceAll menimpa penuh: baris yang hilang dari cloud tidak tersisa',
      () async {
    await cache.replaceAll(CacheKind.pcs, [
      {'id': 'p1', 'codename': 'PC-01'},
      {'id': 'p2', 'codename': 'PC-02'},
    ]);
    expect(cache.read(CacheKind.pcs).map((r) => r['id']),
        unorderedEquals(['p1', 'p2']));

    await cache.replaceAll(CacheKind.pcs, [
      {'id': 'p1', 'codename': 'PC-01'},
    ]);
    final rows = cache.read(CacheKind.pcs);
    expect(rows.length, 1,
        reason: 'merge akan menyisakan PC-02 yang sudah purnatugas');
    expect(rows.single['codename'], 'PC-01');
  });

  test('kunci baris memakai id, atau lab_id untuk view statistik', () async {
    await cache.replaceAll(CacheKind.stats, [
      {'lab_id': 'l1', 'code': 'LAB1'},
      {'code': 'tanpa-id'}, // tidak punya id maupun lab_id: dilewati
    ]);
    final rows = cache.read(CacheKind.stats);
    expect(rows.length, 1);
    expect(rows.single['lab_id'], 'l1');
  });

  test('baris cache bisa dibaca kembali sebagai model, bukan Map liar',
      () async {
    await cache.replaceAll(CacheKind.pcs, [
      {
        'id': 'p1',
        'lab_id': 'l1',
        'codename': 'PC-01',
        'processor': 'i5',
        'ram': '8 GB',
        'status': 'baik',
        'is_active': true,
      },
    ]);
    final pc = PcAsset.fromRow(cache.read(CacheKind.pcs).single);
    expect(pc.codename, 'PC-01');
    expect(pc.status, AssetStatus.baik);
    expect(pc.isActive, true);
  });

  test('markSynced menyimpan waktu sinkron terakhir', () async {
    expect(cache.lastSyncedAt, isNull);
    await cache.markSynced();
    expect(cache.lastSyncedAt, isNotNull);
    expect(cache.lastSyncedAt!.isUtc, true);
    expect(
        cache.lastSyncedAt!.difference(DateTime.now().toUtc()).inMinutes.abs(),
        lessThan(1));
  });

  test('clearAll menghapus semua box dan metadata (dipakai saat logout)',
      () async {
    await cache.replaceAll(CacheKind.pcs, [
      {'id': 'p1'},
    ]);
    await cache.replaceAll(CacheKind.labs, [
      {'id': 'l1'},
    ]);
    await cache.markSynced();

    await cache.clearAll();
    for (final kind in CacheKind.values) {
      expect(cache.read(kind), isEmpty,
          reason: 'box ${kind.name} harus kosong');
    }
    expect(cache.lastSyncedAt, isNull);
  });
}
