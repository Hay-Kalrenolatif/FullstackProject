/// Uji perilaku dialog form admin, bukan hanya helper-nya.
///
/// Aturan yang dijaga: dialog **tidak** menutup sebelum RPC sukses. Kalau
/// aturan ini rusak, admin kehilangan seluruh isian setiap kali server menolak
/// (mis. stok negatif atau alasan kurang dari 3 karakter).
library;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sibal/admin/widgets/admin_ui.dart';
import 'package:sibal/services/supabase_repository.dart';

void main() {
  Widget host(void Function(BuildContext) onOpen) => MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Center(
              child: TextButton(
                onPressed: () => onOpen(context),
                child: const Text('buka'),
              ),
            ),
          ),
        ),
      );

  Future<void> openDialog(WidgetTester tester,
      {required Future<bool> Function(AdminForm) submit}) async {
    await tester.pumpWidget(host((context) {
      adminFormDialog(
        context,
        title: 'Koreksi PC',
        subtitle: 'Uji dialog',
        submitLabel: 'Simpan',
        build: (_, form) =>
            TextField(controller: form.c('notes', initial: 'isi awal')),
        submit: submit,
      );
    }));
    await tester.tap(find.text('buka'));
    await tester.pumpAndSettle();
  }

  testWidgets('RPC gagal: dialog tetap terbuka dan isian tidak hilang',
      (tester) async {
    await openDialog(tester, submit: (_) async => false);

    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();

    expect(find.text('Koreksi PC'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'isi awal'), findsOneWidget);
  });

  testWidgets('RPC sukses: dialog baru ditutup setelah hasil true',
      (tester) async {
    await openDialog(tester, submit: (_) async => true);

    await tester.tap(find.text('Simpan'));
    await tester.pumpAndSettle();

    expect(find.text('Koreksi PC'), findsNothing);
  });

  testWidgets('tombol batal menutup dialog tanpa memanggil submit',
      (tester) async {
    var dipanggil = false;
    await openDialog(tester, submit: (_) async {
      dipanggil = true;
      return true;
    });

    await tester.tap(find.text('Batal'));
    await tester.pumpAndSettle();

    expect(find.text('Koreksi PC'), findsNothing);
    expect(dipanggil, false);
  });

  testWidgets(
      'runAdminAction menerjemahkan CloudFailure menjadi pesan, bukan crash',
      (tester) async {
    late bool hasil;
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              hasil = await runAdminAction(
                context,
                successMessage: 'seharusnya tidak tampil',
                action: () async =>
                    throw const CloudFailure('Alasan minimal 3 karakter.'),
                setBusy: (_) {},
              );
            },
            child: const Text('jalankan'),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('jalankan'));
    await tester.pumpAndSettle();

    expect(hasil, false);
    expect(find.text('Alasan minimal 3 karakter.'), findsOneWidget);
  });
}
