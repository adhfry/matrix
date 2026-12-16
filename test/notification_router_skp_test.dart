import 'package:flutter_test/flutter_test.dart';
import 'package:matrix/features/notifications/notification_router.dart';

void main() {
  test('alamat Jurnal harian dari pengingat SKP dikenali, halaman web lain tidak', () {
    expect(isSkpJournalUrl('https://silakes.example/matrix/my-skp?tab=jurnal'), isTrue);
    expect(isSkpJournalUrl('https://silakes.example/matrix/my-skp'), isFalse);
    expect(isSkpJournalUrl('https://silakes.example/matrix/my-skp?tab=ekinerja'), isFalse);
    expect(isSkpJournalUrl('https://silakes.example/sirapat/meetings/5'), isFalse);
    expect(isSkpJournalUrl(null), isFalse);
    expect(isSkpJournalUrl(''), isFalse);
  });
}
