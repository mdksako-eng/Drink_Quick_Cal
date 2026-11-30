-- sql/shifts_phase1.sql
-- THE SHIFT OWNS THE SALE.
--
-- Before this, a shift's Z-report was "every order of the company whose created_at
-- fell between opened_at and closed_at". That reading has three failures:
--   * two open shifts count the same sale twice;
--   * another cashier's sale lands in your report (and yours in theirs);
--   * a sale taken offline and synced later falls outside the window it belonged to.
--
-- So the sale now POINTS at a shift (`orders.shift_id`), written by POST /orders from
-- the caller's session — never from the client. The time window survives only as a
-- fallback for rows that predate the column.
--
-- `companies.shift_mode` is the granularity switch, NEVER an on/off for the rule
-- (utils/shiftScope.js):
--   'shop'      one open shift for the whole company — the one-seller shop. It
--               survives a logout and may span days.
--   'per_staff' one open shift per person — the team.
-- Neither mode accepts a sale without a shift: POST /orders answers 409
-- SHIFT_REQUIRED instead.
--
-- The backend also adds these at boot (idempotent), so running this by hand is only
-- needed to have the schema in place before a deploy.
ALTER TABLE orders ADD COLUMN IF NOT EXISTS shift_id INTEGER;
CREATE INDEX IF NOT EXISTS idx_orders_shift ON orders(company_id, shift_id);

-- Who did the paperwork, when it is not the person whose drawer it is: a manager may
-- open a shift for an employee (staff_user_id), and either may close it. Recording
-- both keeps "Marie's drawer" distinct from "the manager opened it".
ALTER TABLE shifts ADD COLUMN IF NOT EXISTS opened_by INTEGER;
ALTER TABLE shifts ADD COLUMN IF NOT EXISTS opened_by_name VARCHAR(120);

-- A debt repayment is money at the counter too; its shift lets the cash lane include
-- what a customer handed over to clear their tab.
ALTER TABLE customer_credit_transactions ADD COLUMN IF NOT EXISTS shift_id INTEGER;

-- Granularity, not enforcement. Default 'shop': the simplest mode, which is still a
-- shift. Changing it while a shift is open is refused (utils/shiftScope.js).
ALTER TABLE companies ADD COLUMN IF NOT EXISTS shift_mode TEXT DEFAULT 'shop';

-- Useful check after a deploy: how many recent sales are NOT attached to a shift?
--   SELECT COUNT(*) FROM orders WHERE shift_id IS NULL AND created_at >= NOW() - INTERVAL '7 days';
-- Everything after this deploy should be 0; anything larger is a path that bypasses
-- POST /orders (or a row written before the boot ALTER ran).
