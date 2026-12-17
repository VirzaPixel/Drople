import 'package:drople/widgets/note_canvas.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('zoom out tetap bertahan saat menggambar di kanvas', (
    tester,
  ) async {
    final data = NoteCanvasData();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 1200,
            height: 800,
            child: NoteCanvas(data: data, onChanged: () {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.zoom_out_rounded));
    await tester.pumpAndSettle();
    expect(find.text('80%'), findsOneWidget);

    final viewer = tester.widget<InteractiveViewer>(
      find.byType(InteractiveViewer),
    );
    final controller = viewer.transformationController!;
    final scaleBefore = controller.value.storage[0];

    final center = tester.getCenter(find.byType(NoteCanvas));
    final gesture = await tester.startGesture(center);
    await gesture.moveBy(const Offset(30, 20));
    await gesture.moveBy(const Offset(30, 20));
    await gesture.up();
    await tester.pumpAndSettle();

    expect(data.strokes, hasLength(1));
    expect(controller.value.storage[0], closeTo(scaleBefore, 1e-6));
    expect(find.text('80%'), findsOneWidget);
  });
}
