/**
 * Shift routes — no database required.
 *
 * Two things here are easy to get wrong later, so they are pinned:
 *   • the mode decides WHICH shift the till finds (the company's, or the caller's);
 *   • "opened for" keeps the drawer with the EMPLOYEE (`staff_user_id`) while the
 *     paperwork records who did it (`opened_by`), and a staff member cannot do it
 *     for somebody else.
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

// One dispatcher: every branch is answered from the test's own fixtures, so a test
// says what the database holds, not how many queries the route makes.
function fakeDb({
  mode = 'shop',
  ownerId = 9,
  openShifts = [],
  staff = [{ id: 4, username: 'Marie' }, { id: 5, username: 'Awa' }],
  shift = { id: 77, opened_at: '2026-11-29T08:00:00Z', closed_at: null },
  inserted = { id: 77, staff_user_id: 5 },
  existingRef = [],
} = {}) {
  const calls = [];
  const db = {
    calls,
    query: async (sql, params) => {
      calls.push({ sql, params });
      if (sql.includes('INSERT INTO shifts')) return { rows: [inserted] };
      // A retry of a shift the till already sent (the queue draining).
      if (sql.includes('client_ref = $2') && sql.includes('FROM shifts')) {
        return { rows: existingRef };
      }
      if (sql.includes('SELECT shift_mode')) {
        return { rows: [{ shift_mode: mode, owner_id: ownerId }] };
      }
      if (sql.includes('FROM users')) {
        // A membership lookup answers for the id it was asked about — never a fixture
        // row for somebody else, or a cross-tenant id would look valid.
        const wanted = params && params[0];
        return { rows: staff.filter((u) => Number(u.id) === Number(wanted)) };
      }
      if (sql.includes('FROM shifts') && sql.includes("status = 'open'")) {
        return { rows: openShifts };
      }
      if (sql.includes('SELECT * FROM shifts WHERE id')) return { rows: [shift] };
      return { rows: [] };
    },
  };
  return db;
}

const staffReq = (db, extra = {}) => ({
  db,
  user: { id: 4, role: 'Staff', company_id: 7, username: 'Marie' },
  body: {},
  query: {},
  params: {},
  ...extra,
});

const managerReq = (db, extra = {}) => ({
  db,
  user: { id: 9, role: 'Manager', company_id: 7, username: 'Boss' },
  body: {},
  query: {},
  params: {},
  ...extra,
});


describe('GET /shifts/current — the mode decides whose shift it is', () => {
  const handler = routeHandler('get', '/shifts/current');

  test("shop mode: the company's open shift, whoever opened it", async () => {
    const db = fakeDb({ mode: 'shop', openShifts: [{ id: 77, staff_user_id: 3 }] });
    const res = fakeRes();
    await handler(staffReq(db), res);

    expect(res.statusCode).toBe(200);
    expect(res.body).toEqual({ id: 77, staff_user_id: 3 });
    const lookup = db.calls.find((c) => c.sql.includes('FROM shifts'));
    expect(lookup.sql).not.toContain('staff_user_id');
  });

  test("per-staff mode: only the caller's own shift", async () => {
    const db = fakeDb({ mode: 'per_staff', openShifts: [] });
    const res = fakeRes();
    await handler(staffReq(db), res);

    expect(res.body).toBeNull();
    const lookup = db.calls.find((c) => c.sql.includes('FROM shifts'));
    expect(lookup.sql).toContain('staff_user_id');
    expect(lookup.params).toContain(4);
  });
});

describe('POST /shifts — who the drawer belongs to', () => {
  const handler = routeHandler('post', '/shifts');

  test('a staff member cannot open a shift for somebody else', async () => {
    const db = fakeDb();
    const res = fakeRes();
    await handler(staffReq(db, { body: { opening_float: 5000, staff_user_id: 5 } }), res);

    expect(res.statusCode).toBe(403);
    expect(db.calls.some((c) => c.sql.includes('INSERT INTO shifts'))).toBe(false);
  });

  test("a manager may, and the drawer stays the employee's", async () => {
    const db = fakeDb();
    const res = fakeRes();
    await handler(managerReq(db, { body: { opening_float: 5000, staff_user_id: 5 } }), res);

    expect(res.statusCode).toBe(201);
    const insert = db.calls.find((c) => c.sql.includes('INSERT INTO shifts'));
    expect(insert.sql).toContain('opened_by');
    // staff_user_id = the employee, opened_by = the manager.
    expect(insert.params).toContain(5);
    expect(insert.params).toContain(9);
  });

  test('the target must be an active user of the same company', async () => {
    const db = fakeDb({ staff: [] });
    const res = fakeRes();
    await handler(managerReq(db, { body: { opening_float: 5000, staff_user_id: 5 } }), res);

    expect(res.statusCode).toBe(404);
    expect(db.calls.some((c) => c.sql.includes('INSERT INTO shifts'))).toBe(false);
    const lookup = db.calls.find((c) => c.sql.includes('FROM users'));
    expect(lookup.sql).toContain('company_id = $2');
  });

  test('shop mode: a second open shift is refused', async () => {
    const db = fakeDb({ mode: 'shop', openShifts: [{ id: 77, staff_user_id: 3 }] });
    const res = fakeRes();
    await handler(staffReq(db, { body: { opening_float: 5000 } }), res);

    expect(res.statusCode).toBe(409);
    expect(res.body.message).toMatch(/shop/i);
  });

  test("per-staff mode: somebody else's shift does not block yours", async () => {
    const db = fakeDb({ mode: 'per_staff', openShifts: [{ id: 77, staff_user_id: 3 }] });
    const res = fakeRes();
    await handler(staffReq(db, { body: { opening_float: 5000 } }), res);

    expect(res.statusCode).toBe(201);
  });

  test('per-staff mode: your own second shift is refused', async () => {
    const db = fakeDb({ mode: 'per_staff', openShifts: [{ id: 77, staff_user_id: 4 }] });
    const res = fakeRes();
    await handler(staffReq(db, { body: { opening_float: 5000 } }), res);

    expect(res.statusCode).toBe(409);
    expect(res.body.message).toMatch(/already have an open shift/i);
  });

  test('a retry of a shift the till already sent answers with the same row', async () => {
    const existing = { id: 42, staff_user_id: 4, client_ref: 'ref-abc', status: 'open' };
    const db = fakeDb({ existingRef: [existing] });
    const res = fakeRes();
    await handler(staffReq(db, { body: { opening_float: 5000, client_ref: 'ref-abc' } }), res);

    // Idempotent: no second shift, and the till learns the real id.
    expect(res.statusCode).toBe(200);
    expect(res.body).toEqual(existing);
    expect(db.calls.some((c) => c.sql.includes('INSERT INTO shifts'))).toBe(false);
  });

  test('the client reference is stored with the shift', async () => {
    const db = fakeDb();
    const res = fakeRes();
    await handler(staffReq(db, { body: { opening_float: 5000, client_ref: 'ref-xyz' } }), res);

    expect(res.statusCode).toBe(201);
    const insert = db.calls.find((c) => c.sql.includes('INSERT INTO shifts'));
    expect(insert.sql).toContain('client_ref');
    expect(insert.params).toContain('ref-xyz');
  });
});

describe('GET /shifts/:id/summary — the shift owns its sales', () => {
  const handler = routeHandler('get', '/shifts/:id/summary');

  test('reads the orders by shift_id, keeping the old window only as a fallback', async () => {
    const db = fakeDb({
      shift: { id: 77, opened_at: '2026-11-29T08:00:00Z', closed_at: null },
    });
    const res = fakeRes();
    await handler(staffReq(db, { params: { id: '77' } }), res);

    expect(res.statusCode).toBe(200);
    const orders = db.calls.find(
      (c) => c.sql.includes('FROM orders') && c.sql.includes('amount_paid')
    );
    expect(orders.sql).toContain('shift_id = $2');
    expect(orders.sql).toContain('shift_id IS NULL');
    expect(orders.params[1]).toBe(77);
  });
});
