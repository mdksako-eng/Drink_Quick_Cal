/**
 * Shift scope tests — no database required.
 *
 * The rule: EVERY sale carries a shift_id, for every role. The `shop` / `per_staff`
 * switch changes whose shift it is, never whether there is one. These tests pin the
 * decisions that make that true, so a later "small convenience" cannot quietly
 * reintroduce sales with no shift.
 */
const shiftScope = require('../utils/shiftScope');

describe('normaliseMode', () => {
  test('the two real modes, and the spellings a hand-edited row may hold', () => {
    expect(shiftScope.normaliseMode('shop')).toBe('shop');
    expect(shiftScope.normaliseMode('SHOP')).toBe('shop');
    expect(shiftScope.normaliseMode('per_staff')).toBe('per_staff');
    expect(shiftScope.normaliseMode('per-staff')).toBe('per_staff');
    expect(shiftScope.normaliseMode(' Per Staff ')).toBe('per_staff');
    expect(shiftScope.normaliseMode('team')).toBe('per_staff');
  });

  test('an unknown or missing value never turns the rule off', () => {
    // A company that has not chosen runs the simplest mode — still a shift.
    expect(shiftScope.normaliseMode(null)).toBe('shop');
    expect(shiftScope.normaliseMode(undefined)).toBe('shop');
    expect(shiftScope.normaliseMode('')).toBe('shop');
    expect(shiftScope.normaliseMode('none')).toBe('shop');
    expect(shiftScope.normaliseMode('off')).toBe('shop');
  });
});

describe('parseModeInput', () => {
  test('reads the accepted words, in both vocabularies', () => {
    expect(shiftScope.parseModeInput('shop')).toEqual({ ok: true, mode: 'shop' });
    expect(shiftScope.parseModeInput('Shop')).toEqual({ ok: true, mode: 'shop' });
    expect(shiftScope.parseModeInput('per-staff')).toEqual({ ok: true, mode: 'per_staff' });
    expect(shiftScope.parseModeInput(' Per Staff ')).toEqual({ ok: true, mode: 'per_staff' });
    expect(shiftScope.parseModeInput('team')).toEqual({ ok: true, mode: 'per_staff' });
  });

  test('a word that is not a mode is REFUSED, never normalised', () => {
    // A typo must not quietly change how a shop holds its money.
    expect(shiftScope.parseModeInput('per_shift').ok).toBe(false);
    expect(shiftScope.parseModeInput('none').ok).toBe(false);
    expect(shiftScope.parseModeInput('').ok).toBe(false);
    expect(shiftScope.parseModeInput(null).ok).toBe(false);
    expect(shiftScope.parseModeInput(undefined).ok).toBe(false);
    expect(shiftScope.parseModeInput({ mode: 'shop' }).ok).toBe(false);
  });

  test('the two routes that use it cannot disagree', () => {
    // The shop's switch and the platform admin's both call this function; if a word is
    // accepted here, it is accepted by both — which is the point of sharing it.
    expect(shiftScope.parseModeInput('company').mode).toBe(shiftScope.SHOP_MODE);
    expect(shiftScope.parseModeInput('user').ok).toBe(false);
    expect(shiftScope.parseModeInput('per_user').mode).toBe(shiftScope.PER_STAFF_MODE);
  });
});

describe('canOpenFor', () => {
  const staff = { id: 4, role: 'Staff' };
  const manager = { id: 9, role: 'Manager' };
  const admin = { id: 10, role: 'Administrator' };

  test('everybody may open their own', () => {
    expect(shiftScope.canOpenFor({ requester: staff, targetUserId: 4 }).ok).toBe(true);
    expect(shiftScope.canOpenFor({ requester: manager }).ok).toBe(true);
    expect(shiftScope.canOpenFor({ requester: manager }).target).toBe(9);
  });

  test('a staff member may not open a shift for somebody else', () => {
    const decision = shiftScope.canOpenFor({ requester: staff, targetUserId: 5 });
    expect(decision.ok).toBe(false);
    expect(decision.reason).toMatch(/manager/i);
  });

  test('a manager / administrator / owner may, and the target stays the employee', () => {
    expect(shiftScope.canOpenFor({ requester: manager, targetUserId: 5 })).toEqual({
      ok: true,
      target: 5,
    });
    expect(shiftScope.canOpenFor({ requester: admin, targetUserId: 5 }).ok).toBe(true);
    expect(
      shiftScope.canOpenFor({ requester: { id: 1, role: 'Manager' }, targetUserId: 5, isOwner: true }).ok
    ).toBe(true);
  });

  test('no session is refused, and an impossible id is refused', () => {
    expect(shiftScope.canOpenFor({ requester: null, targetUserId: 5 }).ok).toBe(false);
    expect(shiftScope.canOpenFor({ requester: staff, targetUserId: 'abc' }).ok).toBe(false);
    expect(shiftScope.canOpenFor({ requester: staff, targetUserId: 0 }).ok).toBe(false);
  });
});

describe('openShiftProblem', () => {
  test('shop mode: any open shift blocks a second one', () => {
    const decision = shiftScope.openShiftProblem({
      mode: 'shop',
      openShifts: [{ id: 1, staff_user_id: 3 }],
      targetUserId: 5,
    });
    expect(decision.ok).toBe(false);
    expect(decision.reason).toMatch(/shop/i);
  });

  test('per-staff mode: somebody else\'s shift never blocks yours', () => {
    const decision = shiftScope.openShiftProblem({
      mode: 'per_staff',
      openShifts: [{ id: 1, staff_user_id: 3 }],
      targetUserId: 5,
    });
    expect(decision.ok).toBe(true);
  });

  test('per-staff mode: your own second shift is refused', () => {
    const decision = shiftScope.openShiftProblem({
      mode: 'per_staff',
      openShifts: [{ id: 1, staff_user_id: 5 }],
      targetUserId: 5,
    });
    expect(decision.ok).toBe(false);
    expect(decision.reason).toMatch(/already have an open shift/i);
  });

  test('nothing open is always fine', () => {
    expect(shiftScope.openShiftProblem({ mode: 'shop', openShifts: [] }).ok).toBe(true);
    expect(shiftScope.openShiftProblem({ mode: 'per_staff' }).ok).toBe(true);
  });
});

describe('modeSwitchProblem', () => {
  test('an open shift must be closed before the mode changes', () => {
    expect(shiftScope.modeSwitchProblem({ openShiftCount: 2 }).ok).toBe(false);
    expect(shiftScope.modeSwitchProblem({ openShiftCount: 0 }).ok).toBe(true);
  });
});

describe('saleRefusal', () => {
  test('carries a code the till can act on, not a generic save error', () => {
    const refusal = shiftScope.saleRefusal();
    expect(refusal.code).toBe(shiftScope.SHIFT_REQUIRED);
    expect(refusal.code).toBe('SHIFT_REQUIRED');
    expect(refusal.message).toMatch(/shift/i);
  });
});
