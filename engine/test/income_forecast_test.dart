import 'package:pfm_engine/pfm_engine.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  test('income schedules and primary choice change predictions only, never money received', () async {
    final db = openDb();
    addTearDown(db.close);
    final bank = await savings(db, 'Example Savings', 'hdfc', '8642');
    await anchor(db, bank, BalanceBasis.available, 1000000, ist('2026-10-14'));
    final now = ist('2026-10-16');
    Future<int> schedule(String name, int? amount, String rule, bool include) => addConfig(
      db,
      db.incomeSource,
      IncomeSourceCompanion.insert(
        name: name,
        fixed: include,
        amountPaise: Value(amount),
        dateRule: rule,
        accountId: bank,
        createdAt: now,
      ),
    );
    final before = await rebuild(db, now);
    final salary = await schedule('Salary', 9500000, 'day:28', true);
    final rent = await schedule('Rent income', 1500075, 'calendar:5', true);
    await schedule('Uncertain work', 2000000, 'calendar:10', false);
    var (f, d) = await rebuild(db, now);
    var n = computeNumbers(f, d, now);
    expect(primaryIncome(f)!.id, salary);
    expect(d.txns, isEmpty);
    expect(d.postings, isEmpty);
    expect(d.states[bank]!.available, before.$2.states[bank]!.available);
    expect((n.usable.amount, n.free.amount, n.safe.amount), (1000000, 1000000, 1000000));
    expect(n.plan.lines.map((l) => l.amount), [9500000, 1500075]);
    expect(n.plan.lines.last.label, 'Rent income expected 2026-11-05');
    expect(n.horizon.end, '2026-10-28');
    await setSetting(db, 'primary_income_id', '$rent');
    (f, d) = await rebuild(db, now);
    n = computeNumbers(f, d, now);
    expect(primaryIncome(f)!.id, rent);
    expect(n.horizon.end, '2026-11-05');
    expect(n.plan.amount, 11000075);
    expect(d.txns, isEmpty);
    expect(n.safe.amount, 1000000);
    await editConfig(db, db.incomeSource, salary, const IncomeSourceCompanion(amountPaise: Value(10000000)), now);
    (f, d) = await rebuild(db, now);
    expect(computeNumbers(f, d, now).plan.amount, 11500075);
    expect(d.states[bank]!.available, 1000000);
    expect(await db.select(db.economicTxn).get(), isEmpty);
    expect(await db.select(db.posting).get(), isEmpty);
    await editConfig(db, db.incomeSource, rent, const IncomeSourceCompanion(dateRule: Value('day:1')), now);
    final dates = (await rebuild(db, now)).$1;
    expect(nextExpectedIncomeDate(dates.income.firstWhere((i) => i.id == rent), '2026-10-31'), '2026-12-01');
    await deleteConfig(db, db.incomeSource, rent, now);
    (f, d) = await rebuild(db, now);
    expect(primaryIncome(f)!.id, salary, reason: 'retired primary safely falls back to a remaining included source');
  });

  test('calendar dates and weekend-adjusted dates stay distinct and clamp short months', () {
    expect(incomeDate('calendar:31', '2026-02'), '2026-02-28');
    expect(incomeDate('day:31', '2026-02'), '2026-02-27');
    expect(incomeDate('calendar:31', '2028-02'), '2028-02-29');
    expect(incomeDate('calendar:1', '2026-11'), '2026-11-01');
    expect(incomeDate('day:1', '2026-11'), '2026-10-30');
  });
}
