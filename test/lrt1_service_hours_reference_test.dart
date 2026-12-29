import 'package:flutter_test/flutter_test.dart';
import 'package:quickroute/data/lrt1_service_hours_reference.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'loads and presents dated terminal and observed station hours',
    () async {
      final reference = await Lrt1ServiceHoursReference.loadFromAssets();

      expect(reference.displayText, contains('4:30 AM weekdays'));
      expect(reference.displayText, contains('9:30 PM weekends and holidays'));
      expect(reference.displayText, contains('Abad Santos station'));
      expect(
        reference.displayText,
        contains('10:58 PM weekdays / 9:58 PM weekends and holidays'),
      );
      expect(reference.displayText, contains('Reference only'));
    },
  );
}
