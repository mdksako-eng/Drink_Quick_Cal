/**
 * Shift mode — shop vs per-person. No database required.
 *
 * The switch changes how a shop HOLDS its drawer, never whether a sale needs one:
 *   shop       one open shift for the whole company (the one-seller shop)
 *   per_staff  one per person (the team)
 *
 * It is refused while a shift is open — sales taken a minute ago point at a shift the
 * new mode would no longer look for — and it is RECORDED, because a shortage months
 * later asks "who turned one drawer into three?".
 */
const router = require('../routes/data.routes');

function routeHandler(method, path) {
  const layer = router.stack.find(
    (l) => l.route && l.route.path === path && l.route.methods[method]
  );
  if (!layer) throw new Error(`Route ${method.toUpperCase()} ${path} not found`);
  const handlers = layer.route.stack.map((s) => s.handle);
  return handlers[handlers.length - 1];
}

function fakeRes() {
  const res = {
    statusCode: 200,
    body: undefined,
    status(code) {
      res.statusCode = code;
      return res;
    },
    json(payload) {
      res.body = payload;
      return res;
    },
    end() {
      return res;
    },
  };
  return res;
}

function fakeDb({ mode = 'shop', ownerId = 9, openShifts = [] } = {}) {
  const calls = [];
  return {
    calls,
    query: async (sql, params) => {
      calls.push({ sql, params });
      if (sql.includes('SELECT shift_mode')) {
        return { rows: [{ shift_mode: mode, owner_id: ownerId }] };
      }
      if (sql.includes("status = 'open'")) return { rows: openShifts };
      return { rows: [] };
    },
  };
}

const asStaff = (db, body = {}) => ({
  db,
  user: { id: 4, role: 'Staff', company_id: 7, username: 'Marie' },
  body,
  query: {},
  params: {},
});

const asManager = (db, body = {}) => ({
  db,
  user: { id: 9, role: 'Manager', company_id: 7, username: 'Boss' },
  body,
  query: {},
  params: {},
});

describe('GET /company/shift-mode', () => {
  test('reports the mode the shop runs on', async () => {
    const handler = routeHandler('get', '/company/shift-mode');
    const res = fakeRes();
    await handler(asManager(fakeDb({ mode: 'per_staff' })), res);

    expect(res.statusCode).toBe(200);
    expect(res.body).toEqual({ mode: 'per_staff' });
  });
});

describe('PATCH /company/shift-mode', () => {
  const handler = routeHandler('patch', '/company/shift-mode');

  test('a staff member cannot change it', async () => {
    const db = fakeDb();
    const res = fakeRes();
    await handler(asStaff(db, { mode: 'per_staff' }), res);

    expect(res.statusCode).toBe(403);
    expect(db.calls.some((c) => c.sql.startsWith('UPDATE companies'))).toBe(false);
  });

  test('a word that is not a mode is refused, not silently normalised', async () => {
    const db = fakeDb();
    const res = fakeRes();
    await handler(asManager(db, { mode: 'per_shift' }), res);

    expect(res.statusCode).toBe(400);
    expect(db.calls.some((c) => c.sql.startsWith('UPDATE companies'))).toBe(false);
  });

  test('an open shift keeps the switch waiting for the cash-up', async () => {
    const db = fakeDb({ openShifts: [{ id: 5, staff_user_id: 4 }] });
    const res = fakeRes();
    await handler(asManager(db, { mode: 'per_staff' }), res);

    expect(res.statusCode).toBe(409);
    expect(res.body.message).toMatch(/close the open shift/i);
    expect(db.calls.some((c) => c.sql.startsWith('UPDATE companies'))).toBe(false);
  });

  test('a manager switches it, and the change is recorded with both sides', async () => {
    const db = fakeDb({ mode: 'shop', openShifts: [] });
    const res = fakeRes();
    await handler(asManager(db, { mode: 'per_staff' }), res);

    expect(res.statusCode).toBe(200);
    expect(res.body).toEqual({ mode: 'per_staff' });

    const update = db.calls.find((c) => c.sql.startsWith('UPDATE companies'));
    expect(update.params).toEqual(['per_staff', 7]);

    const audit = db.calls.find((c) => c.sql.includes('INSERT INTO audit_log'));
    expect(audit).toBeDefined();
    expect(audit.params).toContain('shop -> per_staff');
  });
});
