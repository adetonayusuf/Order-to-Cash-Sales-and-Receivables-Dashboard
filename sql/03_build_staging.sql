-- ============================================================================
-- Stage 2: staging layer (stg)
-- Gives every column its proper type, standardises text and adds keys.
-- Rule: nothing is deleted or quietly corrected. Suspect records stay in and
-- carry a flag, so totals still agree to the source and every fix is visible.
-- Safe to re-run: it drops and rebuilds the stg schema only.
-- ============================================================================
DROP SCHEMA IF EXISTS stg CASCADE;
CREATE SCHEMA stg;

-- ---------------------------------------------------------------- master data
CREATE TABLE stg.branches AS
SELECT trim(branch_code) AS branch_code, trim(branch_name) AS branch_name,
       trim(state) AS state, trim(region) AS region
FROM raw.branches;
ALTER TABLE stg.branches ADD PRIMARY KEY (branch_code);

CREATE TABLE stg.sales_reps AS
SELECT trim(rep_code) AS rep_code, trim(rep_name) AS rep_name, trim(branch_code) AS branch_code
FROM raw.sales_reps;
ALTER TABLE stg.sales_reps ADD PRIMARY KEY (rep_code);

CREATE TABLE stg.products AS
SELECT sku, product_name, brand, category, pack_size, vat_rate_pct::numeric(5,2) AS vat_rate_pct
FROM raw.products;
ALTER TABLE stg.products ADD PRIMARY KEY (sku);

-- Each price is valid from its start date until the day before the next one
CREATE TABLE stg.price_history AS
SELECT sku,
       effective_from::date AS valid_from,
       coalesce(lead(effective_from::date) OVER (PARTITION BY sku ORDER BY effective_from::date) - 1,
                DATE '9999-12-31') AS valid_to,
       list_price::numeric(14,2) AS list_price,
       unit_cost::numeric(14,2)  AS unit_cost
FROM raw.price_history;
ALTER TABLE stg.price_history ADD PRIMARY KEY (sku, valid_from);

-- Customers: fix state names, mixed date formats and blank terms; link duplicate accounts
CREATE TABLE stg.customers AS
WITH usual_terms AS (          -- terms actually applied on the customer's invoices
    SELECT customer_code,
           mode() WITHIN GROUP (ORDER BY due_date::date - invoice_date::date) AS terms_days
    FROM raw.invoices
    GROUP BY customer_code
), named AS (
    SELECT c.*, regexp_replace(lower(trim(customer_name)), '\s+(ltd|limited)\.?$', '') AS match_name
    FROM raw.customers c
)
SELECT n.customer_code,
       trim(n.customer_name) AS customer_name,
       min(n.customer_code) OVER (PARTITION BY n.match_name) AS master_customer_code,
       n.channel,
       b.state,
       n.branch_code,
       n.rep_code,
       coalesce(nullif(trim(n.payment_terms_days), '')::int, t.terms_days) AS payment_terms_days,
       n.credit_limit::numeric(16,2) AS credit_limit,
       n.trade_discount_pct::numeric(5,2) AS trade_discount_pct,
       CASE WHEN n.opened_date LIKE '%/%' THEN to_date(n.opened_date, 'DD/MM/YYYY')
            ELSE n.opened_date::date END AS opened_date,
       n.customer_code <> min(n.customer_code) OVER (PARTITION BY n.match_name) AS is_duplicate_account,
       n.state IS DISTINCT FROM b.state                  AS state_was_corrected,
       coalesce(trim(n.payment_terms_days), '') = ''     AS terms_were_missing,
       n.opened_date LIKE '%/%'                          AS date_was_reformatted
FROM named n
JOIN stg.branches b USING (branch_code)
LEFT JOIN usual_terms t USING (customer_code);
ALTER TABLE stg.customers ADD PRIMARY KEY (customer_code),
    ADD FOREIGN KEY (branch_code) REFERENCES stg.branches,
    ADD FOREIGN KEY (rep_code) REFERENCES stg.sales_reps,
    ADD FOREIGN KEY (master_customer_code) REFERENCES stg.customers (customer_code),
    ALTER COLUMN payment_terms_days SET NOT NULL;

-- --------------------------------------------------------------------- orders
CREATE TABLE stg.sales_orders AS
SELECT order_no, order_date::date AS order_date, customer_code, customer_po, order_status
FROM raw.sales_orders;
ALTER TABLE stg.sales_orders ADD PRIMARY KEY (order_no),
    ADD FOREIGN KEY (customer_code) REFERENCES stg.customers;

CREATE TABLE stg.sales_order_lines AS
SELECT order_no, line_no::int AS line_no, sku, qty_ordered::int AS qty_ordered
FROM raw.sales_order_lines;
ALTER TABLE stg.sales_order_lines ADD PRIMARY KEY (order_no, line_no),
    ADD FOREIGN KEY (order_no) REFERENCES stg.sales_orders,
    ADD FOREIGN KEY (sku) REFERENCES stg.products;

-- ------------------------------------------------------------------- invoices
CREATE TABLE stg.invoices AS
WITH line_totals AS (
    SELECT invoice_no, sum(net_amount::numeric) AS lines_net, sum(vat_amount::numeric) AS lines_vat
    FROM raw.invoice_lines
    GROUP BY invoice_no
)
SELECT i.invoice_no, i.order_no, i.customer_code,
       coalesce(nullif(trim(i.rep_code), ''), c.rep_code) AS rep_code,
       i.invoice_date::date  AS invoice_date,
       i.delivery_date::date AS delivery_date,
       i.due_date::date      AS due_date,
       i.net_amount::numeric(16,2)   AS net_amount,
       i.vat_amount::numeric(16,2)   AS vat_amount,
       i.total_amount::numeric(16,2) AS total_amount,
       l.lines_net::numeric(16,2)    AS lines_net_amount,
       -- one order is billed once, so any later invoice for the same order is a duplicate
       row_number() OVER (PARTITION BY i.order_no ORDER BY i.invoice_no) > 1 AS is_duplicate,
       i.net_amount::numeric <> l.lines_net                                  AS header_differs_from_lines,
       date_trunc('month', i.delivery_date::date) > date_trunc('month', i.invoice_date::date) AS is_cutoff_error,
       coalesce(trim(i.rep_code), '') = ''                                   AS rep_was_missing
FROM raw.invoices i
JOIN stg.customers c USING (customer_code)
JOIN line_totals l USING (invoice_no);
ALTER TABLE stg.invoices ADD PRIMARY KEY (invoice_no),
    ADD FOREIGN KEY (order_no) REFERENCES stg.sales_orders,
    ADD FOREIGN KEY (customer_code) REFERENCES stg.customers,
    ADD FOREIGN KEY (rep_code) REFERENCES stg.sales_reps;

CREATE TABLE stg.invoice_lines AS
SELECT l.invoice_no, l.line_no::int AS line_no, l.sku,
       o.qty_ordered,
       l.qty_invoiced::int           AS qty_invoiced,
       l.unit_price::numeric(14,2)   AS unit_price,
       p.list_price,
       l.discount_pct::numeric(5,2)  AS discount_pct,
       l.unit_cost::numeric(14,2)    AS unit_cost,
       l.net_amount::numeric(16,2)   AS net_amount,
       l.vat_amount::numeric(16,2)   AS vat_amount,
       l.unit_price::numeric <> p.list_price                         AS price_not_on_list,
       l.qty_invoiced::int > o.qty_ordered                           AS billed_more_than_ordered,
       pr.vat_rate_pct > 0 AND l.vat_amount::numeric = 0             AS vat_missing
FROM raw.invoice_lines l
JOIN stg.invoices i USING (invoice_no)
JOIN stg.products pr USING (sku)
JOIN stg.price_history p ON p.sku = l.sku AND i.invoice_date BETWEEN p.valid_from AND p.valid_to
JOIN stg.sales_order_lines o ON o.order_no = i.order_no AND o.line_no = l.line_no::int;
ALTER TABLE stg.invoice_lines ADD PRIMARY KEY (invoice_no, line_no),
    ADD FOREIGN KEY (invoice_no) REFERENCES stg.invoices,
    ADD FOREIGN KEY (sku) REFERENCES stg.products;

-- --------------------------------------- credit notes, cash, write-offs, disputes
CREATE TABLE stg.credit_notes AS
SELECT credit_note_no, credit_note_date::date AS credit_note_date, invoice_no, customer_code, sku,
       qty_credited::int AS qty_credited, reason,
       net_amount::numeric(16,2) AS net_amount, vat_amount::numeric(16,2) AS vat_amount,
       total_amount::numeric(16,2) AS total_amount
FROM raw.credit_notes;
ALTER TABLE stg.credit_notes ADD PRIMARY KEY (credit_note_no),
    ADD FOREIGN KEY (invoice_no) REFERENCES stg.invoices,
    ADD FOREIGN KEY (sku) REFERENCES stg.products;

CREATE TABLE stg.receipts AS
SELECT receipt_no, receipt_date::date AS receipt_date, customer_code, payment_method, bank_reference,
       amount::numeric(16,2) AS amount,
       -- a bank reference is unique, so a repeat means the receipt was entered twice
       row_number() OVER (PARTITION BY bank_reference ORDER BY receipt_no) > 1 AS is_duplicate
FROM raw.receipts;
ALTER TABLE stg.receipts ADD PRIMARY KEY (receipt_no),
    ADD FOREIGN KEY (customer_code) REFERENCES stg.customers;

CREATE TABLE stg.receipt_allocations AS
SELECT row_number() OVER (ORDER BY a.receipt_no, a.invoice_no)::int AS allocation_id,
       a.receipt_no, a.invoice_no, a.allocated_date::date AS allocated_date,
       a.amount::numeric(16,2) AS amount,
       r.customer_code <> i.customer_code AS is_wrong_customer
FROM raw.receipt_allocations a
JOIN stg.receipts r USING (receipt_no)
JOIN stg.invoices i USING (invoice_no);
ALTER TABLE stg.receipt_allocations ADD PRIMARY KEY (allocation_id),
    ADD FOREIGN KEY (receipt_no) REFERENCES stg.receipts,
    ADD FOREIGN KEY (invoice_no) REFERENCES stg.invoices;

CREATE TABLE stg.write_offs AS
SELECT write_off_no, write_off_date::date AS write_off_date, invoice_no, customer_code,
       amount::numeric(16,2) AS amount
FROM raw.write_offs;
ALTER TABLE stg.write_offs ADD PRIMARY KEY (write_off_no),
    ADD FOREIGN KEY (invoice_no) REFERENCES stg.invoices;

CREATE TABLE stg.disputes AS
SELECT dispute_no, invoice_no, opened_date::date AS opened_date,
       nullif(closed_date, '')::date AS closed_date, reason,
       disputed_amount::numeric(16,2) AS disputed_amount, status
FROM raw.disputes;
ALTER TABLE stg.disputes ADD PRIMARY KEY (dispute_no),
    ADD FOREIGN KEY (invoice_no) REFERENCES stg.invoices;

-- ------------------------------------------------------ general ledger, targets
CREATE TABLE stg.gl_postings AS
SELECT entry_no::int AS entry_no, posting_date::date AS posting_date, account_code, source, document_ref,
       description, debit::numeric(16,2) AS debit, credit::numeric(16,2) AS credit
FROM raw.gl_postings;
ALTER TABLE stg.gl_postings ADD PRIMARY KEY (entry_no);

CREATE TABLE stg.sales_targets AS
SELECT target_month::date AS target_month, branch_code, category,
       target_net_sales::numeric(16,2) AS target_net_sales
FROM raw.sales_targets;
ALTER TABLE stg.sales_targets ADD PRIMARY KEY (target_month, branch_code, category),
    ADD FOREIGN KEY (branch_code) REFERENCES stg.branches;

CREATE INDEX ON stg.receipt_allocations (invoice_no, allocated_date);
CREATE INDEX ON stg.receipt_allocations (receipt_no);
CREATE INDEX ON stg.gl_postings (account_code, document_ref);
ANALYZE;

-- ------------------------------------------- what the cleaning layer found
CREATE VIEW stg.v_data_quality_summary AS
SELECT * FROM (VALUES
    (1,  'Duplicate invoices',              'invoices',     (SELECT count(*) FROM stg.invoices WHERE is_duplicate)),
    (2,  'Header does not equal lines',     'invoices',     (SELECT count(*) FROM stg.invoices WHERE header_differs_from_lines)),
    (3,  'Delivered after month of invoice','invoices',     (SELECT count(*) FROM stg.invoices WHERE is_cutoff_error)),
    (4,  'Sales rep missing',               'invoices',     (SELECT count(*) FROM stg.invoices WHERE rep_was_missing)),
    (5,  'Price not on approved list',      'invoice lines',(SELECT count(*) FROM stg.invoice_lines WHERE price_not_on_list)),
    (6,  'Billed more than ordered',        'invoice lines',(SELECT count(*) FROM stg.invoice_lines WHERE billed_more_than_ordered)),
    (7,  'VAT missing on taxable product',  'invoice lines',(SELECT count(*) FROM stg.invoice_lines WHERE vat_missing)),
    (8,  'Duplicate receipts',              'receipts',     (SELECT count(*) FROM stg.receipts WHERE is_duplicate)),
    (9,  'Cash on wrong customer',          'allocations',  (SELECT count(*) FROM stg.receipt_allocations WHERE is_wrong_customer)),
    (10, 'Duplicate customer accounts',     'customers',    (SELECT count(*) FROM stg.customers WHERE is_duplicate_account)),
    (11, 'State name corrected',            'customers',    (SELECT count(*) FROM stg.customers WHERE state_was_corrected)),
    (12, 'Opened date reformatted',         'customers',    (SELECT count(*) FROM stg.customers WHERE date_was_reformatted)),
    (13, 'Payment terms filled in',         'customers',    (SELECT count(*) FROM stg.customers WHERE terms_were_missing))
) AS t (item_no, issue, found_in, records);
