import 'package:classlink/screens/admin_home_screen.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('audit action labels read as sentences', () {
    expect(auditActionLabel('role_changed'), 'Role changed');
    expect(auditActionLabel('claim_rejected'), 'Claim rejected');
    expect(auditActionLabel(''), '');
  });

  test('audit details skip nulls and humanise keys', () {
    expect(
      auditDetails({'old_role': 'student', 'new_role': 'teacher', 'x': null}),
      'old role: student, new role: teacher',
    );
    expect(auditDetails({}), '');
  });
}
