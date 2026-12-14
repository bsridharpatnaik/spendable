/// Calendar dates are 'YYYY-MM-DD' strings on the Asia/Kolkata calendar.
library;

DateTime civil(String iso) => DateTime.parse('${iso}T00:00:00Z');

String isoOf(DateTime civilDate) => civilDate.toIso8601String().substring(0, 10);

String addDays(String iso, int days) => isoOf(civil(iso).add(Duration(days: days)));

int daysBetween(String from, String to) => civil(to).difference(civil(from)).inDays;

int daysInMonth(int year, int month) => DateTime.utc(year, month + 1, 0).day;

/// Day [day] of the month; a day beyond the month's end means its last day (BR-10).
String dayOfMonth(int year, int month, int day) {
  final first = DateTime.utc(year, month, 1);
  final d = day > daysInMonth(first.year, first.month) ? daysInMonth(first.year, first.month) : day;
  return isoOf(DateTime.utc(first.year, first.month, d));
}

/// 'YYYY-MM' of [iso].
String monthOf(String iso) => iso.substring(0, 7);

/// 'YYYY-MM' shifted by [months].
String addMonths(String month, int months) {
  final d = DateTime.utc(int.parse(month.substring(0, 4)), int.parse(month.substring(5, 7)) + months, 1);
  return isoOf(d).substring(0, 7);
}

(int, int) yearMonth(String month) => (int.parse(month.substring(0, 4)), int.parse(month.substring(5, 7)));

bool isWorkingDay(String iso) => civil(iso).weekday <= DateTime.friday;

String previousWorkingDay(String iso) {
  var d = iso;
  while (!isWorkingDay(d)) {
    d = addDays(d, -1);
  }
  return d;
}

/// Expected income date in [month]: 'calendar:N' keeps the calendar date, while
/// 'last_working_day' and 'day:N' use the previous weekday
/// (a weekend moves it to the working day before).
/// ponytail: weekends only, no bank-holiday calendar; add one if salary dates drift.
String incomeDate(String rule, String month) {
  final (y, m) = yearMonth(month);
  if (rule.startsWith('calendar:')) return dayOfMonth(y, m, int.parse(rule.substring(9)));
  if (rule.startsWith('day:')) return previousWorkingDay(dayOfMonth(y, m, int.parse(rule.substring(4))));
  return previousWorkingDay(dayOfMonth(y, m, 31));
}

/// UTC instant when [iso] starts in Asia/Kolkata.
DateTime startOfDay(String iso) => DateTime.parse('${iso}T00:00:00+05:30').toUtc();

/// Last instant of [iso] in Asia/Kolkata.
DateTime endOfDay(String iso) => startOfDay(addDays(iso, 1)).subtract(const Duration(milliseconds: 1));
