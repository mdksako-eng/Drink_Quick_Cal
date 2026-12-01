// utils/shiftScope.js
// WHO a shift belongs to, and whether a sale may be attached to one.
//
// THE INVARIANT: every sale carries a `shift_id`. There is no mode in which an order
// is accepted without one — that is what makes the Z-report a real cash-up instead of
// "everything the company sold between two timestamps".
//
// The switch below changes GRANULARITY, never accountability:
//
//   'shop'       one open shift for the whole company. The one-seller shop: it
//                survives a logout and may span days, and whoever is signed in sells
//                into it. Granularity: the company.
//   'per_staff'  one open shift per person. The team: each person opens and closes
//                their own drawer. Granularity: the person.
//
// Pure rules only (no Express, no SQL), so every branch is unit tested. The routes
// resolve the rows; this file decides.
const SHOP_MODE = 'shop';
const PER_STAFF_MODE = 'per_staff';
const SHIFT_MODES = [SHOP_MODE, PER_STAFF_MODE];

/// The machine code a till gets when it tries to sell with no shift open.
const SHIFT_REQUIRED = 'SHIFT_REQUIRED';

/**
 * Tolerate what older rows / hand-edited settings contain; never return garbage.
 * A company that has never chosen runs `shop` — the simplest mode, which is still a
 * shift. An unreadable value must not turn the rule off.
 */
function normaliseMode(value) {
  const raw = String(value == null ? '' : value)
    .trim()
    .toLowerCase()
    .replace(/[\s-]+/g, '_');
  if (raw === 'shop' || raw === 'shop_wide' || raw === 'company' || raw === 'single') {
    return SHOP_MODE;
  }
  if (raw === 'per_staff' || raw === 'per_user' || raw === 'staff' || raw === 'team') {
    return PER_STAFF_MODE;
  }
  return SHOP_MODE;
}

/** Manager-like roles: they may act for the shop, not only for themselves. */
function isManagerRole(role) {
  const r = String(role == null ? '' : role).trim().toLowerCase();
  return r === 'manager' || r === 'administrator' || r === 'admin';
}

/**
 * Read a mode out of a REQUEST BODY.
 *
 * A word that is not a mode is REFUSED, never normalised: a typo must not quietly change
 * how a shop holds its money. (`normaliseMode` is for values already in the database,
 * where the worst case is a harmless default.)
 *
 * Shared by the shop's own switch (data.routes) and the platform admin's, so the two can
 * never accept different vocabularies.
 */
function parseModeInput(value) {
  const raw = String(value == null ? '' : value)
    .trim()
    .toLowerCase()
    .replace(/[\s-]+/g, '_');
  const accepted = {
    shop: SHOP_MODE,
    shop_wide: SHOP_MODE,
    company: SHOP_MODE,
    single: SHOP_MODE,
    per_staff: PER_STAFF_MODE,
    per_user: PER_STAFF_MODE,
    staff: PER_STAFF_MODE,
    team: PER_STAFF_MODE,
  };
  if (!Object.prototype.hasOwnProperty.call(accepted, raw)) {
    return { ok: false, reason: 'Unknown shift mode' };
  }
  return { ok: true, mode: accepted[raw] };
}

/**
 * May `requester` open the shift for `targetUserId`?
 *
 *   * their own — always;
 *   * somebody else's — only a manager / administrator / the company owner, and only
 *     for an ACTIVE user of the SAME company (the route checks that in SQL, because
 *     a membership is a fact about the database, not about the request).
 *
 * Opening a shift for an employee never moves their money onto the manager's report:
 * `staff_user_id` stays the employee, and `opened_by_*` records who did the paperwork.
 */
function canOpenFor({ requester, targetUserId, isOwner = false }) {
  if (!requester || requester.id == null) {
    return { ok: false, reason: 'Authentication required' };
  }
  const target = targetUserId == null ? Number(requester.id) : Number(targetUserId);
  if (!Number.isFinite(target) || target <= 0) {
    return { ok: false, reason: 'Unknown staff member' };
  }
  if (target === Number(requester.id)) return { ok: true, target };
  if (isOwner || isManagerRole(requester.role)) return { ok: true, target };
  return { ok: false, reason: 'Only a manager can open a shift for someone else' };
}

/**
 * Can another shift be opened right now?
 *
 * `openShifts` is every open shift of the company (id + staff_user_id):
 *   'shop'      → any open shift blocks: the shop already holds the till, and a second
 *                 one would put two people on one drawer;
 *   'per_staff' → only the TARGET's own open shift blocks; somebody else's never does.
 */
function openShiftProblem({ mode, openShifts, targetUserId }) {
  const rows = Array.isArray(openShifts) ? openShifts : [];
  if (rows.length === 0) return { ok: true };

  if (normaliseMode(mode) === SHOP_MODE) {
    return {
      ok: false,
      reason: 'This shop already has an open shift — close it before starting another',
    };
  }

  const own = rows.some((row) => row && Number(row.staff_user_id) === Number(targetUserId));
  if (own) {
    return {
      ok: false,
      reason: 'You already have an open shift — close it before starting another',
    };
  }
  return { ok: true };
}

/**
 * Switching mode while a shift is open would move money into the wrong container:
 * orders taken a minute ago point at a shift that the new mode would no longer find.
 */
function modeSwitchProblem({ openShiftCount }) {
  if (Number(openShiftCount) > 0) {
    return {
      ok: false,
      reason: 'Close the open shift before changing the shift mode',
    };
  }
  return { ok: true };
}

/** What the till is told when it tries to sell with no shift open. */
function saleRefusal() {
  return { code: SHIFT_REQUIRED, message: 'Open a shift before selling' };
}

module.exports = {
  SHOP_MODE,
  PER_STAFF_MODE,
  SHIFT_MODES,
  SHIFT_REQUIRED,
  normaliseMode,
  parseModeInput,
  isManagerRole,
  canOpenFor,
  openShiftProblem,
  modeSwitchProblem,
  saleRefusal,
};
