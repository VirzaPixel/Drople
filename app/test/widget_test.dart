import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:drople/main.dart';

void main() {
  testWidgets('App menampilkan judul Drople', (WidgetTester tester) async {
    await tester.pumpWidget(const DropleApp());
    await tester.pump();

    expect(find.text('Drople'), findsOneWidget);

    // Selesaikan timer splash dan lepaskan pohon widget agar timer periodik
    // (pemantau transfer) dibatalkan sebelum test berakhir.
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
