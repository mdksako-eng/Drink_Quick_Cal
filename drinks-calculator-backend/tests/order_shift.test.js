/**
 * POST /orders — A SALE BELONGS TO A SHIFT. No database required.
 *
 * The rule: no open shift → 409 SHIFT_REQUIRED, in every mode and for every role.
 * There is no exemption for a manager or the owner, because an exempt sale is exactly
 * the sale the Z-report cannot account for.
 *
 * The shift id is stamped from the SESSION, so a client cannot attach a sale to
 * somebody else's drawer — or to none.
 */
const router = require('../routes/data.routes');

// Grab the final handler of a route, skipping the session middleware layer.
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

// Answers the two shift reads, then whatever the test wants for the write.
function fakeDb({ company, shift, referenced, insertRows = [{ id: '100' }] } = {}) {
  const calls = [];
  const db = {
    calls,
    query: async (sql, params) => {
      calls.push({ sql, params });
      if (sql.includes('SELECT shift_mode')) {
        return { rows: [company === undefined ? { shift_mode: 'shop', owner_id: 9 } : company] };
      }
      // A sale taken offline names its shift by the reference the till generated.
      if (sql.includes('client_ref = $2')) {
        return { rows: referenced ? [referenced] : [] };
      }
      if (sql.includes('FROM shifts')) {
        const row = shift === undefined ? { id: 55, staff_user_id: 4 } : shift;
        return { rows: row ? [row] : [] };
      }
      return { rows: insertRows };
    },
  };
  return db;
}

const sale = {
  id: '100',
  items: [{ id: 'beer', name: 'Beer', price: 2 }],
  total_amount: 2,
  amount_paid: 2,
  balance: 0,
  receipt_number: 'REC-100',
  customer_name: 'Jo',
  staff_name: 'Marie',
};

const request = (db, body, user) => ({
  db,
  user: user || { id: 4, role: 'Staff', company_id: 7, username: 'Marie' },
  body: { ...sale, ...body },
  query: {},
  params: {},
});

describe('POST /orders — no shift, no sale', () => {
  const handler = routeHandler('post', '/orders');

  test('a staff member with no open shift is refused with a code the till can read', async () => {
    const db = fakeDb({ shift: null });
    const res = fakeRes();
    await handler(request(db), res);

    expect(res.statusCode).toBe(409);
    expect(res.body.code).toBe('SHIFT_REQUIRED');
    expect(res.body.message).toMatch(/shift/i);
    // Nothing was written.
    expect(db.calls.some((c) => c.sql.includes('INSERT INTO orders'))).toBe(false);
  });

  test('a MANAGER is refused too — there is no exemption', async () => {
    const db = fakeDb({ shift: null });
    const res = fakeRes();
    await handler(request(db, {}, { id: 9, role: 'Manager', company_id: 7 }), res);

    expect(res.statusCode).toBe(409);
    expect(res.body.code).toBe('SHIFT_REQUIRED');
  });

  test('the owner is refused too', async () => {
    const db = fakeDb({ shift: null, company: { shift_mode: 'shop', owner_id: 1 } });
    const res = fakeRes();
    await handler(request(db, {}, { id: 1, role: 'Manager', company_id: 7 }), res);

    expect(res.statusCode).toBe(409);
  });
});

describe('POST /orders — the shift is stamped from the session', () => {
  const handler = routeHandler('post', '/orders');

  test('shop mode uses the company\'s open shift', async () => {
    const db = fakeDb({ shift: { id: 55, staff_user_id: 3 } });
    const res = fakeRes();
    await handler(request(db), res);

    expect(res.statusCode).toBe(201);
    const insert = db.calls.find((c) => c.sql.includes('INSERT INTO orders'));
    expect(insert.sql).toContain('shift_id');
    expect(insert.params).toContain(55);
    // The company read is a shop, so the shift lookup did not filter by user.
    const lookup = db.calls.find((c) => c.sql.includes('FROM shifts'));
    expect(lookup.sql).not.toContain('staff_user_id');
  });

  test('per-staff mode asks for the caller\'s own shift', async () => {
    const db = fakeDb({ company: { shift_mode: 'per_staff', owner_id: 9 } });
    const res = fakeRes();
    await handler(request(db), res);

    expect(res.statusCode).toBe(201);
    const lookup = db.calls.find((c) => c.sql.includes('FROM shifts'));
    expect(lookup.sql).toContain('staff_user_id');
    expect(lookup.params).toContain(4);
  });

  test('a shift_id sent by the client is ignored', async () => {
    const db = fakeDb({ shift: { id: 55, staff_user_id: 4 } });
    const res = fakeRes();
    await handler(request(db, { shift_id: 999 }), res);

    expect(res.statusCode).toBe(201);
    const insert = db.calls.find((c) => c.sql.includes('INSERT INTO orders'));
    expect(insert.params).toContain(55);
    expect(insert.params).not.toContain(999);
  });
});

describe('POST /orders — a sale taken offline', () => {
  const handler = routeHandler('post', '/orders');

  test('is attached to the shift it named, even when that shift is already closed', async () => {
    // The queue drains after the cash-up: no shift is open, but the sale knows its own.
    const db = fakeDb({
      shift: null,
      referenced: { id: 88, staff_user_id: 4, client_ref: 'ref-abc' },
    });
    const res = fakeRes();
    await handler(request(db, { shift_ref: 'ref-abc' }), res);

    expect(res.statusCode).toBe(201);
    const insert = db.calls.find((c) => c.sql.includes('INSERT INTO orders'));
    expect(insert.params).toContain(88);
    const lookup = db.calls.find((c) => c.sql.includes('client_ref = $2'));
    expect(lookup.params).toContain('ref-abc');
  });

  test("a reference to somebody else's shift is refused in per-staff mode", async () => {
    const db = fakeDb({
      company: { shift_mode: 'per_staff', owner_id: 9 },
      shift: null,
      referenced: { id: 88, staff_user_id: 99 },
    });
    const res = fakeRes();
    await handler(request(db, { shift_ref: 'ref-abc' }), res);

    expect(res.statusCode).toBe(409);
    expect(res.body.code).toBe('SHIFT_REQUIRED');
    expect(db.calls.some((c) => c.sql.includes('INSERT INTO orders'))).toBe(false);
  });

  test('an unknown reference falls back to the open shift', async () => {
    const db = fakeDb({ referenced: null, shift: { id: 55, staff_user_id: 4 } });
    const res = fakeRes();
    await handler(request(db, { shift_ref: 'ref-gone' }), res);

    expect(res.statusCode).toBe(201);
    const insert = db.calls.find((c) => c.sql.includes('INSERT INTO orders'));
    expect(insert.params).toContain(55);
  });
});
