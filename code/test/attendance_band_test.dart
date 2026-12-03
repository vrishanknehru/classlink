import 'package:classlink/util/attendance_band.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('bands follow the 75 percent requirement', () {
    expect(bandFor(null), AttendanceBand.none);
    expect(bandFor(0), AttendanceBand.shortage);
    expect(bandFor(74.9), AttendanceBand.shortage);
    expect(bandFor(75), AttendanceBand.warning);
    expect(bandFor(79.9), AttendanceBand.warning);
    expect(bandFor(80), AttendanceBand.ok);
    expect(bandFor(100), AttendanceBand.ok);
  });

  test('classes needed to reach 75 percent', () {
    expect(classesNeeded(held: 0, attended: 0), 0);
    expect(classesNeeded(held: 4, attended: 3), 0); // exactly 75
    expect(classesNeeded(held: 4, attended: 1), 8); // 9 of 12
    expect(classesNeeded(held: 2, attended: 1), 2); // 3 of 4
  });

  test('classes that can be missed', () {
    expect(classesCanMiss(held: 4, attended: 3), 0);
    expect(classesCanMiss(held: 4, attended: 4), 1); // 4 of 5 is 80
    expect(classesCanMiss(held: 10, attended: 9), 2); // 9 of 12 is 75
    expect(classesCanMiss(held: 0, attended: 0), 0);
  });

  test('percent text', () {
    expect(formatPercent(null), '–');
    expect(formatPercent(75), '75%');
    expect(formatPercent(66.7), '66.7%');
  });
}
