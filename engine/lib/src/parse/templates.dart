/// Reviewed bank templates (P08/P09). Bundled data: formats only, no personal data.
/// A template fix ships in a new app version with a new [parserVersion]; stored
/// evidence is then replayed (C30).
///
/// Many formats are ported from PennyWise's bank parsers
/// (https://github.com/sarim2000/pennywiseai-tracker, `parser-core`, AGPL-3.0,
/// © PennyWise contributors): their regular expressions are rewritten here as
/// whole-message templates, and their test messages are rewritten with invented
/// values as fixtures in `test/fixtures.dart`. Like the rest of this repository,
/// this file is licensed under AGPL-3.0.
library;

import '../db/types.dart';

const parserVersion = 6;

class Template {
  const Template(this.id, this.institution, this.pattern, this.types, {this.detail, this.confidence = 0.95});
  final String id;

  /// Institution id from senders.dart; the template only runs for that sender.
  final String institution;

  /// Regex with placeholders: {amt} {bal} {avl} {total} {min} {max} {owed} amounts,
  /// {card} {acct} masks, {loan} loan reference, {date} {due} dates.
  final String pattern;

  /// Empty = information only (IGNORE_INFO): stored, but moves no money.
  final List<EventType> types;
  final String? detail;
  final double confidence;
}

// The UPI pair several banks send: "Your a/c no. XX1234 is debited for Rs.X on <date> and credited
// to a/c no. XX5678 (UPI Ref no N)", and its mirror for money received.
const _upiPairDebit =
    r'a/c no\. {acct} is debited for {amt} on {date}(?: [\d:]+(?: ?[AP]M)?)? and credited to a/c no\. (?<payee>\S+) \(UPI Ref no (?<ref>\d+)\)';
const _upiPairCredit =
    r'a/c no\. {acct} is credited for {amt} on {date}(?: [\d:]+(?: ?[AP]M)?)? and debited from a/c no\. (?<payee>\S+) \(UPI Ref no (?<ref>\d+)\)';

const templates = <Template>[
  // ICICI
  Template(
    'icici.card.min_due',
    'icici',
    r'Minimum Amount Due on ICICI Bank Credit Card {card} is {min}\. ?Amount will be debited from your bank account on or before {due}',
    [EventType.cardDueReminder],
  ),
  Template(
    'icici.mandate.autopay',
    'icici',
    r'Your account has been successfully debited with {amt} on {date} towards (?<merchant>.+?) for .*?AutoPay',
    [EventType.mandateDebit, EventType.accountDebit],
  ),
  Template(
    'icici.card.spend.using',
    'icici',
    r'{amt} spent using ICICI Bank Card {card} on {date} on (?<merchant>[^.\n]+?)\.',
    [EventType.cardSpend],
  ),
  Template(
    'icici.card.spend.on',
    'icici',
    r'{amt} spent on ICICI Bank Card {card} on {date} at (?<merchant>[^.\n]+?)\.',
    [EventType.cardSpend],
  ),
  Template(
    'icici.card.declined.intl',
    'icici',
    r'Txn of {amt} is declined, as International Online Txns are disabled on ICICI Bank Credit Card {card}',
    [EventType.cardDeclined, EventType.cardStatus],
    detail: 'intlOff',
  ),
  Template('icici.card.declined', 'icici', r'transaction of {amt} on ICICI Bank Credit Card {card} is declined', [
    EventType.cardDeclined,
  ], detail: 'lowLimit'),
  Template(
    'icici.card.statement',
    'icici',
    r'ICICI Bank Credit Card {card} Statement .*?Total of {total} or minimum of {min} is due by {due}',
    [EventType.cardStatement],
  ),
  Template(
    'icici.card.payment',
    'icici',
    r'Payment of {amt} has been received on your ICICI Bank Credit Card (?:Account \d*)?{card}.*? on {date}',
    [EventType.cardPaymentReceived],
  ),
  Template(
    'icici.card.emi',
    'icici',
    r'transaction of {amt} using ICICI Bank Credit Card {card} has been converted into EMI on {date}',
    [EventType.cardEmiConversion],
  ),
  Template(
    'icici.card.cashback',
    'icici',
    r'{amt} credited to your ICICI Bank Credit Card {card} as cashback on {date}',
    [EventType.cardCashback],
    detail: 'credited',
  ),
  Template('icici.card.cashback.nocard', 'icici', r'{amt} cashback credited to ICICI Bank Credit Card on {date}', [
    EventType.cardCashback,
  ], detail: 'credited'),
  Template(
    'icici.acct.debit.payee',
    'icici',
    r'ICICI Bank Acc(?:t|ount)? {acct} debited for {amt} on {date}; (?<payee>.+?) credited\.',
    [EventType.accountDebit],
  ),
  Template(
    'icici.acct.debit.loan',
    'icici',
    r'ICICI Bank Acc(?:t|ount)? {acct} debited {amt} on {date} Info(?<merchant>[^.\n]*Loan[^.\n]*)\.\s*Avl Bal {bal}',
    [EventType.emiDebited],
  ),
  Template(
    'icici.acct.debit.info',
    'icici',
    r'ICICI Bank Acc(?:t|ount)? {acct} debited {amt} on {date} (?:Info)?(?<merchant>[^\n]*?)\.\s*Av[lb] Bal {bal}',
    [EventType.accountDebit],
  ),
  Template(
    'icici.acct.mandate',
    'icici',
    r'{amt} debited from ICICI Bank Savings Account {acct} on {date} towards (?<merchant>.+?) Retrieval Ref No\.?(?<ref>\d+)',
    [EventType.mandateDebit, EventType.accountDebit],
  ),
  Template(
    'icici.acct.salary',
    'icici',
    r'ICICI Bank Acc(?:t|ount)? {acct} is credited with salary of {amt} on {date}.*?Avl Bal {bal}',
    [EventType.salaryCredit],
  ),
  Template(
    'icici.acct.reversal',
    'icici',
    r'ICICI Bank Account {acct} has been credited with {amt} on {date} as reversal of transaction with UPI: ?(?<ref>\d+)',
    [EventType.accountReversal],
  ),
  Template(
    'icici.acct.govt',
    'icici',
    r'ICICI Bank Account {acct} credited: ?{amt} on {date}\.? Info (?<merchant>APBS\*[^\n]*?)\.? Available Balance is {bal}',
    [EventType.govtCredit],
  ),
  Template(
    'icici.acct.credit.info',
    'icici',
    r'ICICI Bank Account {acct} credited: ?{amt} on {date}\.? Info (?<merchant>[^\n]*?)\s*\.? Available Balance is {bal}',
    [EventType.accountCredit],
  ),
  Template(
    'icici.emi.due',
    'icici',
    r'EMI of {amt} for ICICI Bank (?:[A-Za-z]+ ){0,3}?Loan {loan} is due on {due}.*?Account {acct}',
    [EventType.emiDueReminder],
  ),
  Template('icici.loan.disbursed', 'icici', r'We have disbursed {amt} to your ICICI Bank', []),
  Template('icici.hold.released', 'icici', r'unblocked by an amount of {amt} against the UPI one-time mandate', [
    EventType.holdReleased,
  ]),
  Template(
    'icici.hold.placed',
    'icici',
    r'{amt} blocked in your ICICI Bank Acct {acct} for UPI one-time mandate towards (?<merchant>[^.\n]+)',
    [EventType.holdPlaced],
  ),
  Template(
    'icici.predebit',
    'icici',
    r'Your account will be debited with {amt} on {due} towards (?<merchant>.+?), RRN (?<ref>\d+)',
    [EventType.preDebitNotice],
  ),
  Template(
    'icici.fastag.toll',
    'icici',
    r'{amt} paid at (?<merchant>.+?) for (?<vehicle>[A-Z0-9]+) on {date}.*?FASTag\. Bal {bal}',
    [EventType.fastagToll],
  ),
  Template('icici.fastag.recharge', 'icici', r'Recharge of {amt} for ICICI Bank FASTag', [EventType.fastagRecharge]),
  Template(
    'icici.card.spend.upi',
    'icici',
    r'ICICI Bank Credit Card {card} debited for {amt} on {date} for UPI-(?<ref>\d+)-(?<merchant>[^\n]+?)\.(?:\s+To dispute|\s*$)',
    [EventType.cardSpend],
  ),
  Template(
    'icici.card.spend.foreign',
    'icici',
    r'(?<fx>USD|EUR|GBP|AED|SGD)\s*(?<fxamt>\d[\d,]*(?:\.\d+)?|\.\d+) spent using ICICI Bank Card {card} on {date} on (?<merchant>[^.\n]+?)\.',
    [EventType.cardSpendForeign],
  ),
  Template(
    'icici.card.refund',
    'icici',
    r'(?<merchant>[^\n]+?) refund of {amt} credited to (?:your )?ICICI Bank Credit Card {card} on {date}',
    [EventType.cardRefund],
  ),
  Template(
    'icici.card.declined.at.limit',
    'icici',
    r'Transaction of {amt} at (?<merchant>.+?) on ICICI Bank Credit Card {card} was declined due to insufficient credit limit\.\s*Available Credit Limit is {avl}',
    [EventType.cardDeclined],
    detail: 'lowLimit',
  ),
  Template(
    'icici.card.declined.at',
    'icici',
    r'Transaction of {amt} at (?<merchant>.+?) on ICICI Bank Credit Card {card} was declined',
    [EventType.cardDeclined],
  ),
  Template(
    'icici.card.autodebit.notice',
    'icici',
    r'Minimum Amount of {min} due on ICICI Bank Credit Card {card} will be debited from ICICI Bank Savings Account {acct} on {due}',
    [EventType.cardDueReminder],
  ),
  // Standing instructions on the card: the spend SMS for the same charge moves the money.
  Template('icici.card.si.info', 'icici', r'Standing Instructions?\b', []),
  Template('icici.card.autopay.info', 'icici', r'ICICI Bank CREDIT Account {acct} will be debited for {amt}', []),
  Template(
    'icici.acct.credit.upi',
    'icici',
    r'Acct {acct} is credited with {amt} on {date} from (?<payee>.+?)(?:\.\s*UPI:|\s+UPI Ref no\.?)\s*(?<ref>\d+)',
    [EventType.accountCredit],
  ),
  Template(
    'icici.acct.credit.imps',
    'icici',
    r'ICICI Bank Account {acct} is credited with {amt} on {date} by (?<payee>[^\n]+?)\.\s*IMPS Ref\. ?no\.? ?(?<ref>\d+)',
    [EventType.accountCredit],
  ),
  Template(
    'icici.acct.interest',
    'icici',
    r'ICICI Bank Account {acct} has been credited with {amt} on {date}\.\s*Info: ?[^\n]*?Int\.Pd',
    [EventType.accountInterest],
  ),
  Template(
    'icici.acct.debit.from',
    'icici',
    r'{amt} debited from ICICI Bank Acc(?:t|ount)? {acct} on {date} (?<merchant>[^\n]+?)\.\s*Bal {bal}',
    [EventType.accountDebit],
  ),
  Template(
    'icici.acct.debit.with',
    'icici',
    r'ICICI Bank Acc(?:t|ount)? {acct} is debited with {amt} on {date} (?<merchant>[^\n]*?)\s*\.\s*Available bal: ?{bal}',
    [EventType.accountDebit],
  ),
  Template(
    'icici.acct.debit.imps',
    'icici',
    r'ICICI Bank Acct {acct} debited with {amt} on {date} & Acct (?<payee>\S+) credited\.\s*IMPS:\s*(?<ref>\d+)',
    [EventType.accountDebit],
  ),
  Template(
    'icici.acct.debit.circle',
    'icici',
    r'{amt} is debited from SAVINGS Account {acct} for .+? paid to (?<merchant>.+?) via UPI Circle\.\s*RRN: ?(?<ref>\d+)',
    [EventType.accountDebit],
  ),
  Template(
    'icici.acct.autopay.notice',
    'icici',
    r'ICICI Bank SAVINGS Account {acct} will be debited for {amt} on {due} towards Autopay for (?<merchant>[^,\n]+)',
    [EventType.preDebitNotice],
  ),
  Template(
    'icici.mandate.created',
    'icici',
    r'AutoPay mandate with \w+ is successfully created towards (?<merchant>.+?) from {date} to {due} for {max}',
    [EventType.mandateCreated],
  ),
  Template(
    'icici.mandate.revoked',
    'icici',
    r'AutoPay mandate is successfully revoked towards (?<merchant>.+?) for {max}',
    [EventType.mandateRevoked],
  ),
  // Outgoing NEFT/RTGS confirmations: the debit SMS for the same transfer moves the money.
  Template('icici.info.beneficiary', 'icici', r'credited to the Beneficiary Account', []),
  Template(
    'icici.card.debited.foreign',
    'icici',
    r'(?<fx>USD|EUR|GBP|AED|SGD) ?(?<fxamt>\d[\d,]*(?:\.\d+)?) is debited on ICICI Bank Credit Card {card} on {date}\. ?Info: ?(?<merchant>[^\n]+?)\. Available Limit',
    [EventType.cardSpendForeign],
  ),
  Template(
    'icici.card.debited',
    'icici',
    r'{amt} is debited on ICICI Bank Credit Card {card} on {date}\. ?Info: ?(?<merchant>[^\n]+?)\. Available Limit',
    [EventType.cardSpend],
  ),
  Template(
    'icici.acct.mandate.debited',
    'icici',
    r'account has been (?:successfully )?debited with {amt} towards (?<merchant>.+?) for AutoPay \w*MANDATE\.? ?RRN (?<ref>\d+)',
    [EventType.mandateDebit, EventType.accountDebit],
  ),
  // Federal (Scapia)
  Template(
    'federal.card.spend',
    'federal',
    r'txn of {amt} at (?<merchant>.+?) on your Scapia Federal (?:(?<variant>RuPay|Visa) )?credit card (?:was successful|earned you)',
    [EventType.cardSpend],
  ),
  Template(
    'federal.card.refund.from',
    'federal',
    r'Refund received of {amt} on your Scapia Federal (?:(?<variant>RuPay|Visa) )?Credit Card from (?<merchant>[^.\n]+)',
    [EventType.cardRefund],
  ),
  Template(
    'federal.card.refund',
    'federal',
    r'received a refund of {amt} from (?<merchant>.+?) on your Scapia Federal (?:(?<variant>RuPay|Visa) )?credit card',
    [EventType.cardRefund],
  ),
  Template(
    'federal.card.fuel_waiver',
    'federal',
    r'fuel surcharge waiver of {amt} for your (?:fuel )?transaction at (?<merchant>.+?) on {date} using your Scapia Federal (?:(?<variant>RuPay|Visa) )?credit card',
    [EventType.cardCashback],
    // It cancels a surcharge that is never texted, so together they move nothing.
    detail: 'waiver',
  ),
  // Mandate debits repeat the Scapia txn SMS for the same charge.
  Template('federal.card.mandate.info', 'federal', r'Federal Bank Co-branded Credit Card {card}', []),
  Template(
    'federal.card.addon',
    'federal',
    r'{amt} spent by (?<holder>.+?) at (?<merchant>.+?) using their add-on Scapia',
    [EventType.cardSpend],
    detail: 'addon',
  ),
  Template(
    'federal.card.payment',
    'federal',
    r'received your payment of {amt} towards your Scapia Federal credit card',
    [EventType.cardPaymentReceived],
  ),
  // Federal Bank savings and other cards (PennyWise shapes)
  Template(
    'federal.upi.debit',
    'federal',
    r'{amt} debited via UPI on {date}(?: [\d:]+)? to VPA (?<vpa>\S+?)\.? ?Ref No\.? ?(?<ref>\d+)',
    [EventType.accountDebit],
  ),
  Template(
    'federal.acct.debit.transfer',
    'federal',
    r'Debited {amt} from a/c {acct} on {date}(?: [\d:]+)? via (?:NEFT|IMPS|RTGS|UPI) to (?<payee>[^\n]+?)\.Ref (?<ref>\w+)\.? ?Bal {bal}',
    [EventType.accountDebit],
  ),
  Template(
    'federal.acct.credit.via',
    'federal',
    r'{amt} credited to your A/c {acct} via (?<merchant>IMPS|NEFT|RTGS|UPI) on {date}[^\n]*?Ref no (?<ref>\d+) Bal: ?{bal}',
    [EventType.accountCredit],
  ),
  Template(
    'federal.acct.received',
    'federal',
    r"you[’']ve received {amt} in your Account {acct}\..*?sent by (?<payee>.+?) on {date}",
    [EventType.accountCredit],
  ),
  Template(
    'federal.acct.deposit.cdm',
    'federal',
    r'{amt} deposited to your A/c {acct} via (?<merchant>CDM) on {date}',
    [EventType.accountCredit],
  ),
  Template(
    'federal.acct.credit.cdm',
    'federal',
    r'{amt} ?credited in your A/c {acct} on {date}[^\n]*? using (?<merchant>cash deposit machine)',
    [EventType.accountCredit],
  ),
  Template('federal.acct.credit', 'federal', r'{amt} credited to your A/c {acct} on {date}', [EventType.accountCredit]),
  Template('federal.debitcard.spend', 'federal', r'{amt} debited via card {card} at (?<merchant>.+?) on {date}', [
    EventType.accountDebit,
  ]),
  Template('federal.debitcard.failed', 'federal', r'txn of {amt} using card {card} failed due to', [
    EventType.accountDebitFailed,
  ]),
  Template(
    'federal.emandate.paid',
    'federal',
    r'payment of {amt} for (?<merchant>.+?) via e-mandate ID: ?(?<ref>\S+) on Federal Bank Debit Card {card} is processed successfully',
    [EventType.mandateDebit, EventType.accountDebit],
  ),
  Template(
    'federal.emandate.declined',
    'federal',
    r'payment of {amt} via e-mandate declined for ID: ?\S+ on Federal Bank Debit Card {card}',
    [EventType.accountDebitFailed],
  ),
  Template(
    'federal.card.spend.other',
    'federal',
    r'{amt} spent on your credit card ending with {card} at (?<merchant>.+?) on {date}',
    [EventType.cardSpend],
  ),
  // "<payee> has received Rs X from your A/c": the "Debited Rs X ... to <payee>" SMS moves the money.
  Template('federal.info.payee_received', 'federal', r'has received {amt} from your A/c', []),
  // HDFC. A debit-card identifier belongs to a savings-account alias, never a credit-card bill.
  Template(
    'hdfc.acct.withdrawal.debitcard',
    'hdfc',
    r'Withdrawn {amt} From HDFC Bank (?:Debit )?Card {card} At (?<merchant>.+?) On {date}\s*Bal {bal}',
    [EventType.accountDebit],
    detail: 'debitCardWithdrawal',
  ),
  Template(
    'hdfc.acct.mandate.paymentalert',
    'hdfc',
    r'PAYMENT ALERT!\s*{amt} deducted from HDFC Bank A/C No\.? {acct} towards (?<merchant>.+?) UMRN:\s*(?<mandateRef>[A-Za-z0-9]+)',
    [EventType.mandateDebit, EventType.accountDebit],
  ),
  Template('hdfc.card.spend', 'hdfc', r'Spent {amt} On HDFC Bank Card {card} At (?<merchant>.+?) On {date}', [
    EventType.cardSpend,
  ]),
  Template(
    'hdfc.card.declined',
    'hdfc',
    r'Transaction of {amt} Declined on HDFC Bank Credit Card {card} Reason: Domestic Online usage limit',
    [EventType.cardDeclined, EventType.cardStatus],
    detail: 'onlineLimitLow',
  ),
  Template(
    'hdfc.card.statement',
    'hdfc',
    r'HDFC Bank Credit Card {card} Statement:\s*Total due: {total}\s*Min\.due: {min}\s*Pay by {due}',
    [EventType.cardStatement],
  ),
  Template(
    'hdfc.card.payment',
    'hdfc',
    r'PAYMENT OF {amt} RECEIVED TOWARDS YOUR CREDIT CARD ENDING WITH {card} ON {date}',
    [EventType.cardPaymentReceived],
  ),
  Template(
    'hdfc.acct.credit',
    'hdfc',
    r'{amt} deposited in HDFC Bank A/c {acct} on {date} for (?<merchant>.+?)Avl bal {bal}',
    [EventType.accountCredit],
  ),
  Template(
    'hdfc.acct.update.credit',
    'hdfc',
    r'UPDATE: {amt} deposited in A/c {acct} on {date} for (?<merchant>.+?)\.\s*Avl bal: ?{bal}',
    [EventType.accountCredit],
  ),
  Template(
    'hdfc.acct.update.debit',
    'hdfc',
    r'UPDATE: {amt} debited from A/c {acct} on {date}\.\s*Info: ?(?<merchant>.+?)\.\s*Avl bal: ?{bal}',
    [EventType.accountDebit],
  ),
  Template(
    'hdfc.acct.debit.online',
    'hdfc',
    r'Amt Deducted!\s*{amt} from your HDFC Bank A/c {acct} for (?<merchant>.+?) via HDFC Bank',
    [EventType.accountDebit],
  ),
  Template(
    'hdfc.card.declined.intl',
    'hdfc',
    r'TXN DECLINED: {amt} on {date} at (?<merchant>.+?) on HDFC Bank Credit Card {card}\.\s*Reason: Intl online usage disabled',
    [EventType.cardDeclined, EventType.cardStatus],
    detail: 'intlOff',
  ),
  // Repeats the "PAYMENT OF ... RECEIVED" SMS for the same payment.
  Template(
    'hdfc.card.payment.online.info',
    'hdfc',
    r'Online Payment of {amt} vide Ref# ?\S+ was credited to your card',
    [],
  ),
  Template(
    'hdfc.cheque.pending',
    'hdfc',
    r'Cheque no\. (?<ref>\d+) for {amt} deposited in A/c {acct} is sent for clearing',
    [EventType.chequePending],
  ),
  Template(
    'hdfc.upi.sent',
    'hdfc',
    r'Sent {amt} From HDFC Bank A/C {acct} To (?<payee>.+?) On {date} Ref (?<ref>\d+)',
    [EventType.accountDebit],
  ),
  Template(
    'hdfc.acct.debit.upi',
    'hdfc',
    r'{amt} debited from (?:HDFC Bank )?A/c {acct} on {date} to (?:VPA )?(?<payee>.+?) ?\(UPI Ref No\.? ?(?<ref>\d+)\)',
    [EventType.accountDebit],
  ),
  Template(
    'hdfc.acct.netbanking',
    'hdfc',
    r'Payment Successful! ?{amt} from A/c {acct} to (?<merchant>.+?) via HDFC Bank NetBanking',
    [EventType.accountDebit],
  ),
  Template(
    'hdfc.card.spend.used',
    'hdfc',
    r'{amt} used on HDFC Bank (?:\w+ )?Card at (?<merchant>.+?) on {date}[^\n]*?SMS BLOCK\w* {card}',
    [EventType.cardSpend],
  ),
  Template(
    'hdfc.card.reversal',
    'hdfc',
    r'Transaction Reversed! ?On HDFC Bank CREDIT Card {card} Amt: ?{amt} By (?<merchant>.+?)(?:\s+\d+)? On {date}',
    [EventType.cardRefund],
  ),
  // Newer HDFC wordings (2024 on).
  Template('hdfc.card.spend.lower', 'hdfc', r'{amt} spent on HDFC Bank Card {card} at (?<merchant>.+?) on {date}', [
    EventType.cardSpend,
  ]),
  Template(
    'hdfc.card.spend.youve',
    'hdfc',
    r"You've spent {amt} On HDFC Bank CREDIT Card {card} At (?<merchant>.+?) On {date}(?:.*?Avl bal: ?{avl})?",
    [EventType.cardSpend],
  ),
  Template(
    'hdfc.card.declined.pin',
    'hdfc',
    r'Purchase Declined!.*?For {amt} on {date} via HDFC Bank Credit Card {card}',
    [EventType.cardDeclined],
  ),
  Template(
    'hdfc.acct.credit.alert',
    'hdfc',
    r'Credit Alert! ?{amt} credited to HDFC Bank A/c {acct} on {date} from (?:VPA )?(?<payee>\S+)',
    [EventType.accountCredit],
  ),
  Template('hdfc.acct.received', 'hdfc', r'Received! ?{amt} in HDFC Bank A/c {acct} On {date}', [
    EventType.accountCredit,
  ]),
  Template(
    'hdfc.acct.update.debit.bank',
    'hdfc',
    r'UPDATE: {amt} debited from HDFC Bank {acct} on {date}\. ?Info: ?(?<merchant>.+?)\.(?:.*?Avl bal: ?{bal})?',
    [EventType.accountDebit],
  ),
  Template('hdfc.upi.mandate.sent', 'hdfc', r'UPI Mandate: ?Sent {amt} from HDFC Bank A/c {acct}', [
    EventType.mandateDebit,
    EventType.accountDebit,
  ]),
  // The mandate's debits move the money.
  Template('hdfc.info.mandate_set', 'hdfc', r'Mandate Set ?{amt} For ', []),
  // BillPay reminders and NACH registrations: the biller's own SMS and the debit move the money.
  Template('hdfc.info.bill_alert', 'hdfc', r'New Bill Alert: Your .+? Bill .+? of {amt} is due on {due}', []),
  Template('hdfc.info.nach', 'hdfc', r'NACH Mandate ?: ?{amt} UMRN', []),
  // AU
  Template(
    'au.card.spend.on',
    'au',
    r'{amt} spent on AU Bank Credit Card {card} on {date} at (?:UPI/)?(?<merchant>[^\n]+?)\. ?Avl Lmt',
    [EventType.cardSpend],
  ),
  Template(
    'au.card.refund',
    'au',
    r'Alert! {amt} credited to AU Bank Credit Card {card} from (?<merchant>.+?) on {date}\. ?Refund',
    [EventType.cardRefund],
  ),
  Template(
    'au.card.reminder.min_first',
    'au',
    r'Min due amt {min}, total due amt {total} is due on {due} towards AU Bank Credit Card {card}',
    [EventType.cardDueReminder],
  ),
  // A cancelled card e-mandate request moves no money.
  Template('au.info.emandate_cancelled', 'au', r'E-mandate request of .+? has been cancelled', []),
  Template(
    'au.card.spend.alert',
    'au',
    r'Alert! {amt} spent on your AU Bank Credit Card {card} at (?:UPI/)?(?<merchant>.+?) on {date} at [\d:]+ ?[ap]m\.? Avlb Bal {avl}',
    [EventType.cardSpend],
  ),
  Template(
    'au.card.declined.oops',
    'au',
    r'Txn of {amt} on your AU Bank Credit Card {card} at (?<merchant>.+?) DECLINED',
    [EventType.cardDeclined],
  ),
  Template(
    'au.card.spend',
    'au',
    r'{amt} spent (?:@|at) (?:UPI/)?(?<merchant>.+?) on AU Bank Credit Card {card} {date}',
    [EventType.cardSpend],
  ),
  Template(
    'au.card.declined.blocked',
    'au',
    r'Txn of {amt} on AU Bank Credit Card {card} was DECLINED as your card is blocked',
    [EventType.cardDeclined, EventType.cardStatus],
    detail: 'blocked',
  ),
  Template(
    'au.card.reminder',
    'au',
    r'Total due amt {total} & min due amt of {min} is due on {due} towards AU Credit Card {card}',
    [EventType.cardDueReminder],
  ),
  Template('au.card.payment', 'au', r'Payment of {amt} was credited to your Card {card} on {date}', [
    EventType.cardPaymentReceived,
  ]),
  Template(
    'au.card.cashback',
    'au',
    r'earned cashback of {amt} on your transaction of .*? on your AU Credit Card {card}',
    [EventType.cardCashback],
    detail: 'earned',
  ),
  Template('au.card.blocked', 'au', r'Your AU Bank Credit Card {card} has been blocked', [
    EventType.cardStatus,
  ], detail: 'blocked'),
  Template(
    'au.acct.debit.upi',
    'au',
    r'Dr {amt} from A/c {acct} on {date}\s*UPI/DR/(?<ref>\d+)/(?<payee>[^/]+)/[^/]*/(?<vpa>\S+)\s*Bal {bal}',
    [EventType.accountDebit],
  ),
  Template(
    'au.acct.interest',
    'au',
    r'Credited {amt} to A/c {acct} on {date} Ref (?<merchant>[^.\n]*INTEREST[^.\n]*)\. Bal {bal}',
    [EventType.accountInterest],
  ),
  Template('au.acct.credit', 'au', r'Credited {amt} to A/c {acct} on {date} Ref (?<merchant>.+?)\. Bal {bal}', [
    EventType.accountCredit,
  ]),
  Template('au.acct.charge', 'au', r'Charges of {amt} debited from A/c {acct} for (?<reason>.+?)\. Bal {bal}', [
    EventType.accountCharge,
  ]),
  Template(
    'au.acct.debit',
    'au',
    r'(?:Dr|Debited) {amt} (?:-\s*AU A/c|from A/c) {acct} (?:on )?{date}\s+(?:UPI/DR/(?<ref>\d+)/)?(?<merchant>.+?)\s+Bal {bal}',
    [EventType.accountDebit],
  ),
  Template(
    'au.acct.debit.alert',
    'au',
    r'Your AU Bank A/c No\. {acct} has been (?:Debited|Dr) with {amt} on {date} for (?<merchant>.+?)\.\s*Avl Bal: ?{bal}',
    [EventType.accountDebit],
  ),
  // Outgoing NEFT confirmation: the "Dr ... NEFT DR" SMS moves the money.
  Template('au.info.beneficiary', 'au', r'credited to beneficiary A/c', []),
  Template('au.upi.failed', 'au', r'UPI payment for {amt} to (?<merchant>.+?) has failed', [EventType.upiFailed]),
  Template(
    'au.acct.credit.short',
    'au',
    r'Cr {amt} to A/c {acct} {date} UPI/CR/(?<ref>\d+)/(?<payee>[^/\n]+)/\S*\s+Bal {bal}',
    [EventType.accountCredit],
  ),
  Template('au.acct.debit.plain', 'au', r'Debited {amt} from A/c {acct} on {date}\. ?Bal {bal}', [
    EventType.accountDebit,
  ]),
  // Kotak. A debit card spend names only the card: its digits are an alias of the account.
  Template(
    'kotak.loan.emi.debit',
    'kotak',
    r'Amount of {amt} has been debited from your Kotak bank account {acct} on {date} towards EMI for Kotak Loan A/c No\.? {loan}',
    [EventType.emiDebited],
  ),
  Template(
    'kotak.debitcard.spend',
    'kotak',
    r"You've spent {amt} thru Kotak Bank Debit Card {card} at (?<merchant>.+?) on {date}",
    [EventType.accountDebit],
    detail: 'debitCard',
  ),
  Template(
    'kotak.debitcard.refund',
    'kotak',
    r'refund of {amt} is credited to your Kotak Bank A/C no\.? {acct} for your Kotak Debit Card txn',
    [EventType.accountCredit],
  ),
  Template(
    'kotak.debit.failed',
    'kotak',
    r'Txn at (?<merchant>.+?) via Kotak Bank Debit Card {card} on {date} failed due to .+? in A/C {acct} Bal {bal}',
    [EventType.accountDebitFailed],
  ),
  Template('kotak.upi.sent', 'kotak', r'Sent {amt} from Kotak Bank AC {acct} to (?<vpa>\S+?) on {date}', [
    EventType.accountDebit,
  ]),
  Template('kotak.upi.received', 'kotak', r'Received {amt} in your Kotak Bank AC {acct} from (?<vpa>\S+?) on {date}', [
    EventType.accountCredit,
  ]),
  Template(
    'kotak.neft.credit',
    'kotak',
    r'{amt} credited to your Kotak Bank a/c {acct} via NEFT from beneficiary (?<payee>.+?)\. UTR',
    [EventType.accountCredit],
  ),
  Template('kotak.emi.due', 'kotak', r'EMI of {amt} for Kotak Loan A/C {loan} will be debited .*? on {due}', [
    EventType.emiDueReminder,
  ]),
  Template(
    'kotak.mandate.created',
    'kotak',
    r'AutoPay Mandate from {date} to {due} is successfully created towards (?<merchant>.+?) for {max}',
    [EventType.mandateCreated],
  ),
  Template(
    'kotak.mandate.revoked',
    'kotak',
    r'Revoke the UPI AutoPay Mandate of {max} towards (?<merchant>.+?) is successful',
    [EventType.mandateRevoked],
  ),
  Template('kotak.info.sms_charges', 'kotak', r'SMS alerts will be charged', []),
  Template(
    'kotak.upi.sent.short',
    'kotak',
    r'Sent {amt} from {acct} to (?<payee>.+?) on {date}\. ?UPI ref no\. ?(?<ref>\d+)',
    [EventType.accountDebit],
  ),
  Template('kotak.acct.debit', 'kotak', r'{amt} debited from your Kotak Bank AC {acct} on {date}', [
    EventType.accountDebit,
  ]),
  Template(
    'kotak.imps.received',
    'kotak',
    r'Received {amt} on {date} in your Kotak Bank A/C {acct} by an A/C linked to mobile (?<payee>\S+?)\. ?IMPS Ref no (?<ref>\d+)',
    [EventType.accountCredit],
  ),
  Template(
    'kotak.cashback',
    'kotak',
    r'Cashback of {amt} has been sent to your Kotak Bank A/c {acct}\. ?Credited on {date}',
    [EventType.accountCredit],
  ),
  Template(
    'kotak.card.spend',
    'kotak',
    r'{amt} spent on Kotak Credit Card {card} on {date} at (?:UPI-(?<ref>\d+)-)?(?<merchant>.+?)\. Avl limit {avl}',
    [EventType.cardSpend],
  ),
  Template(
    'kotak.card.refund',
    'kotak',
    r'{amt} from (?<merchant>.+?) refunded to your Kotak Credit Card {card} on {date}',
    [EventType.cardRefund],
  ),
  Template(
    'kotak.card.due',
    'kotak',
    r'Payment of {total} on Kotak Credit Card {card} is due on {due}\. ?Min due: ?{min}',
    [EventType.cardDueReminder],
  ),
  // PNB
  Template(
    'pnb.acct.debit',
    'pnb',
    r'Ac {acct} debited {amt} on {date}(?:\s+\d\d:\d\d:\d\d)?(?: to (?<payee>.+?))? thru MBS:(?<ref>\d+) ?\.Bal {bal}',
    [EventType.accountDebit],
  ),
  Template(
    'pnb.acct.charges',
    'pnb',
    r'A/c {acct} debited with {amt} towards bank charges on {date}\.?\s*Available balance: {bal}',
    [EventType.accountCharge],
  ),
  Template(
    'pnb.acct.credit',
    'pnb',
    r'Ac (?<acct>[Xx*]*\d+) Credited with {amt},? ?{date}(?:\s+\d\d:\d\d:\d\d)?\s*(?<merchant>[^\n]*?)\s*\.?\s*Aval Bal (?:Rs\.?\s*)?(?<bal>\d[\d,]*(?:\.\d+)?)(?:\s*(?<sign>CR|DR)\b)?',
    [EventType.accountCredit],
  ),
  Template(
    'pnb.acct.debit.with',
    'pnb',
    r'Ac (?<acct>[Xx*]*\d+) Debited with {amt}, ?{date}(?:\s+\d\d:\d\d:\d\d)?\s*(?<merchant>[^\n]*?)\s*\.?\s*Aval Bal (?:Rs\.?\s*)?(?<bal>\d[\d,]*(?:\.\d+)?)(?:\s*(?<sign>CR|DR)\b)?',
    [EventType.accountDebit],
  ),
  Template(
    'pnb.acct.credit.upi',
    'pnb',
    r'a/c {acct} is credited for {amt} on {date}(?:\s+\d\d:\d\d:\d\d)? through UPI\.\s*Available Bal {bal}\s*\(UPI Ref ID (?<ref>\d+)\)',
    [EventType.accountCredit],
  ),
  Template(
    'pnb.acct.credit.upi.by',
    'pnb',
    r'A/c {acct} credited (?:for|by) {amt} on {date}(?:\s+\d\d:\d\d:\d\d)? by (?<payee>.+?) thru UPI\.\s*Avl ?(?:Bal )?{bal}',
    [EventType.accountCredit],
  ),
  Template(
    'pnb.emi.debited',
    'pnb',
    r'{amt} debited from your a/c {acct} in (?<bank>.+?) to credit your a/c {loan} with us as per given mandate',
    [EventType.emiDebited],
  ),
  Template('pnb.emi.received', 'pnb', r'depositing an amount of {amt} against your Loan Ac {loan}', [
    EventType.emiReceived,
  ]),
  Template(
    'pnb.upi.debit',
    'pnb',
    r'A/c {acct} debited {amt}(?: Dt {date}(?: [\d:]+)?)? to (?<payee>.+?) thru UPI: ?(?<ref>\d+)\.* ?Bal {bal}',
    [EventType.accountDebit],
  ),
  Template('pnb.upi.credit', 'pnb', r'A/c {acct} credited {amt} From (?<payee>.+?)/UPI: ?(?<ref>\d+)\.* ?Bal {bal}', [
    EventType.accountCredit,
  ]),
  Template(
    'pnb.imps.debit',
    'pnb',
    r'a/c no {acct} is debited for {amt} on {date}(?: [\d:]+)? and a/c (?<payee>\S+) credited \(IMPS Ref no (?<ref>\d+)\)',
    [EventType.accountDebit],
  ),
  Template(
    'pnb.imps.credit',
    'pnb',
    r'a/c no {acct} is credited by {amt} on {date}(?: [\d:]+)? \(IMPS Ref no (?<ref>\d+)\)',
    [EventType.accountCredit],
  ),
  Template(
    'pnb.debitcard.spend',
    'pnb',
    r'Ac {acct} Debited by {amt} thru Debitcard {card} at (?<merchant>.+?) on {date}\. ?Aval Bal {bal}',
    [EventType.accountDebit],
  ),
  Template(
    'pnb.debitcard.rrn',
    'pnb',
    r'Ac {acct} Debited by {amt},? ?{date}(?: [\d:]+)? RRN-(?<ref>\d+) thru Debitcard {card}\.? ?Aval Bal {bal}',
    [EventType.accountDebit],
  ),
  Template(
    'pnb.atm',
    'pnb',
    r'(?:A/c|Ac) {acct} debited with {amt},? ?{date}(?: [\d:]+)? (?:thru|through) (?:Debit)?card {card}.*?on (?<merchant>(?:PNB|other bank) ATM)',
    [EventType.accountDebit],
  ),
  Template(
    'pnb.acct.debit.towards',
    'pnb',
    r'Ac {acct} debited with {amt} on {date} towards (?<merchant>[^.\n]+)\. ?Avl Bal {bal}',
    [EventType.accountDebit],
  ),
  Template(
    'pnb.card.spend',
    'pnb',
    r'PNB Credit Card {card} debited with {amt}(?: \[[^\]\n]*\])? at (?<merchant>.+?) on {date}',
    [EventType.cardSpend],
  ),
  Template('pnb.card.payment', 'pnb', r'{amt}/?-? has been received as payment towards your PNB credit card {card}', [
    EventType.cardPaymentReceived,
  ]),
  // Bajaj Housing / Bajaj Finance (flexi OD)
  Template(
    'bajajh.emi.due',
    'bajaj_housing',
    r'EMI of {amt} for loan a/c (?:no\.\s*)?{loan} is due on {due}.*?a/c (?:[Xx*]+)?(?<acctlong>\d{3,})',
    [EventType.emiDueReminder],
  ),
  Template(
    'bajajh.emi.received',
    'bajaj_housing',
    r"EMI of {amt} for Loan A/c {loan} for (?<period>\w+'\d\d) is received",
    [EventType.emiReceived],
  ),
  Template(
    'bajajf.od.drawdown',
    'bajaj_finance',
    r'Drawdown {amt} made on {date} towards your loan a/c no\. {loan} processed successfully',
    [EventType.odDrawdown],
  ),
  Template(
    'bajajf.od.drawdown_success',
    'bajaj_finance',
    r'Drawdown Success!\s*Amt {amt} for loan no\. {loan} processed with UTR (?<ref>\w+) on {date}',
    [EventType.odDrawdown],
  ),
  Template(
    'bajajf.od.repayment',
    'bajaj_finance',
    r'Part payment of {amt} received for loan {loan} with txn no\. (?<ref>\w+)',
    [EventType.odRepayment],
  ),
  // Sent a day or two after "Part payment ... received" for the same payment; derive keeps one.
  Template(
    'bajajf.od.repayment.credited',
    'bajaj_finance',
    r'Part Payment {amt} dated {date} successfully credited toward loan no\. {loan}\.',
    [EventType.odRepayment],
  ),
  // Flexi interest: the bank's own debit SMS moves the money.
  Template(
    'bajajf.info.interest_emi',
    'bajaj_finance',
    r'EMI Received!\s*EMI {amt} for loan no\. {loan} was received',
    [],
  ),
  // Limit in {amt}, what is left to draw in {avl}: used = limit − left, with no limit typed.
  Template('bajajf.od.limit', 'bajaj_finance', r'Your Flexi Loan limit is {amt}, with an available limit of {avl}', [
    EventType.odLimit,
  ]),
  // CRED repeats issuer bills: supporting evidence only
  Template(
    'cred.card.bill',
    'cred',
    r'credit card bill for (?<issuer>.+?) (?:XXXX-)?(?<card>\d{4}) has been generated\.\s*Total amount: {total}\s*Due date: {due}',
    [EventType.cardStatement],
    confidence: 0.9,
  ),
  // CRED repeats the issuer's "payment received": the issuer's SMS moves the money.
  Template('cred.info.payment', 'cred', r'Payment of {amt} has been successfully credited towards your', []),
  Template('cred.info.failed', 'cred', r'Payment of {amt} could not be processed', []),
  // Billers and insurers
  Template(
    'tgspdcl.bill',
    'tgspdcl',
    r'bill (?:is )?generated for USC No\.(?<consumer>\d+)\((?:(?<period>[A-Z]{3} \d{4})|[^)]*)\).*?of {amt} by {due}',
    [EventType.billGenerated],
  ),
  Template(
    'tgspdcl.paid',
    'tgspdcl',
    r'payment of {amt} on {date} towards Electricity Bill for USC No\.(?<consumer>\d+)',
    [EventType.billPaid],
  ),
  Template(
    'airtel.bill',
    'airtel',
    r'Bill for your Airtel Mobile\s+(?:91)?(?<consumer>[\dXx]{10}) dated {date} has been generated\.\s*Amount to be paid: {amt}\s*Due Date: {due}',
    [EventType.billGenerated],
  ),
  Template(
    'airtel.paid',
    'airtel',
    r'received payment of {amt} for your Airtel mobile\s+(?:91)?(?<consumer>[\dXx]{10})\b',
    [EventType.billPaid],
  ),
  Template(
    'airtel.paid.updated',
    'airtel',
    r'payment of {amt} is updated against your Airtel Postpaid\s+(?:91)?(?<consumer>\d{10})\b',
    [EventType.billPaid],
  ),
  Template('airtel.paid.thanks', 'airtel', r'received the payment of {amt} on {date}.*?for your Airtel number', [
    EventType.billPaid,
  ]),
  // Prepaid recharge receipt: the card or bank SMS moves the money.
  Template('airtel.info.recharge', 'airtel', r'Recharge of {amt} is successful for your Airtel Mobile', []),
  Template(
    'act.bill',
    'act',
    r'Your bill for (?<period>[A-Z]{3}-\d\d) on A/C (?<consumer>\d+) is {amt}\.\s*Due date: ?{due}',
    [EventType.billGenerated],
  ),
  Template('act.paid', 'act', r'confirmation for receipt of {amt} towards ACT Fibernet A/c No (?<consumer>\d+)', [
    EventType.billPaid,
  ]),
  Template('airtel.info.limit', 'airtel', r'credit limit has been revised', []),
  Template(
    'indane.paid',
    'indane',
    r'payment of {amt} against Order no\. (?<ref>\S+) for consumer no\. (?<consumer>\d+)',
    [EventType.billPaid],
  ),
  Template('indane.bill', 'indane', r'Invoice generated for {amt}', [EventType.billGenerated]),
  Template(
    'star.paid',
    'star_health',
    r'Premium of {amt} received for policy (?<policy>\S+?)\. Your policy is renewed till {due}',
    [EventType.insurancePaid],
  ),
  Template('star.due', 'star_health', r'Your policy (?<policy>\S+) is due for renewal on {due}\. Premium {amt}', [
    EventType.insuranceDue,
  ]),
  Template('uiic.info.certificate', 'uiic', r'INSURANCE CERTIFICATE', []),
  // Paytm's UPI AutoPay messages (":PPBL"). The bank's own debit SMS moves the money; notices
  // become dues (one per debit, see occurrences.dart). Wallet spends ("from Paytm Balance") wait
  // for wallets.
  Template(
    'paytm_autopay.notice',
    'paytm_autopay',
    r'Automatic payment of {amt} will be deducted from .+? - ?{acct}(?: on {due})? towards (?<merchant>[^\n]+?)\.(?:\s|$)',
    [EventType.preDebitNotice],
  ),
  Template(
    'paytm_autopay.notice.account',
    'paytm_autopay',
    r'automatic payment of {amt} will be debited from your account on {due} towards (?<merchant>[^\n]+?)\.(?:\s|$)',
    [EventType.preDebitNotice],
  ),
  Template(
    'paytm_autopay.upcoming',
    'paytm_autopay',
    r'upcoming automatic payment set for (?<merchant>[^,\n]+), ?{amt} will be debited from your account on {due}',
    [EventType.preDebitNotice],
  ),
  Template(
    'paytm_autopay.setup',
    'paytm_autopay',
    r'Automatic payment of {max} for (?<merchant>.+?) has been setup successfully',
    [EventType.mandateCreated],
  ),
  Template(
    'paytm_autopay.info.autopay_done',
    'paytm_autopay',
    r'automatic payment of {amt} has been successfully executed',
    [],
  ),
  Template(
    'paytm_autopay.info.payment_done',
    'paytm_autopay',
    r'Payment of {amt} has been successfully completed from your',
    [],
  ),
  // Investments and wallets: information only in v1 (D17)
  Template('ipru.sip', 'ipru_mf', r'SIP Purchase of {amt} in Folio (?<consumer>\d+).*? on {date}', [
    EventType.sipProcessed,
  ]),
  Template('axismf.refund', 'axis_mf', r'refund of {amt} has been initiated .*?SIP trxn rejection dated {date}', [
    EventType.sipRejectedRefund,
  ]),
  Template('bse.trade', 'bse', r'Trade Confirmation.*?EQ\s+Value {amt}.*?Dated {date}', [EventType.tradeConfirmation]),
  Template('nse.balance', 'nse', r'reported your Fund bal {bal}', [EventType.brokerBalance]),
  Template('epfo.balance', 'epfo', r'passbook balance against \S+ is {bal}', [EventType.epfBalance]),
  Template('swiggy.debit', 'swiggy', r'{amt} debited from your Swiggy Money', [EventType.walletDebit]),
  Template(
    'swiggy.credit',
    'swiggy',
    r'Swiggy Money is credited with a Gift card of {amt} for Refund from (?<merchant>.+?)\. Total balance is {bal}',
    [EventType.walletCredit],
  ),
  Template(
    'phonepe.giftcard',
    'phonepe',
    r"You've paid {amt} via PhonePe gift card to (?<merchant>.+?) on {date}.*?Remaining balance {bal}",
    [EventType.giftCardPayment],
  ),
  // Other card issuers
  Template('sib.card.refund', 'sib', r'received a refund of {amt} from (?<merchant>.+?) on your SIB One Credit Card', [
    EventType.cardRefund,
  ]),
  Template(
    'axis.card.credit_balance',
    'axis',
    r'credit balance of {amt}/?-? on your Axis Bank Credit Card no\. {card}',
    [EventType.cardCreditBalance],
  ),
  Template(
    'axis.card.autopay',
    'axis',
    r'AutoPay activation:\s*SUCCESSFUL\s*Txn amt: {amt}\s*Merchant: (?<merchant>.+?)\s*Axis Bank Credit Card: {card}\s*Max limit: {max}',
    [EventType.cardAutopaySetup],
  ),
  // Axis prints its card spends one field per line; a space here also matches a line break.
  Template(
    'axis.card.spend',
    'axis',
    r'Spent {amt} Axis Bank Card no\. {card} {date} [\d:]+(?: IST)? (?<merchant>.+?) /? ?Avl (?:Limit|Lmt):? {avl}',
    [EventType.cardSpend],
  ),
  Template(
    'axis.card.spend.foreign',
    'axis',
    r'Spent (?<fx>USD|EUR|GBP|AED|SGD) (?<fxamt>\d[\d,]*(?:\.\d+)?) Axis Bank Card no\. {card} {date} [\d:]+(?: IST)? (?<merchant>.+?) /? ?Avl (?:Limit|Lmt):? {avl}',
    [EventType.cardSpendForeign],
  ),
  Template(
    'axis.card.spend.cardfirst',
    'axis',
    r'Spent Card no\. {card} {amt} {date} [\d:]+(?: IST)? (?<merchant>.+?) /? ?Avl (?:Limit|Lmt):? {avl}',
    [EventType.cardSpend],
  ),
  Template(
    'axis.card.spend.cardfirst.foreign',
    'axis',
    r'Spent Card no\. {card} (?<fx>USD|EUR|GBP|AED|SGD) (?<fxamt>\d[\d,]*(?:\.\d+)?) {date} [\d:]+(?: IST)? (?<merchant>.+?) /? ?Avl (?:Limit|Lmt):? {avl}',
    [EventType.cardSpendForeign],
  ),
  // Debit card spends name the account (often fully masked) and the card in "SMS BLOCKCARD".
  Template(
    'axis.acct.debit.card',
    'axis',
    r'{amt} debited from A/c no\. (?:[Xx*]*(?<acct>\d{3,})|[Xx*y]+) on (?<merchant>.+?) {date} [\d:]+(?: IST)?\.(?:.*?BLOCKCARD {card})?',
    [EventType.accountDebit],
  ),
  Template('axis.acct.debit.for', 'axis', r'{amt} debited from A/c {acct} for (?<merchant>[^.\n]+?)\.? Avl Bal {bal}', [
    EventType.accountDebit,
  ]),
  // Reminders: the bill and the card's spend SMS move the money.
  Template('axis.info.billpay', 'axis', r'Fetch and Pay bill of {amt} due on {due}', []),
  Template('axis.info.autodebit', 'axis', r'will be auto-debited via Axis Bank Card', []),
  Template(
    'sib.onecard.spend',
    'sib',
    r"You[’']ve (?:made an? [\w-]+ of|[\w-]+(?:\s[\w-]+){0,3}? for) {amt} (?:at|on) (?<merchant>.+?) on card ending {card}",
    [EventType.cardSpend],
  ),
  Template(
    'hsbc.card.spend',
    'hsbc',
    r'HSBC Credit Card {card} used at (?<merchant>.+?) for {amt} on {date}\.? Avl limit {avl}; due {owed}',
    [EventType.cardSpend],
  ),
  Template(
    'hsbc.card.foreign',
    'hsbc',
    r'HSBC Credit Card {card} used at (?<merchant>.+?) for (?<fx>[A-Z]{3}) (?<fxamt>\d[\d,]*(?:\.\d+)?) on {date}\.? Avl limit {avl}; due {owed}',
    [EventType.cardSpendForeign],
  ),
  Template('hsbc.card.payment', 'hsbc', r'received a payment of {amt} for credit card ending {card} on {date}', [
    EventType.cardPaymentReceived,
  ]),
  Template(
    'hsbc.card.spend.creditcard',
    'hsbc',
    r'HSBC creditcard {card} used at (?<merchant>.+?) for {amt} on {date}',
    [EventType.cardSpend],
  ),
  Template(
    'hsbc.acct.credit.with',
    'hsbc',
    r'A/c (?:\d+-)?{acct} is credited with {amt}[^\n]*? as (?:NEFT|IMPS|RTGS) from [^\n]*? of (?<payee>.+?) ?\.',
    [EventType.accountCredit],
  ),
  Template(
    'hsbc.acct.credit.to',
    'hsbc',
    r'{amt} is credited to your A/c (?:\d+-)?{acct} as (?:NEFT|IMPS|RTGS) from [^\n]*? of (?<payee>.+?) ?\.',
    [EventType.accountCredit],
  ),
  Template(
    'hsbc.acct.paid',
    'hsbc',
    r'{amt} is paid from (?:your A/c|account) (?:\d+-)?{acct} to (?<payee>.+?) on (?:{date}|\w+)',
    [EventType.accountDebit],
  ),
  // Debit card digits are printed half-masked ("XXXXX71xx"): only the account's bank is known.
  Template('hsbc.debitcard.for', 'hsbc', r'HSBC Debit Card \S+ for {amt} on {date} at (?<merchant>.+?) ?\.', [
    EventType.accountDebit,
  ]),
  Template('hsbc.debitcard.at', 'hsbc', r'HSBC Debit Card \S+ at (?<merchant>.+?) ?\. for {amt} on {date}', [
    EventType.accountDebit,
  ]),
  // Outgoing NEFT confirmation: the debit SMS for the same transfer moves the money.
  Template('hsbc.info.beneficiary', 'hsbc', r'has been credited to the .+? A/c .+? of ', []),
  Template(
    'sib.card.spend.paid',
    'sib',
    r'paid {amt} at (?<merchant>.+?) with your SIB One Credit Card ending in {card}',
    [EventType.cardSpend],
  ),
  Template('sib.card.spend', 'sib', r'{amt} spent at (?<merchant>.+?) on your SIB One Credit Card {card}', [
    EventType.cardSpend,
  ]),
  Template(
    'apollo.receipt',
    'apollo',
    r'Download your bill here .*? for {amt} Thank you for shopping with (?<merchant>.+)',
    [EventType.merchantReceipt],
  ),
  // ---- Banks ported from PennyWise. Some shapes (marked "from PennyWise's field patterns")
  // had no sample message there and are rebuilt from its per-field regexes.
  // SBI
  Template(
    'sbi.upi.debit',
    'sbi',
    r'A/C {acct} debited by (?:Rs\.? ?)?(?<amt>\d[\d,]*(?:\.\d+)?) on (?:date )?{date} trf to (?<payee>.+?) Ref ?no ?(?<ref>\d+)',
    [EventType.accountDebit],
  ),
  Template(
    'sbi.upi.credit',
    'sbi',
    r'A/c ?{acct}-? ?credited by {amt} on {date}(?: transfer from (?<payee>.+?)| by)? ?\(?Ref ?no ?(?<ref>\d+)',
    [EventType.accountCredit],
  ),
  Template(
    'sbi.debitcard.spend',
    'sbi',
    r'transaction number (?<ref>\d+) for {amt} by SBI Debit Card {card} done at (?<merchant>.+?) on {date}',
    [EventType.accountDebit],
  ),
  // From PennyWise's field patterns.
  Template('sbi.atm.yono', 'sbi', r'Yono Cash {amt} w/d@(?<merchant>SBI ATM \w+)', [EventType.accountDebit]),
  Template('sbi.acct.debit', 'sbi', r'{amt} debited from A/c {acct} on {date}', [EventType.accountDebit]),
  // SBI Card
  Template(
    'sbicard.card.spend',
    'sbicard',
    r'{amt} spent on your SBI Credit Card ending (?:with )?{card}(?: at (?<merchant>.+?))? on {date}',
    [EventType.cardSpend],
  ),
  Template(
    'sbicard.card.payment',
    'sbicard',
    r'payment of {amt} has been credited to your SBI Credit Card ending (?:with )?{card}',
    [EventType.cardPaymentReceived],
  ),
  // Bank of Baroda (and BOBCARD)
  Template(
    'bob.acct.transfer',
    'bob',
    r'{amt} transferred from A/c {acct} to: ?(?<payee>[^.\n]+?)\. ?Total Bal: ?{bal}.*?\({date}',
    [EventType.accountDebit],
  ),
  Template(
    'bob.acct.credit.from',
    'bob',
    r'{amt} Credited to A/c {acct} from: ?(?<payee>[^.\n]+?)\. ?Total Bal: ?{bal}.*?\({date}',
    [EventType.accountCredit],
  ),
  Template('bob.acct.debit', 'bob', r'{amt} Dr\. from A/c {acct} on {date}\. ?AvlBal: ?{bal}', [
    EventType.accountDebit,
  ]),
  Template('bob.acct.credit.upi', 'bob', r'{amt} Cr\. to (?<vpa>\S+) A/c {acct} on {date}\. ?AvlBal: ?{bal}', [
    EventType.accountCredit,
  ]),
  Template(
    'bob.acct.credit.imps',
    'bob',
    r'{amt} credited to A/c {acct} via IMPS/(?<ref>\d+) by (?<payee>[^.\n]+?)\. ?AvlBal: ?{bal}',
    [EventType.accountCredit],
  ),
  Template('bob.acct.cash', 'bob', r'{amt} deposited in (?<merchant>cash) to A/c {acct} on {date}\. ?AvlBal: ?{bal}', [
    EventType.accountCredit,
  ]),
  Template('bob.acct.credit.with', 'bob', r'A/c {acct} is credited with {amt} on {date}\. ?Total Bal: ?{bal}', [
    EventType.accountCredit,
  ]),
  Template('bob.acct.credit', 'bob', r'{amt} Credited to A/c {acct} on {date}\. ?AvlBal: ?{bal}', [
    EventType.accountCredit,
  ]),
  Template(
    'bob.card.spend',
    'bob',
    r'{amt} (?:is )?spent on your BOBCARD ending {card} at (?<merchant>.+?) on {date}(?:.*?Available credit limit is {avl})?',
    [EventType.cardSpend],
  ),
  Template('bob.card.payment', 'bob', r'Payment of {amt} received for your BOBCARD ending {card} on {date}', [
    EventType.cardPaymentReceived,
  ]),
  // Canara
  Template(
    'canara.upi.debit',
    'canara',
    r'Acct {acct} Dr\. ?{amt} on {date} to (?<payee>[^;,\n]+?)[;,] ?UPI: ?(?<ref>\d+)[;,]? ?Bal {bal}',
    [EventType.accountDebit],
  ),
  // From PennyWise's field patterns.
  Template(
    'canara.upi.paid',
    'canara',
    r'{amt} paid thru A/C {acct} on {date}(?: [\d:]+)? to (?<payee>[^,;\n]+?)[,;.](?: ?UPI Ref (?<ref>\d+))?',
    [EventType.accountDebit],
  ),
  Template(
    'canara.acct.credit.transfer',
    'canara',
    r'An amount of {amt} has been credited to {acct} on {date} towards (?:NEFT|RTGS|IMPS) by Sender (?<payee>[^,\n]+),.*?Total Avail\.? ?Bal {bal}',
    [EventType.accountCredit],
  ),
  Template(
    'canara.acct.debited',
    'canara',
    r'{amt} has been DEBITED (?:to|from) your account {acct} on {date}.*?Avail\.? ?bal {bal}',
    [EventType.accountDebit],
  ),
  Template(
    'canara.acct.credited',
    'canara',
    r'{amt} has been CREDITED to your account {acct} on {date}.*?Avail\.? ?bal {bal}',
    [EventType.accountCredit],
  ),
  // Union Bank
  Template(
    'union.acct.debit',
    'union',
    r'A/c {acct} Debited for {amt} on {date}(?: [\d:]+)? by (?<merchant>.+?) ref no (?<ref>\w+) Avl Bal {bal}',
    [EventType.accountDebit],
  ),
  // From PennyWise's field patterns.
  Template(
    'union.acct.credit',
    'union',
    r'A/c {acct} Credited for {amt} on {date}(?: [\d:]+)? by (?<payee>.+?) ref no (?<ref>\w+) Avl Bal {bal}',
    [EventType.accountCredit],
  ),
  // IndusInd
  Template(
    'indusind.card.spend',
    'indusind',
    r'{amt} spent on IndusInd Card {card} on {date}(?: [\d:]+(?: ?[AP]M)?)? at (?<merchant>.+?)\. ?Avl Lmt: ?{avl}',
    [EventType.cardSpend],
  ),
  Template(
    'indusind.card.refund',
    'indusind',
    r'refund of {amt} from (?<merchant>.+?) has been credited to your IndusInd Bank Credit Card {card} on {date}',
    [EventType.cardRefund],
  ),
  Template('indusind.upi.debit', 'indusind', r'A/c {acct} debited by {amt} towards (?<vpa>\S+?)\. ?RRN: ?(?<ref>\d+)', [
    EventType.accountDebit,
  ]),
  Template(
    'indusind.upi.credit',
    'indusind',
    r'A/C {acct} credited by {amt} from (?<vpa>\S+?)\. ?RRN: ?(?<ref>\d+)(?:\. ?Avl Bal: ?(?:Rs\.? ?|INR ?)?(?<bal>\d[\d,]*(?:\.\d+)?))?',
    [EventType.accountCredit],
  ),
  Template('indusind.acct.debit.at', 'indusind', r'{amt} debited from A/c {acct} at (?<merchant>.+?) Ref (?<ref>\w+)', [
    EventType.accountDebit,
  ]),
  Template(
    'indusind.acct.debit.towards',
    'indusind',
    r'{amt} debited from your A/C {acct} towards (?<merchant>[^.\n]+)\. ?Avl BAL {bal}',
    [EventType.accountDebit],
  ),
  Template(
    'indusind.transfer.debit',
    'indusind',
    r'IndusInd Account {acct} has been debited for {amt} towards (?<merchant>IMPS|NEFT|RTGS)/(?<ref>\d+)',
    [EventType.accountDebit],
  ),
  Template(
    'indusind.transfer.credit',
    'indusind',
    r'IndusInd Account {acct} has been credited for {amt} towards (?<merchant>IMPS|NEFT|RTGS)/(?<ref>\d+)',
    [EventType.accountCredit],
  ),
  Template(
    'indusind.acct.credit.from',
    'indusind',
    r'account {acct} is credited by {amt} on {date} received from account [Xx*\d]+/(?<payee>[^(\n]+?) \((?:IMPS )?Ref no\.? ?(?<ref>\d+)',
    [EventType.accountCredit],
  ),
  Template(
    'indusind.ach.debit',
    'indusind',
    r'IndusInd A/C Debited; ?{amt} Ref-[^\n]*/(?<merchant>[^/\n]+?)\. ?Bal {bal}',
    [EventType.accountDebit],
  ),
  // Fixed-deposit interest stays in the deposit; deposits aren't tracked.
  Template('indusind.info.deposit_interest', 'indusind', r'Net interest {amt} paid on your IndusInd Deposit', []),
  // IDFC First
  Template(
    'idfc.card.spend.foreign',
    'idfc',
    r'(?<fx>USD|EUR|GBP|AED|SGD) (?<fxamt>\d[\d,]*(?:\.\d+)?) spent on your IDFC FIRST Bank Credit Card ending {card} at (?<merchant>.+?) on {date}',
    [EventType.cardSpendForeign],
  ),
  Template(
    'idfc.card.spend',
    'idfc',
    r'{amt} spent on your IDFC FIRST Bank Credit Card ending {card} at (?<merchant>.+?) on {date}(?:.*?Avbl Limit: ?{avl})?',
    [EventType.cardSpend],
  ),
  Template(
    'idfc.acct.debit.payee',
    'idfc',
    r'A/c {acct} debited by {amt} on {date}; ?(?<payee>.+?) credited\. ?RRN (?<ref>\d+)',
    [EventType.accountDebit],
  ),
  Template('idfc.acct.debit', 'idfc', r'A/C {acct} is debited by {amt} on {date}.*?New Bal ?: ?{bal}', [
    EventType.accountDebit,
  ]),
  Template(
    'idfc.acct.interest',
    'idfc',
    r'A/C {acct} is credited by {amt} on {date}[^.\n]*? for (?<merchant>[^.\n]*interest)\. ?New Bal ?: ?{bal}',
    [EventType.accountInterest],
  ),
  Template('idfc.acct.credit', 'idfc', r'A/C {acct} is credited by {amt} on {date}.*?New Bal ?: ?{bal}', [
    EventType.accountCredit,
  ]),
  // An IPO application block on an unnamed account: no money moves until allotment.
  Template('idfc.info.asba', 'idfc', r'ASBA application for .+? is received', []),
  // Yes Bank
  Template('yes.card.spend', 'yes', r'{amt} spent on YES BANK Card {card} @(?:UPI_)?(?<merchant>.+?) {date}', [
    EventType.cardSpend,
  ]),
  Template('yes.card.due', 'yes', r'Yes Bank Credit Card payment of {total} is due by {due}', [
    EventType.cardDueReminder,
  ]),
  // IDBI (from PennyWise's field patterns)
  Template(
    'idbi.upi.debit',
    'idbi',
    r'IDBI Bank Acct {acct} debited for {amt}(?: on {date})?; ?(?<payee>[^.\n]+?) credited',
    [EventType.accountDebit],
  ),
  Template('idbi.mandate.debit', 'idbi', r'debited with {amt} towards (?<merchant>.+?) for (?:AutoPay )?\w*MANDATE', [
    EventType.mandateDebit,
    EventType.accountDebit,
  ]),
  Template('idbi.acct.credit', 'idbi', r'Acct {acct} (?:is )?credited with {amt}', [EventType.accountCredit]),
  // Bank of India
  Template(
    'boi.upi.debit',
    'boi',
    r'{amt} debited A/c ?{acct} and credited to (?<payee>.+?) via UPI Ref No (?<ref>\d+) on {date}',
    [EventType.accountDebit],
  ),
  Template(
    'boi.upi.credit',
    'boi',
    r'{amt} credited (?:to )?A/c ?{acct} and debited from (?<payee>.+?) via UPI Ref No (?<ref>\d+) on {date}',
    [EventType.accountCredit],
  ),
  Template(
    'boi.cash.deposit',
    'boi',
    r'Cash {amt} deposited in your account {acct} from (?<merchant>Cash Acceptor Machine)[^\n]*? ON {date}\. ?Available balance {bal}',
    [EventType.accountCredit],
  ),
  Template(
    'boi.acct.credit',
    'boi',
    r'{amt} Credited in your Ac {acct} on {date} By (?:NEFTINWARD )?(?:(?<ref>[A-Z0-9]+)/)?(?<payee>[^\n]+?) ?\.Avl Bal (?<bal>\d[\d,]*(?:\.\d+)?)',
    [EventType.accountCredit],
  ),
  // Indian Bank
  Template('indian.upi.debit', 'indian', r'A/c {acct} debited {amt} on {date} to (?<payee>.+?)\. ?UPI: ?(?<ref>\d+)', [
    EventType.accountDebit,
  ]),
  Template(
    'indian.upi.credit',
    'indian',
    r'{amt} credited to a/c {acct} on {date} by a/c linked to VPA (?<vpa>\S+) \(UPI Ref no (?<ref>\d+)\)',
    [EventType.accountCredit],
  ),
  Template(
    'indian.transfer.credit',
    'indian',
    r'{amt} credited to A/c {acct} on {date}(?: at [\d:]+)? UTR: ?(?<ref>[^/\s]+)/(?:NEFT|RTGS|IMPS)/(?<payee>[^/\n]+?) ?/ ?Avl Bal- ?{bal}',
    [EventType.accountCredit],
  ),
  Template(
    'indian.upi.sent',
    'indian',
    r'Sent {amt} from A/c {acct} on {date} to (?<payee>.+?)\. ?RRN ?(?<ref>\d+)\. ?Avl Bal {bal}',
    [EventType.accountDebit],
  ),
  Template('indian.acct.credit.by', 'indian', r'A/c {acct} is credited by {amt} Total Bal ?: ?{bal}.*?as on: ?{date}', [
    EventType.accountCredit,
  ]),
  Template('indian.acct.debit.by', 'indian', r'A/c {acct} is debited by {amt} Total Bal ?: ?{bal}.*?as on: ?{date}', [
    EventType.accountDebit,
  ]),
  Template('indian.atm', 'indian', r'{amt} withdrawn from (?<merchant>ATM at .+?) on {date}', [EventType.accountDebit]),
  Template('indian.acct.deposit', 'indian', r'{amt} deposited to a/c {acct} on {date}', [EventType.accountCredit]),
  Template('indian.acct.credit', 'indian', r'{amt} credited to a/c {acct} on {date}', [EventType.accountCredit]),
  // Central Bank of India
  Template(
    'central.transfer.credit',
    'central',
    r'{amt} credited to your A/c {acct} on {date} through (?:NEFT|RTGS|IMPS)[^\n]*? By[.\s](?<payee>.+?)-CBoI',
    [EventType.accountCredit],
  ),
  // From PennyWise's field patterns.
  Template(
    'central.acct.credit',
    'central',
    r'(?:A/c|account) {acct} (?:is )?Credited by {amt}(?: on {date})?[^\n]*?Total Bal {bal}',
    [EventType.accountCredit],
  ),
  Template(
    'central.acct.debit',
    'central',
    r'(?:A/c|account) {acct} (?:is )?Debited by {amt}(?: on {date})?[^\n]*?Total Bal {bal}',
    [EventType.accountDebit],
  ),
  // Standard Chartered
  Template(
    'scb.upi.debit',
    'scb',
    r'a/c {acct} is debited for {amt} on {date}(?: [\d:]+)? and credited to a/c (?<payee>[Xx*\d]+) \(UPI Ref no (?<ref>\d+)\)',
    [EventType.accountDebit],
  ),
  Template(
    'scb.acct.credit',
    'scb',
    r'there is an? (?<merchant>NEFT|RTGS|IMPS) credit of {amt} in your account {acct} on {date}\.? ?Available Balance: ?{bal}',
    [EventType.accountCredit],
  ),
  // American Express: card numbers end in five digits.
  Template(
    'amex.card.spend',
    'amex',
    r'spent {amt} on your AMEX card \*+ ?(?<card>\d{4,5}) at (?<merchant>.+?) on {date}',
    [EventType.cardSpend],
  ),
  // Payments banks (Airtel and IPPB from PennyWise's field patterns) and the post office
  Template(
    'airtel_pb.credit',
    'airtel_pb',
    r'Airtel Payments Bank a/c(?: {acct})? is credited with {amt}\.? ?Txn ID:? ?(?<ref>\w+)',
    [EventType.accountCredit],
  ),
  Template(
    'airtel_pb.debit',
    'airtel_pb',
    r'{amt} debited from Airtel Payments Bank a/c(?: {acct})? Txn ID:? ?(?:(?<ref>\d+)|\S+) Bal: ?(?:Rs\.? ?)?(?<bal>\d[\d,]*(?:\.\d+)?)',
    [EventType.accountDebit],
  ),
  Template(
    'ippb.upi.debit',
    'ippb',
    r'A/C {acct} Debit {amt} for UPI to (?<vpa>\S+?) on {date}(?: [\d:]+)? Ref (?<ref>\d+)',
    [EventType.accountDebit],
  ),
  Template(
    'ippb.upi.credit',
    'ippb',
    r'received a payment of {amt}(?: in (?:your )?a/c {acct})?(?: on {date}(?: [\d:]+)?)? from (?<payee>.+?) thru IPPB',
    [EventType.accountCredit],
  ),
  Template('dop.acct.credit', 'dop', r'Account No\. {acct} CREDIT with amount {amt} on {date}\. ?Balance: ?{bal}', [
    EventType.accountCredit,
  ]),
  Template('dop.acct.debit', 'dop', r'Account No\. {acct} DEBIT with amount {amt} on {date}\. ?Balance: ?{bal}', [
    EventType.accountDebit,
  ]),
  // UCO
  Template(
    'uco.acct.debit',
    'uco',
    r'A/c {acct} (?:has been )?Debited with {amt}(?: on {date})? by (?<merchant>[^.\n]+?)\.? ?Avl Bal',
    [EventType.accountDebit],
  ),
  Template(
    'uco.acct.credit',
    'uco',
    r'A/c {acct} (?:has been )?Credited with {amt}(?: on {date})? by (?<payee>[^.\n]+?)\.? ?Avl Bal',
    [EventType.accountCredit],
  ),
  Template('uco.acct.debit.from', 'uco', r'{amt} debited from A/c {acct} by (?<merchant>[^.\n]+?)\.? ?Avl Bal', [
    EventType.accountDebit,
  ]),
  // Indian Overseas Bank prints two account digits: too few to tell accounts apart.
  Template(
    'iob.upi.credit',
    'iob',
    r'a/c no\. [Xx*]*\d+ is credited (?:by|with) {amt} on {date}[^\n]*? from (?<payee>[^(\n]+?) ?\(UPI Ref no (?<ref>\d+)\)',
    [EventType.accountCredit],
  ),
  // From PennyWise's field patterns.
  Template(
    'iob.upi.debit',
    'iob',
    r'a/c no\. [Xx*]*\d+ is debited (?:by|for) {amt} on {date}[^\n]*? (?:to|for) (?<payee>[^(\n]+?) ?\(UPI Ref no (?<ref>\d+)\)',
    [EventType.accountDebit],
  ),
  // Punjab & Sind
  Template(
    'psb.acct.credit',
    'psb',
    r'A/c No {acct} Credited with {amt}--(?<merchant>[^(\n]*?) ?\(CLR BAL (?<bal>\d[\d,]*(?:\.\d+)?) ?(?<sign>CR|DR)\)\({date}',
    [EventType.accountCredit],
  ),
  Template(
    'psb.acct.debit',
    'psb',
    r'A/c No {acct} Debited with {amt}--(?<merchant>[^(\n]*?) ?\(CLR BAL (?<bal>\d[\d,]*(?:\.\d+)?) ?(?<sign>CR|DR)\)\({date}',
    [EventType.accountDebit],
  ),
  // South Indian Bank (its OneCard is the separate "sib" sender)
  Template(
    'southindian.upi.debit',
    'southindian',
    r'UPI debit: ?{amt},? A/c {acct}, ?{date}(?: [\d:]+)? RRN: ?(?<ref>\d+)\.? ?Bal: ?{bal}',
    [EventType.accountDebit],
  ),
  Template(
    'southindian.upi.info.debit',
    'southindian',
    r'UPI debit: ?(?:INR )?{amt} in A/c {acct}\. ?Info: ?UPI/\w+/(?<ref>\d+)/ ?(?<payee>.+?) on {date}(?: [\d:]+)?\. ?Final balance is {bal}',
    [EventType.accountDebit],
  ),
  Template(
    'southindian.upi.info.credit',
    'southindian',
    r'UPI Credit: ?(?:INR )?{amt} in A/c {acct}\. ?Info: ?UPI/\w+/(?<ref>\d+)/ ?(?<payee>.+?) on {date}(?: [\d:]+)?\. ?Final balance is {bal}',
    [EventType.accountCredit],
  ),
  Template(
    'southindian.acct.credit',
    'southindian',
    r'A/c {acct} is credited with {amt} Info: ?(?:IMPS|NEFT|RTGS|UPI)/\w+/(?<ref>\d+)/ ?(?<payee>[^.\n]+?)\. ?Final balance is {bal}',
    [EventType.accountCredit],
  ),
  Template('southindian.debitcard', 'southindian', r'A/c {acct} DEBIT: ?{amt} (?<merchant>.+?) Bal: ?{bal}', [
    EventType.accountDebit,
  ]),
  // Karnataka Bank
  Template('karnataka.upi.debit', 'karnataka', r'a/c {acct} debited for {amt} on {date} trf to (?<payee>.+?)\. ?UPI:', [
    EventType.accountDebit,
  ]),
  // From PennyWise's field patterns.
  Template('karnataka.acct.debit', 'karnataka', r'Account x?(?<acct>\d{3,})x? has been DEBITED for {amt}', [
    EventType.accountDebit,
  ]),
  Template('karnataka.acct.credit', 'karnataka', r'a/c {acct} is credited by {amt}', [EventType.accountCredit]),
  // Kerala Bank prints amounts without a currency
  Template(
    'keralabank.acct.credit',
    'keralabank',
    r'A/c no {acct} is credited with (?:Rs\.? ?)?(?<amt>\d[\d,]*(?:\.\d+)?) on {date} by (?<payee>[^.\n]+?)(?:\.|\s+Balance)',
    [EventType.accountCredit],
  ),
  Template(
    'keralabank.acct.debit',
    'keralabank',
    r'A/c no {acct} is debited with (?:Rs\.? ?)?(?<amt>\d[\d,]*(?:\.\d+)?) on {date} by (?<merchant>[^.\n]+?)(?:\.|\s+Balance)',
    [EventType.accountDebit],
  ),
  // Kerala Gramin Bank
  Template('kgb.upi.debit', 'kgb', _upiPairDebit, [EventType.accountDebit]),
  Template(
    'kgb.upi.credit',
    'kgb',
    r'Account {acct} is credited with {amt} on {date}(?: [\d:]+)? from (?<vpa>\S+?)\. ?UPI Ref\. ?no\. ?(?<ref>\d+)',
    [EventType.accountCredit],
  ),
  // City Union Bank
  Template('cub.upi.debit', 'cub', _upiPairDebit, [EventType.accountDebit]),
  Template('cub.upi.credit', 'cub', _upiPairCredit, [EventType.accountCredit]),
  Template(
    'cub.acct.credit',
    'cub',
    r'Savings No {acct} credited with {amt} towards (?<merchant>[^\n]+?) on {date}\. ?Avl Bal (?:Rs\.? ?|INR ?)?(?<bal>\d[\d,]*(?:\.\d+)?)',
    [EventType.accountCredit],
  ),
  Template(
    'cub.acct.debit',
    'cub',
    r'Savings No {acct} debited with {amt} towards (?<merchant>[^\n]+?) on {date}\. ?Avl Bal (?:Rs\.? ?|INR ?)?(?<bal>\d[\d,]*(?:\.\d+)?)',
    [EventType.accountDebit],
  ),
  // Saraswat
  Template(
    'saraswat.acct.credit',
    'saraswat',
    r'A/c no\. {acct} is credited with {amt} on {date} towards (?<merchant>[^\n]+?)\. ?Current Bal is {bal}',
    [EventType.accountCredit],
  ),
  Template(
    'saraswat.acct.debit',
    'saraswat',
    r'account no\. ending with {acct} is debited with {amt} on {date} for (?<merchant>.+?)\.? ?Current Bal is {bal}',
    [EventType.accountDebit],
  ),
  // Equitas
  Template(
    'equitas.upi.debit',
    'equitas',
    r'{amt} debited via UPI from Equitas A/c {acct} -Ref: ?(?<ref>\d+) on {date} to (?<payee>.+?)\. ?Avl Bal is {bal}',
    [EventType.accountDebit],
  ),
  Template(
    'equitas.upi.credit',
    'equitas',
    r'{amt} credited via UPI to Equitas A/c {acct} -Ref: ?(?<ref>\d+) on {date} from (?<payee>.+?)\. ?Avl Bal is {bal}',
    [EventType.accountCredit],
  ),
  // Jana
  Template(
    'jana.upi.credit',
    'jana',
    r'acct {acct} is credited with {amt} on {date} from (?<payee>.+?)\. ?UPI Ref no (?<ref>\d+)',
    [EventType.accountCredit],
  ),
  Template(
    'jana.upi.debit',
    'jana',
    r'acct {acct} is debited with {amt} on {date} to (?<payee>.+?)\. ?UPI Ref no (?<ref>\d+)',
    [EventType.accountDebit],
  ),
  // Bandhan
  Template(
    'bandhan.upi.debit',
    'bandhan',
    r'{amt} debited from A/c {acct} towards UPI/DR/(?<ref>\w+)/(?<payee>.+?) Value {date} ?\. ?Clear Bal is {bal}',
    [EventType.accountDebit],
  ),
  Template(
    'bandhan.upi.credit',
    'bandhan',
    r'{amt} deposited to A/c {acct} towards UPI/CR/(?<ref>\w+)/(?<payee>[^/\n]+)/\S* on {date} ?\. ?Clear Bal is {bal}',
    [EventType.accountCredit],
  ),
  Template(
    'bandhan.acct.interest',
    'bandhan',
    r'account {acct} is credited with {amt} on {date} towards (?<merchant>interest)',
    [EventType.accountInterest],
  ),
  Template(
    'bandhan.acct.credit',
    'bandhan',
    r'account {acct} is credited with {amt} on {date} towards (?<merchant>[^.\n]+)',
    [EventType.accountCredit],
  ),
  // Dhanlaxmi
  Template(
    'dhanlaxmi.upi.debit',
    'dhanlaxmi',
    r'{amt} is debited from A/c {acct} on {date}[^\n]*?UPI TXN: ?/(?<ref>\d+)[^\n]*?Aval Bal is {bal}',
    [EventType.accountDebit],
  ),
  Template(
    'dhanlaxmi.upi.credit',
    'dhanlaxmi',
    r'{amt} is credited to A/c {acct} on {date}[^\n]*?UPI TXN: ?/(?<ref>\d+)[^\n]*?Aval Bal is {bal}',
    [EventType.accountCredit],
  ),
  Template('dhanlaxmi.upi.pair.credit', 'dhanlaxmi', _upiPairCredit, [EventType.accountCredit]),
  Template('dhanlaxmi.upi.pair.debit', 'dhanlaxmi', _upiPairDebit, [EventType.accountDebit]),
  // J&K Bank (from PennyWise's field patterns)
  Template(
    'jkbank.acct.debit',
    'jkbank',
    r'(?:A/c {acct} )?Debited by {amt} at [\d:]+ by (?<merchant>[^\n]+?)(?:\.|\s+Available)',
    [EventType.accountDebit],
  ),
  Template(
    'jkbank.acct.credit',
    'jkbank',
    r'(?:A/c {acct} )?Credited by {amt} at [\d:]+ by (?<payee>[^\n]+?)(?:\.|\s+Available)',
    [EventType.accountCredit],
  ),
  // NSDL Payments Bank
  Template(
    'nsdlpb.upi.debit',
    'nsdlpb',
    r'A/c {acct} debited {amt} on {date} for (?:linked )?(?<vpa>\S+?)\. ?UPI Ref (?<ref>\d+)',
    [EventType.accountDebit],
  ),
  Template('nsdlpb.upi.credit', 'nsdlpb', r'A/c no {acct} is credited for {amt} on {date} \(UPI Ref No (?<ref>\d+)\)', [
    EventType.accountCredit,
  ]),
  // Jio Payments Bank (from PennyWise's field patterns)
  Template(
    'jiopb.upi.credit',
    'jiopb',
    r'JPB A/c {acct} (?:is )?credited with {amt}[^\n]*?UPI/CR/(?<ref>\d+)/(?<payee>[^.\n]+?)(?:\.|$)',
    [EventType.accountCredit],
  ),
  Template('jiopb.upi.sent', 'jiopb', r'{amt} Sent from {acct}[^\n]*?UPI/DR/(?<ref>\d+)/(?<payee>[^.\n]+?)(?:\.|$)', [
    EventType.accountDebit,
  ]),
  Template('jiopb.acct.debit', 'jiopb', r'JPB A/c {acct} (?:is )?debited with {amt}', [EventType.accountDebit]),
  // slice (small finance bank account and credit card)
  Template(
    'slice.upi.sent',
    'slice',
    r'{amt} sent from a/c {acct} on {date} to (?<payee>.+?) \(UPI Ref: ?(?<ref>\d+)\)',
    [EventType.accountDebit],
  ),
  Template(
    'slice.upi.received',
    'slice',
    r'{amt} received in (?:slice )?a/c {acct} on {date} from (?<payee>.+?) via UPI \(Ref ID: ?(?<ref>\d+)\)',
    [EventType.accountCredit],
  ),
  Template(
    'slice.transfer.received',
    'slice',
    r'{amt} received in a/c {acct} from (?<payee>.+?) on {date} \((?:NEFT|IMPS|RTGS) Ref No\.? ?(?<ref>\w+)\)',
    [EventType.accountCredit],
  ),
  Template('slice.upi.got', 'slice', r"You[’']ve got {amt} from (?<payee>.+?) in your slice bank a/c {acct}", [
    EventType.accountCredit,
  ]),
  Template(
    'slice.autopay.paid',
    'slice',
    r'paid {amt} from slice a/c {acct} to (?<merchant>.+?) on {date} via UPI AutoPay',
    [EventType.mandateDebit, EventType.accountDebit],
  ),
  Template(
    'slice.autopay.revoked',
    'slice',
    r'UPI AutoPay for (?<merchant>.+?) from slice a/c {acct} for {max} is revoked',
    [EventType.mandateRevoked],
  ),
  Template('slice.debitcard', 'slice', r'transaction of {amt} at (?<merchant>.+?) from a/c {acct} is successful', [
    EventType.accountDebit,
  ]),
  Template(
    'slice.card.spend',
    'slice',
    r'{amt} spent on your (?:slice )?credit card(?: {card})? at (?<merchant>.+?)(?: on {date}|\.)',
    [EventType.cardSpend],
  ),
  Template(
    'slice.card.declined',
    'slice',
    r'slice credit card transaction of {amt} on (?<merchant>.+?) (?:was declined|failed|was unsuccessful)',
    [EventType.cardDeclined],
  ),
  Template('slice.card.txn', 'slice', r'slice credit card transaction of {amt} on (?<merchant>.+?) is successful', [
    EventType.cardSpend,
  ]),
  // Jupiter's Edge card (CSB Bank). Dates are month-first ("3/18/26"), so none is read.
  Template(
    'jupiter.card.spend',
    'jupiter',
    r'{amt} debited to your Edge CSB Bank (?:RuPay )?Credit Card ending {card}',
    [EventType.cardSpend],
  ),
];
