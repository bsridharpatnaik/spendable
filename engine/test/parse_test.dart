import 'package:pfm_engine/pfm_engine.dart';
import 'package:test/test.dart';

import 'fixtures.dart';

num? _rupees(int? paise) => paise == null ? null : paise / 100;

Object? _field(Parsed p, String key) => switch (key) {
  'amount' => _rupees(p.amountPaise),
  'bal' => _rupees(p.balancePaise),
  'owed' => _rupees(p.balancePaise == null ? null : -p.balancePaise!),
  'avl' => _rupees(p.availableLimitPaise),
  'total' => _rupees(p.totalDuePaise),
  'min' => _rupees(p.minDuePaise),
  'max' => _rupees(p.maxAmountPaise),
  'fxamt' => _rupees(p.fxAmountMinor),
  'fx' => p.fxCurrency,
  'card' => p.cardMask,
  'acct' => p.accountMask,
  'merchant' => p.merchant,
  'date' => p.txnDate,
  'due' => p.dueDate,
  'holder' => p.holderName,
  'variant' => p.cardVariant,
  'vpa' => p.counterpartyVpa,
  'ref' => p.refNo,
  'loan' => p.loanRef,
  'biller' => p.billerRef,
  'period' => p.period,
  'detail' => p.detail,
  _ => throw ArgumentError(key),
};

void main() {
  final confusion = <String, int>{};
  tearDownAll(() => print('Classified per expected type: $confusion'));

  for (final f in fixtures) {
    test('${f.id} ${f.drop?.name ?? f.types.map((t) => t.name).join('+')}', () {
      final filtered = filterSms(sender: f.sender, body: f.body, sent: f.sent);
      if (f.drop != null) {
        expect(filtered.reason, f.drop);
        return;
      }
      expect(filtered.reason, isNull, reason: 'kept');
      expect(hasSecret(filtered.body!), isFalse);
      final out = classify(f.sender, filtered.body!);
      expect(out.unknownFormat, isFalse);
      expect(out.events.map((e) => e.type), f.types);
      for (final e in out.events) {
        expect(e.needsReview, isFalse, reason: 'reviewed template');
      }
      if (f.types.isEmpty) return;
      for (final MapEntry(:key, :value) in f.fields.entries) {
        expect(_field(out.events.first, key), value, reason: key);
      }
      for (final t in f.types) {
        confusion[t.name] = (confusion[t.name] ?? 0) + 1;
      }
    });
  }

  group('privacy', () {
    test('F56 delivery code is redacted, the bill is kept', () {
      final f = filterSms(sender: 'INDANE', body: fixture('F56').body);
      expect(f.body, isNot(contains('4321')));
      expect(f.body, contains('Invoice generated for Rs. 905'));
    });

    test('a real spend with a helpline and do-not-share text is kept', () {
      const body =
          'INR 500.00 spent using ICICI Bank Card XX6610 on 12-Oct-26 on SHOP. Never share OTP, PIN or CVV. Call 18002662 for help';
      expect(filterSms(sender: 'ICICIT', body: body).body, isNotNull);
    });

    test('secret shapes are caught', () {
      for (final s in [
        'Your OTP is 482910',
        'OTP: 4829 for login',
        'Use code 991122 to verify',
        '4567 is your PIN',
        '482913 is One-Time Password for INR 500.00',
        '482913 is Onetime password (OTP) for txn',
        '482913 is SECRET OTP for txn of INR 500.00',
        '4821 is your CRED verification OTP',
        '482913 is your Paytm login OTP',
        '[#] 482913. is your OTP to login',
        'The PIN/Voucher Code AB1CD2EF3GH4 / NA is valid till 2027-01-01',
        '482913 is your Authentication Code to proceed with the loan application',
        'Your NETSECURE Code for Onboarding your customer Id is 482913.',
        'Hello,482913 is your OTP to generate UPI PIN.',
        'One time transaction reference number for your loan application, is 482913',
        'Consent Code! OTP to give consent as for insurance/assistance product purchased is 482913. Do not share it.',
      ]) {
        expect(hasSecret(s), isTrue, reason: s);
      }
      expect(() => assertNoSecret('OTP 123456'), throwsStateError);
    });

    test('a short code is a business, a 10-digit number is personal', () {
      expect(filterSms(sender: '620016', body: 'Rs 100 debited from A/c XX1234').reason, isNull);
      expect(filterSms(sender: '+919876543210', body: 'Rs 100').reason, IgnoreReason.personal);
    });

    test('spoofed or unknown sender stays below the review threshold (C29)', () {
      final out = classify('AD-1CICIT', 'ICICI Bank Acct XX512 debited for Rs 45.00 on 13-Oct-26; SHOP credited.');
      expect(out.events.single.needsReview, isTrue);
    });
  });

  group('senders', () {
    test('headers of one bank map to one institution', () {
      expect(institutionFor('AD-ICICIT')!.id, 'icici');
      expect(institutionFor('VM-ICICIB-S')!.id, 'icici');
      expect(institutionFor('ICICIO')!.id, 'icici');
      expect(institutionFor('JD-HDFCBN-T')!.id, 'hdfc');
      expect(institutionFor('XY-ABCDEF'), isNull);
    });

    test('every bundled header resolves', () {
      for (final h in senderHeaders.keys) {
        expect(institutionFor('AD-$h'), isNotNull, reason: h);
      }
    });
  });

  group('extractors', () {
    test('amount formats', () {
      expect(parsePaise('1,48,400.00'), 14840000);
      expect(parsePaise('0.45'), 45);
      expect(parsePaise('12,450.5'), 1245050);
      expect(amounts('Rs.1250 INR540 ₹176.00 Rs. 5,00,000 USD 20.00').map((a) => a.paise), [
        125000,
        54000,
        17600,
        50000000,
        2000,
      ]);
      expect(amounts('call 1800123456 or see example.link/rs100'), isEmpty);
    });

    test('dates and times', () {
      String iso(String s) => dates(s).first.iso;
      expect(iso('on 13-Oct-26'), '2026-10-13');
      expect(iso('13/10/26'), '2026-10-13');
      expect(iso('13-10-2026'), '2026-10-13');
      expect(iso('2026-10-13'), '2026-10-13');
      expect(iso('October 18 2026'), '2026-10-18');
      expect(iso('Jul 12 2026'), '2026-07-12');
      expect(dates('2026-10-11:19:42:10').first.instant, DateTime.utc(2026, 10, 11, 14, 12, 10));
      expect(dates('12-10-2026 01:15:22 PM').first.time, '13:15:22');
      expect(period("November'26"), '2026-11');
      expect(period('(OCT 2026)'), '2026-10');
    });

    test('masks', () {
      expect(masks('XX6610 xx6610 XXXX-6610 ending with 3815 Card 3815 A/c X918 a/c 000000000512'), [
        '6610',
        '6610',
        '6610',
        '3815',
        '3815',
        '918',
        '0512',
      ]);
      expect(masks('call 92XXXXXXXX or 98XXXXXX10'), isEmpty);
      expect(masksMatch('512', '0512'), isTrue);
      expect(masksMatch('6610', '6627'), isFalse);
    });

    test('UPI IDs, not emails', () {
      expect(vpa('to ravi.k@ybl on'), 'ravi.k@ybl');
      expect(vpa('sent to as***@example.com and me@example.com'), isNull);
    });
  });
}
