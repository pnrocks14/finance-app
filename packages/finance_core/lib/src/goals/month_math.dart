import '../time/local_date.dart';

/// Months since year 0, so two dates' months can be subtracted.
int monthIndex(LocalDate d) => d.year * 12 + d.month - 1;

/// [d] moved by [months], keeping the day where the month has it and
/// using the month's last day where it doesn't (31 Jan + 1 → 28 Feb).
LocalDate addMonths(LocalDate d, int months) {
  final i = monthIndex(d) + months;
  final year = i ~/ 12;
  final month = i % 12 + 1;
  final last = DateTime.utc(year, month + 1, 0).day;
  return LocalDate(year, month, d.day > last ? last : d.day);
}

/// Whole months from [from] to [to]: 2 Dec to 2 Mar is 3, 2 Dec to 1 Mar
/// is 2. Month-end days line up (31 Jan to 28 Feb is 1). Negative when
/// [to] is earlier.
int wholeMonthsBetween(LocalDate from, LocalDate to) {
  if (to.isBefore(from)) return -wholeMonthsBetween(to, from);
  var months = monthIndex(to) - monthIndex(from);
  if (months > 0 && addMonths(from, months).isAfter(to)) months -= 1;
  return months;
}

/// Integer division rounding up, for positive [b].
int ceilDiv(int a, int b) => a <= 0 ? 0 : (a + b - 1) ~/ b;
