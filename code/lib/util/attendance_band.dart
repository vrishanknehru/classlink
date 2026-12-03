/// The attendance requirement and the colour bands shown next to names.
/// The backend Excel export uses the same numbers (backend/app/xlsx.py).
library;

const double requiredPercent = 75;
const double warningPercent = 80;

enum AttendanceBand {
  /// No class has been held yet.
  none,

  /// Below the requirement.
  shortage,

  /// At or above the requirement, but one or two absences from falling below.
  warning,
  ok,
}

AttendanceBand bandFor(double? pct) {
  if (pct == null) return AttendanceBand.none;
  if (pct < requiredPercent) return AttendanceBand.shortage;
  if (pct < warningPercent) return AttendanceBand.warning;
  return AttendanceBand.ok;
}

/// How many more classes in a row the student must attend to reach the
/// requirement, assuming every future class counts. 0 when already there.
int classesNeeded({required int held, required int attended}) {
  if (held == 0) return 0;
  var h = held;
  var a = attended;
  var n = 0;
  while (a * 100 < requiredPercent * h) {
    a++;
    h++;
    n++;
  }
  return n;
}

/// How many classes the student can miss in a row and still meet the
/// requirement.
int classesCanMiss({required int held, required int attended}) {
  if (held == 0) return 0;
  var h = held;
  var n = 0;
  while (attended * 100 >= requiredPercent * (h + 1)) {
    h++;
    n++;
  }
  return n;
}

String formatPercent(double? pct) {
  if (pct == null) return '–';
  return pct == pct.roundToDouble()
      ? '${pct.toInt()}%'
      : '${pct.toStringAsFixed(1)}%';
}
