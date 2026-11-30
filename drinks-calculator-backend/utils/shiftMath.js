// utils/shiftMath.js
// Pure shift / cash-up arithmetic for the Z-report. No Express, no DB writes —
// so every number below is unit tested.
//
// A shift belongs to the staff member who opened it (one open shift per user,
// enforced by a partial unique index). Its Z-report is computed from the orders
// taken inside its time window and then FROZEN onto the row when it closes, so
// a report that was printed once never changes afterwards.

/** Money helper: Postgres NUMERIC arrives as a string ("5000.00"). */
function num(value) {
  if (value == null || value === '') return 0;
  const parsed = typeof value === 'number' ? value : parseFloat(value);
  return Number.isFinite(parsed) ? parsed : 0;
}

/** Rounds to 2 decimals so float noise never shows up in a variance. */
function money(value) {
  return Math.round(num(value) * 100) / 100;
}

// ---------------------------------------------------------------- the five pots
// Money at the end of a shift is in ONE of these places, and only the first one is a
// drawer somebody can count:
//   cash    the box under the counter        → counted, has a variance
//   mtn     the shop's MTN MoMo account      → no count, reconciled on the phone
//   orange  the shop's Orange Money account  → no count
//   card    the CamerPay settlement          → no count, reconciled on the dashboard
//   credit  a customer's tab (a debt)        → not money at the counter at all
// A sale was previously summed as "amount paid" whatever the method, which put every
// mobile-money sale in the drawer and made an honest cashier look short.
const refundRecord = require('./refundRecord');

const LANES = ['cash', 'mtn', 'orange', 'card', 'other'];

/**
 * Which pot a sale's money went into.
 *
 * The app writes the till's PaymentMethod name ('cash', 'mtnMobileMoney',
 * 'orangeMoney', 'card'); a CamerPay collection may store its own rail ('mtn',
 * 'orange', 'card'); a row that predates the column has nothing. A missing method is
 * read as CASH on purpose: it is what the report did before this split, so the change
 * can never make a drawer look fuller than it used to.
 */
function methodLane(value) {
  const canonical = refundRecord.canonicalMethod(value);
  if (!canonical) return 'cash';
  return LANES.includes(canonical) ? canonical : 'other';
}

/**
 * The UNPAID part of a sale: `tab_amount` when the row carries it, otherwise the old
 * reading (total − paid). Never negative, so an overpayment cannot invent a debt.
 */
function orderTab(order) {
  const total = num(order && order.total_amount);
  const paid = num(order && order.amount_paid);
  if (order && order.tab_amount != null) {
    return Math.max(0, money(num(order.tab_amount)));
  }
  return Math.max(0, money(total - paid));
}

/**
 * The money the shop KEPT on a sale — what physically landed in a lane.
 *
 * NOT `amount_paid`: that is what the customer handed over, and the change went back
 * across the counter. A 10 000 note for an 8 500 sale leaves 8 500 in the drawer, not
 * 10 000 — the difference used to read as a shortage.
 */
function orderKept(order) {
  const total = num(order && order.total_amount);
  return Math.max(0, money(total - orderTab(order)));
}

/**
 * Money a customer handed over against their TAB (kind 'payment') — not a sale.
 *
 * Only the CASH part moves `expectedCash`; a mobile-money repayment sits in that
 * phone account. The contract also means a repayment is never counted twice in one
 * shift: `method` decides the pot.
 */
function summariseRepayments(rows) {
  const byLane = { cash: 0, mtn: 0, orange: 0, card: 0, other: 0 };
  let total = 0;
  for (const row of rows || []) {
    if (!row || String(row.kind || '') !== 'payment') continue;
    const amount = num(row.amount);
    if (!(amount > 0)) continue;
    total += amount;
    byLane[methodLane(row.method)] += amount;
  }
  return {
    total: money(total),
    cash: money(byLane.cash),
    byLane: {
      cash: money(byLane.cash),
      mtn: money(byLane.mtn),
      orange: money(byLane.orange),
      card: money(byLane.card),
      other: money(byLane.other),
    },
  };
}

/**
 * Totals for the orders taken during a shift.
 *  - sales       = what was billed (order totals)
 *  - collected   = what was actually paid at the counter
 *  - onCredit    = what went on a tab (balance)
 */
/**
 * Totals for the orders taken during a shift.
 *  - sales       = what was billed (order totals)
 *  - collected   = what was handed over at the counter (before change)
 *  - onCredit    = what went on a tab (balance)
 *  - laneSales   = what the shop KEPT, per pot (cash / mtn / orange / card / other)
 */
function summariseOrders(orders) {
  let sales = 0;
  let collected = 0;
  let tab = 0;
  const laneSales = { cash: 0, mtn: 0, orange: 0, card: 0, other: 0 };
  for (const order of orders || []) {
    sales += num(order && order.total_amount);
    collected += num(order && order.amount_paid);
    tab += orderTab(order);
    laneSales[methodLane(order && order.payment_method)] += orderKept(order);
  }
  return {
    orderCount: (orders || []).length,
    sales: money(sales),
    collected: money(collected),
    onCredit: money(tab),
    // What a drawer can be asked to hold: CASH sales only.
    cashSales: money(laneSales.cash),
    laneSales: {
      cash: money(laneSales.cash),
      mtn: money(laneSales.mtn),
      orange: money(laneSales.orange),
      card: money(laneSales.card),
      other: money(laneSales.other),
    },
  };
}

/**
 * The mobile-money / cash breakdown, when the caller passes the shift's
 * successful payment transactions (they carry the method).
 */
function summarisePayments(payments) {
  const byMethod = {};
  let counted = 0;
  for (const payment of payments || []) {
    const status = (payment && payment.status ? String(payment.status) : '').toLowerCase();
    if (status && status !== 'success' && status !== 'successful' && status !== 'completed') {
      continue;
    }
    const method = (payment && payment.payment_method)
      ? String(payment.payment_method)
      : 'other';
    const amount = num(payment && payment.amount);
    byMethod[method] = money(num(byMethod[method]) + amount);
    counted += amount;
  }
  return { byMethod, total: money(counted) };
}

/**
 * The whole Z-report for a shift window.
 * `payments` is optional: without it the report still works from the orders
 * (a till with no network keeps taking sales). `returns` is the Returns ledger of
 * the window (see utils/orderReturn.js).
 */
function summariseShift({ shift, orders, payments, voids, returns, repayments }) {
  const openingFloat = money(shift && shift.opening_float);
  const payouts = money(shift && shift.cash_payouts);
  const orderTotals = summariseOrders(orders);
  const paymentTotals = summarisePayments(payments);
  const repaymentTotals = summariseRepayments(repayments);
  const voidTotals = voids || { voidCount: 0, voidValue: 0 };
  const returnTotals = returns || { returnCount: 0, returnUnits: 0, returnValue: 0 };
  // A caller that is not lane-aware (an older report, or a test) passes only the
  // total; the whole of it is then treated as cash. That is exactly the reading the
  // report had before the split, so it can never invent a shortfall.
  const cashReturned = num(
    returnTotals.cashReturnValue != null
      ? returnTotals.cashReturnValue
      : returnTotals.returnValue
  );

  // What should be in the drawer: the float, plus the money that actually landed in
  // the drawer (CASH sales, after change and after any tab), plus CASH repayments of
  // customers' debts, minus anything paid out of the till, minus the money handed back
  // over the counter for returned items.
  //
  // 💸 A mobile-money sale never enters this figure: that money is on the shop's phone
  // account, so counting it here would report a shortage of exactly its value. Before
  // this split the report summed `amount_paid` whatever the method, and an honest
  // cashier was accused of the difference.
  const expectedCash = money(
    openingFloat +
      orderTotals.cashSales +
      repaymentTotals.cash -
      payouts -
      cashReturned
  );
  const counted = shift && (shift.status === 'closed' || shift.cash_counted != null)
    ? money(shift.cash_counted)
    : null;

  // The five pots, one line each. `cash` is the only one with a drawer and therefore
  // the only one with a variance; the others are money already at the phone/bank, and
  // their refunds are reported in `providerReturnValue` (CamerPay is not split by rail
  // yet — showing a zero there would claim there was none).
  const cashLaneSales = money(orderTotals.laneSales.cash + repaymentTotals.byLane.cash);
  const lanes = {
    cash: {
      sales: orderTotals.laneSales.cash,
      repayments: repaymentTotals.byLane.cash,
      refunds: money(cashReturned),
      net: money(cashLaneSales - cashReturned),
    },
    mtn: {
      sales: orderTotals.laneSales.mtn,
      repayments: repaymentTotals.byLane.mtn,
      refunds: null,
      net: money(orderTotals.laneSales.mtn + repaymentTotals.byLane.mtn),
    },
    orange: {
      sales: orderTotals.laneSales.orange,
      repayments: repaymentTotals.byLane.orange,
      refunds: null,
      net: money(orderTotals.laneSales.orange + repaymentTotals.byLane.orange),
    },
    card: {
      sales: orderTotals.laneSales.card,
      repayments: repaymentTotals.byLane.card,
      refunds: null,
      net: money(orderTotals.laneSales.card + repaymentTotals.byLane.card),
    },
    other: {
      sales: orderTotals.laneSales.other,
      repayments: repaymentTotals.byLane.other,
      refunds: null,
      net: money(orderTotals.laneSales.other + repaymentTotals.byLane.other),
    },
    credit: {
      sales: orderTotals.onCredit,
      repayments: 0,
      refunds: 0,
      net: orderTotals.onCredit,
    },
  };

  return {
    openingFloat,
    payouts,
    expectedCash,
    counted,
    variance: counted == null ? null : money(counted - expectedCash),
    byMethod: paymentTotals.byMethod,
    paymentsTotal: paymentTotals.total,
    // Corrections made after the fact, shown separately: the sales above are
    // net of them, so a manager can always see what was cancelled and why the
    // till does not match an older printout.
    voidCount: num(voidTotals.voidCount),
    voidValue: money(voidTotals.voidValue),
    ...orderTotals,
    // Money handed over against a TAB (not a sale), and how much of it was cash.
    repayments: repaymentTotals,
    cashRepayments: repaymentTotals.cash,
    // Where the money actually is.
    lanes,
    // Items given back: the sale stays in `sales` (it was invoiced), the refund is
    // reported here and taken off the cash the drawer should hold, so
    // `netSales` is what the shop actually kept.
    returnCount: num(returnTotals.returnCount),
    returnUnits: num(returnTotals.returnUnits),
    returnValue: money(returnTotals.returnValue),
    // The split, so a manager can see why the drawer and the report differ: what
    // came out of the till versus what went back at CamerPay.
    cashReturnValue: money(cashReturned),
    providerReturnValue: money(
      returnTotals.providerReturnValue != null
        ? returnTotals.providerReturnValue
        : Math.max(0, num(returnTotals.returnValue) - cashReturned)
    ),
    netSales: money(orderTotals.sales - returnTotals.returnValue),
  };
}

/** How far the drawer is off: positive = too much cash, negative = missing. */
function cashVariance({ counted, expectedCash }) {
  return money(num(counted) - num(expectedCash));
}

/** A shift is closed once it has a timestamp; open ones are still running. */
function isOpen(shift) {
  return !!shift && shift.status === 'open';
}

/**
 * Who may close a shift:
 *   * the staff member who opened it (they cash up their own till), or
 *   * any manager / administrator (they are accountable for the shop).
 */
function canCloseShift({ user, shift, isOwner = false }) {
  if (!user) return { ok: false, reason: 'Authentication required' };
  if (!shift) return { ok: false, reason: 'Unknown shift' };
  if (isOwner) return { ok: true };
  const role = (user.role || '').toString().trim().toLowerCase();
  if (role === 'manager' || role === 'administrator' || role === 'admin') {
    return { ok: true };
  }
  if (Number(shift.staff_user_id) === Number(user.id)) return { ok: true };
  return { ok: false, reason: 'You can only close your own shift' };
}

/** A staff member has at most one open shift at a time. */
function openShiftProblem(openShifts) {
  if (openShifts && openShifts.length > 0) {
    return {
      ok: false,
      reason: 'You already have an open shift — close it before starting another',
    };
  }
  return { ok: true };
}

/** The float handed to the till must be a real, non-negative amount. */
function validateOpeningFloat(value) {
  const amount = num(value);
  if (amount < 0) return { ok: false, reason: 'The opening float cannot be negative' };
  return { ok: true, amount: money(amount) };
}

/** Can this shift be closed right now? */
function validateClose({ shift, cashCounted }) {
  if (!shift) return { ok: false, reason: 'Unknown shift' };
  if (!isOpen(shift)) return { ok: false, reason: 'This shift is already closed' };
  const counted = num(cashCounted);
  if (counted < 0) return { ok: false, reason: 'The counted cash cannot be negative' };
  return { ok: true, counted: money(counted) };
}

module.exports = {
  num,
  money,
  LANES,
  methodLane,
  orderTab,
  orderKept,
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
};
