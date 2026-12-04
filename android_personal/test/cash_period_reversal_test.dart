import 'package:flutter_test/flutter_test.dart';
import 'package:sweet_studio_personal/core/calculator_core.dart';
import 'package:sweet_studio_personal/data/models.dart';

MoneyTransaction tx(String id, TransactionKind kind, {String? reverses}) => MoneyTransaction(
  id: id, kind: kind, category: 'Тест', amountCents: 10000,
  accountId: 'account', accountName: 'Касса', reversesId: reverses,
  occurredAt: id == 'original' ? '2026-11-30' : '2026-12-01',
);

void main() {
  for (final kind in [TransactionKind.income, TransactionKind.expense]) {
    test('period reversal looks up original $kind from full history', () {
      final original = tx('original', kind);
      final reversal = tx('reversal', TransactionKind.reversal, reverses: original.id);
      final originalPeriod = netCashTotals([original], history: [original, reversal]);
      expect(originalPeriod.netCents, kind == TransactionKind.income ? 10000 : -10000);
      final reversalPeriod = netCashTotals([reversal], history: [original, reversal]);
      expect(reversalPeriod.netCents, kind == TransactionKind.income ? -10000 : 10000);
      expect(reversalPeriod.unresolvedReversalCount, 0);
      final both = netCashTotals([original, reversal], history: [original, reversal]);
      expect(both.netCents, 0);
    });
  }

  test('missing or invalid original cannot be assigned a presumed sign', () {
    final missing = tx('missing', TransactionKind.reversal, reverses: 'absent');
    final transfer = tx('original', TransactionKind.transfer);
    final invalid = tx('invalid', TransactionKind.reversal, reverses: 'original');
    final result = netCashTotals([missing, invalid], history: [transfer, missing, invalid]);
    expect(result.unresolvedReversalCount, 2);
    expect(result.incomeCents, 0);
    expect(result.expenseCents, 0);
    expect(result.netCents, 0);
  });
}
