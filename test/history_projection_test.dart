import 'package:flutter_test/flutter_test.dart';
import 'package:khata/services/history_projection.dart';

void main() {
  group('HistoryProjection', () {
    test('keeps original record date when a later payment updates the record', () {
      final entries = HistoryProjection.build(
        hisabs: [
          {
            'id': 'bill-1',
            'title': 'Fertilizer',
            'category': 'Khet',
            'amount': '50000',
            'date': '2026-11-27T10:00:00',
            'updatedAt': '2026-11-30T14:00:00',
            'payments': [
              {
                'amount': 20000,
                'direction': 'Diya',
                'date': '2026-11-28T12:00:00',
                'balanceAfter': 30000,
              },
            ],
          },
        ],
        khet: const [],
        members: const [],
        products: const [],
      );

      final original = entries.singleWhere((entry) => entry.title == 'Fertilizer');
      final payment = entries.singleWhere((entry) => entry.title == 'Payment · Fertilizer');
      expect(original.date, DateTime(2026, 11, 27, 10));
      expect(payment.date, DateTime(2026, 11, 28, 12));
      expect(payment.subtitle, contains('₹20000'));
      expect(payment.subtitle, contains('Remaining ₹30000'));
    });

    test('shows person-to-person payments with person, amount and saved date once', () {
      final entries = HistoryProjection.build(
        hisabs: [
          {
            'id': 'person-payment-1',
            'title': 'Person payment · Paise liye',
            'paymentKind': 'PERSON_PAYMENT',
            'entryType': 'PAYMENT',
            'personName': 'Abhi',
            'category': 'Khet',
            'direction': 'RECEIVED',
            'amount': '30000',
            'balanceAfter': 10000,
            'date': '2026-11-28T19:40:00',
          },
        ],
        khet: const [],
        members: const [],
        products: const [],
      );

      expect(entries, hasLength(1));
      expect(entries.single.title, contains('Abhi'));
      expect(entries.single.title, contains('आपको पैसे मिले'));
      expect(entries.single.subtitle, contains('₹30000'));
      expect(entries.single.date, DateTime(2026, 11, 28, 19, 40));
    });

    test('classifies purchase payments as KHET and shows absolute paid amount', () {
      final entries = HistoryProjection.build(
        hisabs: const [],
        khet: [
          {
            'id': 'vendor-payment-1',
            'type': 'KHET_PURCHASE_PAYMENT',
            'vendorName': 'Shop',
            'direction': 'Diya',
            'amount': 1500,
            'balanceAfter': 3500,
            'date': '2026-11-28T15:00:00',
          },
        ],
        members: const [],
        products: const [],
      );

      expect(entries, hasLength(1));
      expect(entries.single.type, 'KHET');
      expect(entries.single.title, 'दुकानदार को भुगतान');
      expect(entries.single.subtitle, contains('₹1500'));
      expect(entries.single.date, DateTime(2026, 11, 28, 15));
    });

    test('includes Khet expenses, tractor work, purchases and their payments', () {
      final entries = HistoryProjection.build(
        hisabs: [
          {
            'id': 'expense-1',
            'category': 'Khet',
            'entryType': 'EXPENSE',
            'title': 'Tractor rent',
            'personName': 'Ramesh',
            'amount': 3000,
            'totalAmount': 3000,
            'paidAmount': 500,
            'balance': 2500,
            'date': '2026-11-25T10:00:00',
            'payments': [
              {
                'amount': 500,
                'direction': 'Diya',
                'date': '2026-11-26T11:00:00',
                'balanceBefore': 3000,
                'balanceAfter': 2500,
              },
            ],
          },
        ],
        khet: [
          {
            'id': 'tractor-1',
            'type': 'TRACTOR',
            'title': 'Rotavator',
            'customerName': 'Mohan',
            'totalAmount': 5000,
            'paidAmount': 1000,
            'balance': 4000,
            'date': '2026-11-24T09:00:00',
            'payments': [
              {
                'amount': 1000,
                'direction': 'Diya',
                'date': '2026-11-27T12:00:00',
                'balanceBefore': 5000,
                'balanceAfter': 4000,
              },
            ],
          },
          {
            'id': 'purchase-1',
            'type': 'KHET_PURCHASE',
            'title': 'DAP',
            'vendorName': 'Shop',
            'totalAmount': 2000,
            'paidAmount': 500,
            'balance': 1500,
            'date': '2026-11-23T08:00:00',
            'payments': [
              {
                'amount': 500,
                'direction': 'Diya',
                'date': '2026-11-28T13:00:00',
                'balanceBefore': 2000,
                'balanceAfter': 1500,
              },
            ],
          },
        ],
        members: const [],
        products: const [],
      );

      final expense = entries.singleWhere((e) => e.title == 'Tractor rent');
      expect(expense.type, 'KHET');
      expect(expense.subtitle, contains('Pending ₹2500'));
      expect(entries.any((e) => e.title == 'Payment · Tractor rent'), isTrue);

      final tractorPayment = entries.singleWhere((e) => e.title == 'Payment · Rotavator');
      expect(tractorPayment.type, 'KHET');
      expect(tractorPayment.subtitle, contains('Before ₹5000'));
      expect(tractorPayment.subtitle, contains('Remaining ₹4000'));

      expect(entries.any((e) => e.title == 'DAP'), isTrue);
      expect(entries.any((e) => e.title == 'Payment · DAP'), isTrue);
    });

    test('shows sale details and puts same-time initial payment above sale', () {
      final entries = HistoryProjection.build(
        hisabs: [
          {
            'id': 'sale-1',
            'category': 'Khet',
            'entryType': 'SALE',
            'direction': 'SALE',
            'title': 'Gehu',
            'saleQuantityKg': 250,
            'saleRate': 2500,
            'saleRateUnit': 'Quintal',
            'totalAmount': 6250,
            'amount': '6250',
            'paidAmount': 3000,
            'balance': 3250,
            'personName': 'Buyer',
            'date': '2026-11-29T07:43:00',
            'createdAt': '2026-11-29T07:43:00',
            'payments': [
              {
                'amount': 3000,
                'direction': 'RECEIVED',
                'date': '2026-11-29T07:43:00',
                'enteredAt': '2026-11-29T07:43:00',
                'balanceBefore': 6250,
                'balanceAfter': 3250,
              },
            ],
          },
        ],
        khet: const [],
        members: const [],
        products: const [],
      );

      expect(entries, hasLength(1));
      final sale = entries.single;
      expect(sale.title, 'बेचा · Gehu');
      expect(sale.type, 'KHET');
      expect(sale.subtitle, contains('Quantity · 250 kg'));
      expect(sale.subtitle, contains('Rate · ₹2500 / Quintal'));
      expect(sale.subtitle, contains('Received ₹3000'));
      expect(sale.subtitle, contains('To receive ₹3250'));
    });

    test('keeps the payment made during the original save inside the parent history card', () {
      final entries = HistoryProjection.build(
        hisabs: const [],
        khet: [
          {
            'id': 'tractor-initial-payment',
            'type': 'TRACTOR',
            'title': 'Super',
            'totalAmount': 1000,
            'paidAmount': 500,
            'balance': 500,
            'date': '2026-11-29T11:25:00',
            'createdAt': '2026-11-29T11:25:00',
            'payments': [
              {
                'amount': 500,
                'direction': 'Diya',
                'date': '2026-11-29T11:25:00',
                'isInitial': true,
                'balanceBefore': 1000,
                'balanceAfter': 500,
              },
              {
                'amount': 200,
                'direction': 'Diya',
                'date': '2026-11-29T11:35:00',
                'enteredAt': '2026-11-29T11:35:00',
                'isInitial': false,
                'balanceBefore': 500,
                'balanceAfter': 300,
              },
            ],
          },
        ],
        members: const [],
        products: const [],
      );

      final parent = entries.singleWhere((entry) => entry.title == 'Super');
      expect(parent.subtitle, contains('Paid ₹500'));
      expect(parent.subtitle, contains('Pending ₹500'));
      expect(entries.where((entry) => entry.title == 'Payment · Super'), hasLength(1));
      final laterPayment = entries.singleWhere((entry) => entry.title == 'Payment · Super');
      expect(laterPayment.subtitle, contains('Diya · ₹200'));
      expect(laterPayment.subtitle, contains('Before ₹500'));
      expect(laterPayment.subtitle, contains('Remaining ₹300'));
    });

    test('uses parent date instead of inventing today when payment date is absent', () {
      final entries = HistoryProjection.build(
        hisabs: [
          {
            'id': 'bill-2',
            'title': 'Old bill',
            'category': 'Khet',
            'amount': '1000',
            'date': '2026-11-20T09:00:00',
            'payments': [{'amount': 200, 'direction': 'Diya'}],
          },
        ],
        khet: const [],
        members: const [],
        products: const [],
      );

      final payment = entries.singleWhere((entry) => entry.title == 'Payment · Old bill');
      expect(payment.date, DateTime(2026, 11, 20, 9));
    });

    test('includes water cash payments, water exchange and work settlement by activity date', () {
      final entries = HistoryProjection.build(
        hisabs: const [],
        khet: [
          {
            'id': 'pani-1',
            'type': 'PANI',
            'contact': 'Abhi',
            'wellType': 'Tubewell',
            'date': '2026-11-27T10:00:00',
            'waterCashPaymentHistory': [
              {
                'amount': 500,
                'direction': 'Diya',
                'date': '2026-11-28T11:00:00',
                'balanceBefore': 600,
                'balanceAfter': 100,
              },
              {
                'amount': 0,
                'direction': 'WorkSettlement',
                'date': '2026-11-29T12:00:00',
                'balanceBefore': 100,
                'balanceAfter': 0,
                'note': 'Khet mein hal chalwaya',
              },
            ],
            'waterExchangeHistory': [
              {
                'minutes': 30,
                'date': '2026-11-28T13:00:00',
                'balanceBefore': 60,
                'balanceAfter': 30,
                'note': 'Pani ka badla',
              },
            ],
          },
        ],
        members: const [],
        products: const [],
      );

      final waterPayment = entries.singleWhere((entry) => entry.title.startsWith('Water payment'));
      final workSettlement = entries.singleWhere((entry) => entry.title.startsWith('Work settlement'));
      final waterExchange = entries.singleWhere((entry) => entry.title.startsWith('Water settlement'));

      expect(waterPayment.type, 'PANI');
      expect(waterPayment.title, contains('Abhi · Tubewell'));
      expect(waterPayment.subtitle, contains('₹500'));
      expect(waterPayment.date, DateTime(2026, 11, 28, 11));
      expect(workSettlement.subtitle, contains('Khet mein hal chalwaya'));
      expect(workSettlement.date, DateTime(2026, 11, 29, 12));
      expect(waterExchange.subtitle, contains('30 min'));
      expect(waterExchange.date, DateTime(2026, 11, 28, 13));
    });
    test('backdated entry sorts by the time it was entered, but displays its backdated date', () {
      final entries = HistoryProjection.build(
        hisabs: [
          {
            'id': 'backdated',
            'title': 'Old work entered today',
            'date': '2026-11-20T08:00:00',
            'createdAt': '2026-11-30T19:00:00',
            'amount': 100,
          },
          {
            'id': 'recent',
            'title': 'Earlier entry today',
            'date': '2026-11-30T18:00:00',
            'createdAt': '2026-11-30T18:00:00',
            'amount': 200,
          },
        ],
        khet: const [],
        members: const [],
        products: const [],
      );
      expect(entries.first.title, 'Old work entered today');
      expect(entries.first.date, DateTime(2026, 11, 20, 8));
      expect(entries.first.sortDate, DateTime(2026, 11, 30, 19));
    });

    test('normalizes legacy literal newline escapes in visible text', () {
      final entries = HistoryProjection.build(
        hisabs: [
          {
            'id': 'legacy-text',
            'title': r'Khet\nka kaam',
            'category': 'Khet',
            'note': r'Pehli line\nDusri line',
            'date': '2026-11-28T10:00:00',
          },
        ],
        khet: const [],
        members: const [],
        products: const [],
      );

      expect(entries.single.title, 'Khet\nka kaam');
      expect(entries.single.subtitle, contains('Pehli line\nDusri line'));
      expect(entries.single.title, isNot(contains(r'\n')));
    });

  });
}
