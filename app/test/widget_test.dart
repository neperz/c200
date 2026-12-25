import 'package:flutter_test/flutter_test.dart';
import 'package:c200_vision/main.dart';

void main() {
  testWidgets('C200VisionApp renders smoke test', (WidgetTester tester) async {
    await tester.pumpWidget(const C200VisionApp());
    expect(find.text('Ao Vivo'), findsWidgets);
  });
}
