import 'package:flutter_test/flutter_test.dart';
import 'package:mlk_sync_store/main.dart';

void main() {
  testWidgets('app starts and shows its name', (tester) async {
    await tester.pumpWidget(const MlkSyncStoreApp());
    expect(find.text('MLK Sync Store'), findsOneWidget);
  });
}
