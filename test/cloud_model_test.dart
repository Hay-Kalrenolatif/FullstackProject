/// Uji model cloud: konvensi login, domain enum, dan round-trip baris.
///
/// Round-trip (`fromRow` → `toJson` → `fromRow`) adalah uji yang menjaga jalur
/// cache: cache Hive menyimpan hasil `toJson`, jadi kalau satu kunci tertulis
/// beda dari yang dibaca, perangkat offline akan menampilkan data rusak — dan
/// itu tidak akan ketahuan sampai demo hari-H.
library;

import 'package:flutter_test/flutter_test.dart';
import 'package:sibal/core/app_env.dart';
import 'package:sibal/models/asset_enums.dart';
import 'package:sibal/models/assets.dart';
import 'package:sibal/models/people.dart';
import 'package:sibal/models/row.dart';
import 'package:sibal/models/tickets.dart';

void main() {
  group('AppEnv — konvensi login', () {
    test('username dipetakan ke email sintetis, huruf kecil & trim', () {
      expect(AppEnv.emailForUsername('  Botan_01 '), 'botan_01@sibal.my.id');
      expect(AppEnv.normalizeUsername('Rian.P'), 'rian.p');
    });

    test('domain bukan yang dicadangkan RFC — GoTrue menolaknya saat signup',
        () {
      expect(AppEnv.emailDomain.endsWith('.invalid'), false);
      expect(AppEnv.emailDomain, '@sibal.my.id');
    });

    test('bentuk username sama dengan CHECK profiles_username_shape', () {
      expect(AppEnv.usernameShape.hasMatch('botan'), true);
      expect(AppEnv.usernameShape.hasMatch('a.b-c_1'), true);
      expect(AppEnv.usernameShape.hasMatch('ab'), false); // terlalu pendek
      expect(AppEnv.usernameShape.hasMatch('Botan'), false); // huruf besar
      expect(
          AppEnv.usernameShape.hasMatch('botan!'), false); // karakter terlarang
      expect(AppEnv.usernameShape.hasMatch('a' * 33), false);
    });
  });

  group('Domain enum', () {
    test('label wire sama dengan nilai enum Postgres', () {
      expect(AssetStatus.dalamPengajuan.wire, 'dalam_pengajuan');
      expect(ReportStatus.diproses.wire, 'diproses');
      expect(TargetKind.supportingItem.wire, 'supporting_item');
      // Kategori ini dulu salah ditulis 'perlengkapan' dan baru terbaca saat
      // dieksekusi — uji ini menutup regressinya.
      expect(MaintenanceKind.pelengkapan.wire, 'pelengkapan');
    });

    test('nilai asing tidak lolos diam-diam', () {
      expect(AssetStatus.tryParse('rusak'), AssetStatus.rusak);
      expect(AssetStatus.tryParse('Rusak'), null);
      expect(AssetStatus.tryParse(null), null);
      expect(ReportSeverity.parseOr('tidak-ada'), ReportSeverity.sedang);
    });

    test('himpunan status yang dijaga database', () {
      expect(AssetStatus.rusak.bolehUntukApprove, true);
      expect(AssetStatus.diperiksa.bolehUntukApprove, true);
      expect(AssetStatus.baik.bolehUntukApprove, false);
      expect(AssetStatus.dalamPengajuan.butuhPerhatian, true);
      expect(AssetStatus.purnatugas.butuhPerhatian, false);
      expect(ReportStatus.menunggu.terbuka, true);
      expect(ReportStatus.selesai.terbuka, false);
      expect(MaintenanceStatus.dibatalkan.terbuka, false);
    });
  });

  group('PcAsset round-trip', () {
    final row = <String, dynamic>{
      'id': '00000000-0000-0000-0000-0000000001a1',
      'lab_id': '00000000-0000-0000-0000-000000000001',
      'codename': 'PC-01',
      'processor': 'Intel Core i5-12400',
      'ram': '16 GB DDR4',
      'storage': '512 GB NVMe',
      'gpu': 'Intel UHD 730',
      'mouse_spec': 'Logitech M170',
      'keyboard_spec': 'Logitech K120',
      'status': 'dalam_pengajuan',
      'location': 'Baris depan kiri',
      'notes': 'Monitor kanan',
      'is_active': false,
      'created_at': '2026-11-03T01:00:00+00:00',
      'updated_at': '2026-11-03T02:30:00+00:00',
    };

    test('status dan kolom nullable terbaca apa adanya', () {
      final pc = PcAsset.fromRow(row);
      expect(pc.status, AssetStatus.dalamPengajuan);
      expect(pc.gpu, 'Intel UHD 730');
      expect(pc.notes, 'Monitor kanan');
      expect(pc.isActive, false);
      expect(pc.updatedAt, DateTime.utc(2026, 11, 3, 2, 30));
    });

    test('toJson bisa dibaca kembali (jalur cache Hive)', () {
      final sekali = PcAsset.fromRow(row);
      final dua = PcAsset.fromRow(sekali.toJson());
      // Setiap field dibandingkan, bukan hanya beberapa: salah kunci di
      // `toJson` hanya muncul di perangkat offline, bukan di layar online.
      expect(dua.id, sekali.id);
      expect(dua.labId, sekali.labId);
      expect(dua.codename, sekali.codename);
      expect(dua.processor, sekali.processor);
      expect(dua.ram, sekali.ram);
      expect(dua.storage, sekali.storage);
      expect(dua.gpu, sekali.gpu);
      expect(dua.mouseSpec, sekali.mouseSpec);
      expect(dua.keyboardSpec, sekali.keyboardSpec);
      expect(dua.status, sekali.status);
      expect(dua.location, sekali.location);
      expect(dua.notes, sekali.notes);
      expect(dua.isActive, sekali.isActive);
      expect(dua.createdAt, sekali.createdAt);
      expect(dua.updatedAt, sekali.updatedAt);
      expect(dua.toJson(), equals(sekali.toJson()));
      expect(dua.specLine, contains('Intel Core i5-12400'));
    });
  });

  group('SupportAsset', () {
    test('qty = 0 berarti habis, dan label ikut satuan', () {
      final a = SupportAsset.fromRow(<String, dynamic>{
        'id': 'x',
        'lab_id': 'l',
        'name': 'UPS',
        'category': 'daya',
        'qty': 0,
        'unit': 'unit',
        'status': 'habis',
        'is_active': true,
      });
      expect(a.habis, true);
      expect(a.qtyLabel, '0 unit');
      expect(a.category, SupportCategory.daya);
      expect(a.status, AssetStatus.habis);
    });

    test('round-trip lewat toJson', () {
      final a = SupportAsset.fromRow(<String, dynamic>{
        'id': 'x',
        'lab_id': 'l',
        'name': 'Switch',
        'category': 'jaringan',
        'specifications': '24 port',
        'qty': 2,
        'unit': 'unit',
        'status': 'baik',
        'location': 'Rak',
        'notes': 'tip',
        'is_active': false,
        'created_at': '2026-11-02T01:02:03+00:00',
        'updated_at': '2026-11-03T04:05:06+00:00',
      });
      final b = SupportAsset.fromRow(a.toJson());
      expect(b.id, a.id);
      expect(b.labId, a.labId);
      expect(b.name, a.name);
      expect(b.category, a.category);
      expect(b.specifications, a.specifications);
      expect(b.qty, a.qty);
      expect(b.unit, a.unit);
      expect(b.status, a.status);
      expect(b.location, a.location);
      expect(b.notes, a.notes);
      expect(b.isActive, a.isActive);
      expect(b.createdAt, a.createdAt);
      expect(b.updatedAt, a.updatedAt);
      expect(b.toJson(), equals(a.toJson()));
    });
  });

  group('Report', () {
    final row = <String, dynamic>{
      'id': 'r1',
      'user_id': 'u1',
      'reporter_name': 'Rian Pratama',
      'lab_id': 'l1',
      'pc_id': 'p1',
      'supporting_item_id': null,
      'target_kind': 'pc',
      'prev_asset_status': 'baik',
      'issue_description': 'Monitor mati total',
      'severity': 'darurat',
      'evidence_paths': ['a.jpg', 'b.jpg'],
      'status': 'diperiksa',
      'reviewed_by': 'u2',
      'admin_notes': 'Sudah dicek',
      'decided_at': '2026-11-03T04:00:00+00:00',
      'created_at': '2026-11-03T03:00:00+00:00',
      'updated_at': '2026-11-03T04:00:00+00:00',
      'labs': {'code': 'LAB1', 'name': 'Lab Jaringan'},
      'pcs': {'codename': 'PC-04'},
      'report_witness': [
        {'user_id': 'u3'},
      ],
    };

    test('embed dipakai untuk label, tanpa perlu query kedua', () {
      final r = Report.fromRow(row);
      expect(r.assetName, 'PC-04');
      expect(r.targetKind, TargetKind.pc);
      expect(r.severity, ReportSeverity.darurat);
      expect(r.evidencePaths.length, 2);
      expect(r.status.terbuka, true);
      expect(r.witnessCount, 1);
    });

    test('round-trip menyimpan seluruh field cache (bukan subset)', () {
      final a = Report.fromRow(row);
      final b = Report.fromRow(a.toJson());
      expect(b.id, a.id);
      expect(b.userId, a.userId);
      expect(b.reporterName, a.reporterName);
      expect(b.labId, a.labId);
      expect(b.pcId, a.pcId);
      expect(b.supportingItemId, a.supportingItemId);
      expect(b.targetKind, a.targetKind);
      expect(b.prevAssetStatus, a.prevAssetStatus);
      expect(b.issue, a.issue);
      expect(b.severity, a.severity);
      expect(b.evidencePaths, a.evidencePaths);
      expect(b.status, a.status);
      expect(b.reviewedBy, a.reviewedBy);
      expect(b.adminNotes, a.adminNotes);
      expect(b.decidedAt, a.decidedAt);
      expect(b.createdAt, a.createdAt);
      expect(b.updatedAt, a.updatedAt);
      expect(b.labName, a.labName);
      expect(b.labCode, a.labCode);
      expect(b.assetName, a.assetName);
      expect(b.toJson(), equals(a.toJson()));
    });

    test('aset barang memakai embed supporting_items, bukan pcs', () {
      final r = Report.fromRow(<String, dynamic>{
        'id': 'r2',
        'user_id': 'u1',
        'reporter_name': 'Rian',
        'lab_id': 'l1',
        'pc_id': null,
        'supporting_item_id': 'i1',
        'target_kind': 'supporting_item',
        'prev_asset_status': 'baik',
        'issue_description': 'Kabel putus',
        'severity': 'ringan',
        'status': 'menunggu',
        'supporting_items': {'name': 'Kabel HDMI'},
      });
      expect(r.assetName, 'Kabel HDMI');
      expect(r.targetKind, TargetKind.supportingItem);
      expect(Report.fromRow(r.toJson()).assetName, 'Kabel HDMI');
    });
  });

  group('MaintenanceJob', () {
    test('maintenance_date adalah tanggal kalender, bukan timestamp UTC', () {
      final j = MaintenanceJob.fromRow(<String, dynamic>{
        'id': 'j1',
        'report_id': 'r1',
        'lab_id': 'l1',
        'pc_id': null,
        'supporting_item_id': 'i1',
        'target_kind': 'supporting_item',
        'category': 'pelengkapan',
        'status': 'selesai',
        'action_taken': 'Menambah stok mouse',
        'notes': 'Gudang',
        'performed_by': 'u2',
        'performed_by_name': 'Admin',
        'maintenance_date': '2026-11-03',
        'completed_at': '2026-11-03T09:00:00+00:00',
        'created_at': '2026-11-03T08:00:00+00:00',
        'qty_delta': 5,
        'supporting_items': {'name': 'Mouse'},
        'labs': {'name': 'Lab Jaringan'},
      });
      expect(j.maintenanceDate, DateTime(2026, 11, 3));
      expect(j.qtyDelta, 5);
      expect(j.stokBergerak, true);
      expect(j.category, MaintenanceKind.pelengkapan);
      expect(j.assetName, 'Mouse');

      final b = MaintenanceJob.fromRow(j.toJson());
      expect(b.id, j.id);
      expect(b.reportId, j.reportId);
      expect(b.labId, j.labId);
      expect(b.pcId, j.pcId);
      expect(b.supportingItemId, j.supportingItemId);
      expect(b.targetKind, j.targetKind);
      expect(b.category, j.category);
      expect(b.status, j.status);
      expect(b.actionTaken, j.actionTaken);
      expect(b.notes, j.notes);
      expect(b.performedBy, j.performedBy);
      expect(b.performedByName, j.performedByName);
      expect(b.maintenanceDate, j.maintenanceDate);
      expect(b.completedAt, j.completedAt);
      expect(b.createdAt, j.createdAt);
      expect(b.qtyDelta, j.qtyDelta);
      expect(b.assetName, j.assetName);
      expect(b.labName, j.labName);
      expect(b.toJson(), equals(j.toJson()));
    });
  });

  group('Announcement jendela tayang', () {
    Announcement a({required bool pub, DateTime? exp, DateTime? start}) =>
        Announcement.fromRow({
          'id': 'x',
          'title': 'T',
          'body': 'B',
          'level': 'info',
          'is_published': pub,
          'published_at': start?.toIso8601String(),
          'expires_at': exp?.toIso8601String(),
        });

    test('belum tayang / kedaluwarsa / tayang', () {
      final now = DateTime.utc(2026, 11, 3, 10);
      expect(
          a(pub: true, start: now.subtract(const Duration(hours: 1)))
              .masihTayang(now),
          true);
      expect(
          a(pub: true, start: now.add(const Duration(hours: 1)))
              .masihTayang(now),
          false);
      expect(
        a(
                pub: true,
                start: now.subtract(const Duration(hours: 2)),
                exp: now.subtract(const Duration(minutes: 1)))
            .masihTayang(now),
        false,
      );
      expect(a(pub: false).masihTayang(now), false);
    });

    test('expires_at tepat sama dengan sekarang sudah tidak tayang', () {
      final now = DateTime.utc(2026, 11, 3, 10);
      expect(a(pub: true, exp: now).masihTayang(now), false);
      expect(
          a(pub: true, exp: now.add(const Duration(seconds: 1)))
              .masihTayang(now),
          true);
    });

    test('round-trip menyimpan jendela tayang', () {
      final asli = a(
        pub: true,
        start: DateTime.utc(2026, 11, 1),
        exp: DateTime.utc(2026, 12, 1),
      );
      final b = Announcement.fromRow(asli.toJson());
      expect(b.id, asli.id);
      expect(b.title, asli.title);
      expect(b.body, asli.body);
      expect(b.level, asli.level);
      expect(b.isPublished, asli.isPublished);
      expect(b.publishedAt, asli.publishedAt);
      expect(b.expiresAt, asli.expiresAt);
      expect(b.toJson(), equals(asli.toJson()));
    });
  });

  group('Profile', () {
    test('peran dan inisial', () {
      final p = Profile.fromRow(<String, dynamic>{
        'id': 'u1',
        'username': 'botan',
        'full_name': 'Btan Zy',
        'description': 'Pengelola lab',
        'role': 'admin',
        'is_active': true,
        'avatar_path': 'avatars/u1.png',
        'created_at': '2026-11-01T00:00:00+00:00',
        'updated_at': '2026-11-02T00:00:00+00:00',
      });
      expect(p.isAdmin, true);
      expect(p.initials, 'BZ');

      final b = Profile.fromRow(p.toJson());
      expect(b.id, p.id);
      expect(b.username, p.username);
      expect(b.fullName, p.fullName);
      expect(b.description, p.description);
      expect(b.role, p.role);
      expect(b.isActive, p.isActive);
      expect(b.avatarPath, p.avatarPath);
      expect(b.createdAt, p.createdAt);
      expect(b.updatedAt, p.updatedAt);
      expect(b.toJson(), equals(p.toJson()));
    });

    test('admin nonaktif kehilangan hak di sisi klien juga', () {
      final p = Profile.fromRow(<String, dynamic>{
        'id': 'u1',
        'username': 'botan',
        'full_name': 'X',
        'description': '',
        'role': 'admin',
        'is_active': false,
      });
      expect(p.isAdmin, false);
    });
  });

  group('ReportIssueResult decode', () {
    test('PostgREST mengirim RETURNS TABLE sebagai array', () {
      final r = ReportIssueResult.decode([
        {
          'report_id': 'x1',
          'status': 'menunggu',
          'reused': false,
          'msg': 'Pengajuan terkirim.'
        }
      ]);
      expect(r.ok, true);
      expect(r.status, ReportStatus.menunggu);
      expect(r.reused, false);
    });

    test('tiket yang sudah terbuka tetap punya report_id, dengan reused true',
        () {
      final r = ReportIssueResult.decode([
        {
          'report_id': 'x1',
          'status': 'diproses',
          'reused': true,
          'msg': 'Sudah ada pengajuan terbuka.'
        }
      ]);
      expect(r.reused, true);
      expect(r.ok, true);
    });

    test('balasan tanpa report_id dianggap kegagalan, bukan sukses hampa', () {
      final r = ReportIssueResult.decode([
        {
          'report_id': null,
          'status': null,
          'reused': false,
          'msg': 'Pilih salah satu target.'
        }
      ]);
      expect(r.ok, false);
      expect(r.message, contains('Pilih salah satu'));
    });

    test('array kosong dan balasan non-map tidak dilempar sebagai sukses', () {
      expect(ReportIssueResult.decode(<dynamic>[]).ok, false);
      expect(ReportIssueResult.decode(<dynamic>[]).message,
          contains('Tidak ada hasil'));
      expect(ReportIssueResult.decode('jaringan putus').ok, false);
      expect(ReportIssueResult.decode(null).ok, false);
    });

    test('Map langsung (bukan array) tetap terbaca', () {
      final r = ReportIssueResult.decode(<String, dynamic>{
        'report_id': 'x1',
        'status': 'diperiksa',
        'reused': true,
        'msg': 'Sudah ada.',
      });
      expect(r.ok, true);
      expect(r.status, ReportStatus.diperiksa);
      expect(r.reused, true);
    });
  });

  group('LabStats', () {
    test('rasio kesiapan aman untuk Lab tanpa PC', () {
      final s = LabStats.fromRow(<String, dynamic>{
        'lab_id': 'l1',
        'code': 'LAB3',
        'name': 'Lab',
        'total_pc': 0,
        'pc_baik': 0,
        'pc_butuh_perhatian': 0,
        'support_qty': 0,
        'support_butuh_perhatian': 0,
        'pending_reports': 0,
        'pekerjaan_berjalan': 0,
      });
      expect(s.pcReadyRatio, 0);
    });

    test('bigint Postgres terbaca sebagai int', () {
      final s = LabStats.fromRow(<String, dynamic>{
        'lab_id': 'l1',
        'code': 'LAB1',
        'name': 'Lab',
        'total_pc': 4,
        'pc_baik': 3,
        'pc_butuh_perhatian': 1,
        'support_qty': 9,
        'support_butuh_perhatian': 0,
        'pending_reports': 2,
        'pekerjaan_berjalan': 1,
      });
      expect(s.pcReadyRatio, closeTo(0.75, 0.001));
      expect(s.supportQty, 9);

      final b = LabStats.fromRow(s.toJson());
      expect(b.labId, s.labId);
      expect(b.code, s.code);
      expect(b.name, s.name);
      expect(b.totalPc, s.totalPc);
      expect(b.pcBaik, s.pcBaik);
      expect(b.pcButuhPerhatian, s.pcButuhPerhatian);
      expect(b.supportQty, s.supportQty);
      expect(b.supportButuhPerhatian, s.supportButuhPerhatian);
      expect(b.pendingReports, s.pendingReports);
      expect(b.pekerjaanBerjalan, s.pekerjaanBerjalan);
      expect(b.toJson(), equals(s.toJson()));
    });
  });

  group('Pembaca baris toleran', () {
    test('angka dari JSON bisa int, double, atau string', () {
      const r = <String, dynamic>{'a': 5, 'b': 5.0, 'c': '5', 'd': 'x'};
      expect(i(r, 'a'), 5);
      expect(i(r, 'b'), 5);
      expect(i(r, 'c'), 5);
      expect(i(r, 'd', fallback: 7), 7);
      expect(b(<String, dynamic>{'v': 'true'}, 'v'), true);
      expect(
          strList(<String, dynamic>{
            'v': ['a', 1]
          }, 'v'),
          ['a', '1']);
      expect(strList(<String, dynamic>{}, 'v'), isEmpty);
    });

    test('string, boolean, dan tanggal rusak jatuh ke fallback', () {
      const r = <String, dynamic>{
        'kosong': null,
        'angka': 3,
        'salah': 'bukan tanggal',
        'false_str': 'false',
        'nol': 0,
        'satu': 1,
      };
      expect(sOrNull(r, 'kosong'), isNull);
      expect(s(r, 'kosong', fallback: 'tidak ada'), 'tidak ada');
      expect(s(r, 'angka'), '3');
      expect(b(r, 'false_str'), false);
      expect(b(r, 'nol'), false);
      expect(b(r, 'satu'), true);
      expect(b(r, 'kosong', fallback: true), true);
      expect(dt(r, 'salah'), isNull);
      expect(dt(r, 'kosong'), isNull);
      expect(dateOnly(r, 'salah'), isNull);
    });

    test('embed hanya dibaca dari Map, bukan dari skalar', () {
      const r = <String, dynamic>{
        'labs': {'name': 'Lab Jaringan', 'code': 'LAB1'},
        'pcs': 'bukan embed',
        'tanpa': null,
      };
      expect(emb(r, 'labs')?['code'], 'LAB1');
      expect(emb(r, 'pcs'), isNull);
      expect(emb(r, 'tanpa'), isNull);
      expect(embText(r, 'labs', 'name'), 'Lab Jaringan');
      expect(embText(r, 'pcs', 'codename'), isNull);
      expect(embText(r, 'tanpa', 'name'), isNull);
    });
  });
}
