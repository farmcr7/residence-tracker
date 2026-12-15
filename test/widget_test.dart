import 'package:flutter_test/flutter_test.dart';
import 'package:iran_residence_tracker/main.dart';

void main() {
  testWidgets('Residence Tracker app launches', (WidgetTester tester) async {
    await tester.pumpWidget(const ResidenceTrackerApp());

    expect(find.byType(ResidenceTrackerApp), findsOneWidget);
  });
}
