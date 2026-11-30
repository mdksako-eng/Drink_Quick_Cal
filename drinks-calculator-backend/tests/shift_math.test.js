/**
 * Shift / cash-up arithmetic — no database required.
 *
 * Covers the Z-report rules:
 *   - sales, collected and "on the tab" come from the orders in the window
 *   - expected cash = opening float + collected − payouts
 *   - the variance is counted − expected (negative = the till is short)
 *   - a staff member closes their own shift; a manager closes anyone's
 *   - one open shift per person, and a float / count may never be negative
 *
 * Run with: npm test
 */
const {
  methodLane,
  summariseOrders,
  summarisePayments,
  summariseRepayments,
  summariseShift,
  cashVariance,
  isOpen,
  canCloseShift,
  openShiftProblem,
  validateOpeningFloat,
  validateClose,
} = require('../utils/shiftMath');

const openShift = {
  id: 5,
  company_id: 7,
  staff_user_id: 11,
  status: 'open',
  opening_float: '5000.00',
  cash_payouts: '0',
  cash_counted: null,
};

const closedShift = { ...openShift, status: 'closed', cash_counted: '23000.00' };

const staff = { id: 11, role: 'Staff', company_id: 7 };
const otherStaff = { id: 12, role: 'Staff', company_id: 7 };
const manager = { id: 9, role: 'Manager', company_id: 7 };
const admin = { id: 1, role: 'Administrator', company_id: null };

describe('order totals for the shift window', () => {
  test('splits sales, collected and credit', () => {
    const totals = summariseOrders([
      { total_amount: '2000.00', amount_paid: '2000.00' },
      { total_amount: '3000.00', amount_paid: '1000.00' },
      { total_amount: 500, amount_paid: 500 },
    ]);
    expect(totals.orderCount).toBe(3);
    expect(totals.sales).toBe(5500);
    expect(totals.collected).toBe(3500);
    expect(totals.onCredit).toBe(2000);
  });

  test('an empty shift sold nothing', () => {
    const totals = summariseOrders([]);
    expect(totals.orderCount).toBe(0);
    expect(totals.sales).toBe(0);
    expect(totals.onCredit).toBe(0);
  });

  test('missing amounts are treated as zero', () => {
    const totals = summariseOrders([
      { total_amount: null, amount_paid: undefined },
    ]);
    expect(totals.sales).toBe(0);
    expect(totals.collected).toBe(0);
  });
});

describe('payment methods', () => {
  test('groups successful payments by method', () => {
    const totals = summarisePayments([
      { payment_method: 'MTN', amount: '1000.00', status: 'success' },
      { payment_method: 'Orange', amount: '2500.00', status: 'SUCCESS' },
      { payment_method: 'MTN', amount: '500.00', status: 'completed' },
    ]);
    expect(totals.byMethod.MTN).toBe(1500);
    expect(totals.byMethod.Orange).toBe(2500);
    expect(totals.total).toBe(4000);
  });

  test('a failed payment never reaches the report', () => {
    const totals = summarisePayments([
      { payment_method: 'MTN', amount: 1000, status: 'failed' },
      { payment_method: 'MTN', amount: 2000, status: 'pending' },
    ]);
    expect(totals.total).toBe(0);
    expect(totals.byMethod.MTN).toBeUndefined();
  });

  test('a payment with no method is still counted', () => {
    const totals = summarisePayments([{ amount: 700, status: 'success' }]);
    expect(totals.byMethod.other).toBe(700);
    expect(totals.total).toBe(700);
  });
});

describe('the Z-report of a shift', () => {
  test('expected cash is float + collected − payouts', () => {
    const summary = summariseShift({
      shift: { ...openShift, cash_payouts: '1000.00' },
      orders: [
        { total_amount: '2000.00', amount_paid: '2000.00' },
        { total_amount: '3000.00', amount_paid: '1000.00' },
      ],
    });
    expect(summary.openingFloat).toBe(5000);
    expect(summary.collected).toBe(3000);
    expect(summary.payouts).toBe(1000);
    expect(summary.expectedCash).toBe(7000);
    expect(summary.onCredit).toBe(2000);
  });

  test('an open shift has no count and no variance yet', () => {
    const summary = summariseShift({ shift: openShift, orders: [] });
    expect(summary.counted).toBeNull();
    expect(summary.variance).toBeNull();
  });

  test('a closed shift reports counted and the variance', () => {
    const summary = summariseShift({
      shift: closedShift,
      orders: [{ total_amount: '20000.00', amount_paid: '20000.00' }],
    });
    // 5000 float + 20000 collected = 25000 expected, 23000 counted.
    expect(summary.expectedCash).toBe(25000);
    expect(summary.variance).toBe(-2000);
  });

  test('the method breakdown is passed through', () => {
    const summary = summariseShift({
      shift: openShift,
      orders: [],
      payments: [{ payment_method: 'MTN', amount: 4000, status: 'success' }],
    });
    expect(summary.byMethod.MTN).toBe(4000);
    expect(summary.paymentsTotal).toBe(4000);
  });
});

describe('returns and the drawer', () => {
  test('only a CASH return is taken off the expected cash', () => {
    const summary = summariseShift({
      shift: openShift,
      orders: [{ total_amount: '10000.00', amount_paid: '10000.00' }],
      returns: {
        returnCount: 2,
        returnUnits: 2,
        returnValue: 4000,
        cashReturnValue: 1000,
        providerReturnValue: 3000,
      },
    });
    // 5000 float + 10000 collected = 15000; only the 1000 CASH refund leaves the till.
    expect(summary.expectedCash).toBe(14000);
    expect(summary.cashReturnValue).toBe(1000);
    expect(summary.providerReturnValue).toBe(3000);
    // Net sales still nets off BOTH lanes: the sale really did shrink.
    expect(summary.netSales).toBe(6000);
  });

  test('a lane-unaware caller keeps the old cash reading', () => {
    const summary = summariseShift({
      shift: openShift,
      orders: [{ total_amount: '1000.00', amount_paid: '1000.00' }],
      returns: { returnCount: 1, returnUnits: 1, returnValue: 500 },
    });
    // 5000 float + 1000 − 500 = 5500, exactly as before the split.
    expect(summary.expectedCash).toBe(5500);
    expect(summary.cashReturnValue).toBe(500);
    expect(summary.providerReturnValue).toBe(0);
  });

  test('a shift with no returns reports zero in both lanes', () => {
    const summary = summariseShift({ shift: openShift, orders: [] });
    expect(summary.returnValue).toBe(0);
    expect(summary.cashReturnValue).toBe(0);
    expect(summary.providerReturnValue).toBe(0);
  });
});

describe('cash variance', () => {
  test('negative when the till is short, positive when it is over', () => {
    expect(cashVariance({ counted: 8000, expectedCash: 10000 })).toBe(-2000);
    expect(cashVariance({ counted: 10500, expectedCash: 10000 })).toBe(500);
  });

  test('rounds away floating point noise', () => {
    expect(cashVariance({ counted: 0.1 + 0.2, expectedCash: 0 })).toBe(0.3);
  });
});

describe('shift state and permissions', () => {
  test('open vs closed', () => {
    expect(isOpen(openShift)).toBe(true);
    expect(isOpen(closedShift)).toBe(false);
    expect(isOpen(null)).toBe(false);
  });

  test('a staff member closes their own shift', () => {
    expect(canCloseShift({ user: staff, shift: openShift }).ok).toBe(true);
  });

  test('a staff member cannot close someone else\u2019s shift', () => {
    const result = canCloseShift({ user: otherStaff, shift: openShift });
    expect(result.ok).toBe(false);
    expect(result.reason).toMatch(/own shift/i);
  });

  test('a manager or administrator closes anyone\u2019s shift', () => {
    expect(canCloseShift({ user: manager, shift: openShift }).ok).toBe(true);
    expect(canCloseShift({ user: admin, shift: openShift }).ok).toBe(true);
  });

  test('the owner may always close', () => {
    const result = canCloseShift({
      user: otherStaff,
      shift: openShift,
      isOwner: true,
    });
    expect(result.ok).toBe(true);
  });

  test('one open shift at a time per person', () => {
    expect(openShiftProblem([]).ok).toBe(true);
    expect(openShiftProblem([openShift]).ok).toBe(false);
    expect(openShiftProblem([openShift]).reason).toMatch(
      /already have an open shift/i
    );
  });

  test('the float and the count may not be negative', () => {
    expect(validateOpeningFloat('5000').ok).toBe(true);
    expect(validateOpeningFloat('5000').amount).toBe(5000);
    expect(validateOpeningFloat(-1).ok).toBe(false);
    expect(validateClose({ shift: openShift, cashCounted: -5 }).ok).toBe(false);
  });

  test('a closed shift cannot be closed twice', () => {
    const result = validateClose({ shift: closedShift, cashCounted: 1000 });
    expect(result.ok).toBe(false);
    expect(result.reason).toMatch(/already closed/i);
  });
});

// ---------------------------------------------------------------- the five pots
// Money at the end of a shift is in ONE place, and only the drawer can be counted.
// Before this split the report summed `amount_paid` whatever the method, so every
// mobile-money sale made the drawer look short by exactly its value, and the change
// handed back looked like cash kept.
describe('which pot a sale belongs to', () => {
  test('the app names, provider rails and the legacy default', () => {
    expect(methodLane('cash')).toBe('cash');
    expect(methodLane('mtnMobileMoney')).toBe('mtn');
    expect(methodLane('MTN MoMo')).toBe('mtn');
    expect(methodLane('orangeMoney')).toBe('orange');
    expect(methodLane('card')).toBe('card');
    expect(methodLane('visa')).toBe('card');
    expect(methodLane('paypal')).toBe('other');
    // A row that predates the column is read as cash — what the report did before,
    // so the change can never make a drawer look fuller than it used to.
    expect(methodLane(null)).toBe('cash');
    expect(methodLane('')).toBe('cash');
  });
});

describe('the five pots — where the money actually is', () => {
  test('a mobile-money sale never enters the drawer', () => {
    const summary = summariseShift({
      shift: openShift, // float 5000
      orders: [
        { total_amount: '10000.00', amount_paid: '10000.00', payment_method: 'cash' },
        { total_amount: '20000.00', amount_paid: '20000.00', payment_method: 'mtnMobileMoney' },
      ],
    });
    // float 5000 + cash 10000 — the MTN 20000 is on the phone, not in the box.
    expect(summary.cashSales).toBe(10000);
    expect(summary.expectedCash).toBe(15000);
    expect(summary.lanes.mtn.sales).toBe(20000);
    expect(summary.lanes.mtn.net).toBe(20000);
    expect(summary.lanes.cash.net).toBe(10000);
  });

  test('change is not cash kept', () => {
    // An 8 500 sale paid with a 10 000 note: 1 500 goes back over the counter.
    const summary = summariseShift({
      shift: openShift, // float 5000
      orders: [{
        total_amount: '8500.00',
        amount_paid: '10000.00',
        balance: '1500.00',
        payment_method: 'cash',
      }],
    });
    expect(summary.collected).toBe(10000); // what was handed over
    expect(summary.cashSales).toBe(8500); // what stayed in the box
    expect(summary.expectedCash).toBe(13500); // NOT 15000
  });

  test('a tab is a debt: not cash, and not a mobile-money receipt', () => {
    const summary = summariseShift({
      shift: openShift,
      orders: [{
        total_amount: '5000.00',
        amount_paid: '3000.00',
        tab_amount: '2000.00',
        payment_method: 'cash',
      }],
    });
    expect(summary.onCredit).toBe(2000);
    expect(summary.cashSales).toBe(3000);
    expect(summary.expectedCash).toBe(8000); // 5000 float + 3000 cash
    expect(summary.lanes.credit.net).toBe(2000);
  });

  test('the electronic rails are separate lines, in separate pots', () => {
    const summary = summariseShift({
      shift: openShift,
      orders: [
        { total_amount: '1000.00', amount_paid: '1000.00', payment_method: 'mtnMobileMoney' },
        { total_amount: '2000.00', amount_paid: '2000.00', payment_method: 'orangeMoney' },
        { total_amount: '3000.00', amount_paid: '3000.00', payment_method: 'card' },
      ],
    });
    expect(summary.expectedCash).toBe(5000); // the float only
    expect(summary.lanes.mtn.sales).toBe(1000);
    expect(summary.lanes.orange.sales).toBe(2000);
    expect(summary.lanes.card.sales).toBe(3000);
  });

  test('a cash debt repayment enters the drawer; a mobile-money one does not', () => {
    const summary = summariseShift({
      shift: openShift,
      orders: [],
      repayments: [
        { kind: 'payment', amount: '4000.00', method: 'cash' },
        { kind: 'payment', amount: '6000.00', method: 'mtnMobileMoney' },
        // A charge is a debt being created, not money coming in.
        { kind: 'charge', amount: '9999.00', method: 'cash' },
      ],
    });
    expect(summary.cashRepayments).toBe(4000);
    expect(summary.repayments.total).toBe(10000);
    expect(summary.expectedCash).toBe(9000); // 5000 float + 4000
    expect(summary.lanes.mtn.repayments).toBe(6000);
    expect(summary.lanes.cash.repayments).toBe(4000);
  });

  test('a provider refund is never taken off the drawer', () => {
    const summary = summariseShift({
      shift: openShift,
      orders: [{ total_amount: '10000.00', amount_paid: '10000.00', payment_method: 'cash' }],
      returns: {
        returnCount: 1,
        returnUnits: 1,
        returnValue: 2000,
        cashReturnValue: 0,
        providerReturnValue: 2000,
      },
    });
    expect(summary.expectedCash).toBe(15000); // 5000 float + 10000 cash, untouched
    expect(summary.providerReturnValue).toBe(2000);
    expect(summary.lanes.cash.refunds).toBe(0);
  });

  test('a row with no method is read as cash, exactly as before the split', () => {
    const summary = summariseShift({
      shift: openShift,
      orders: [{ total_amount: '1000.00', amount_paid: '1000.00' }],
    });
    expect(summary.cashSales).toBe(1000);
    expect(summary.expectedCash).toBe(6000);
  });
});

describe('repayments on their own', () => {
  test('only kind "payment" is money in, and each keeps its method', () => {
    const totals = summariseRepayments([
      { kind: 'payment', amount: 1500, method: 'orangeMoney' },
      { kind: 'charge', amount: 1500, method: 'cash' },
      { kind: 'payment', amount: null, method: 'cash' },
    ]);
    expect(totals.total).toBe(1500);
    expect(totals.byLane.orange).toBe(1500);
    expect(totals.cash).toBe(0);
  });

  test('an empty ledger is zero everywhere', () => {
    const totals = summariseRepayments([]);
    expect(totals.total).toBe(0);
    expect(totals.cash).toBe(0);
    expect(totals.byLane.mtn).toBe(0);
  });
});
