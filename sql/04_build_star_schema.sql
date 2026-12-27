-- ============================================================================
-- Stage 2: star schema (mart). Power BI connects to this layer only.
-- Facts keep duplicate documents, marked is_duplicate, so they agree to the
-- books. Filter is_duplicate = false for the corrected view.
-- Safe to re-run: it drops and rebuilds the mart schema only.
-- ============================================================================
DROP SCHEMA IF EXISTS mart CASCADE;
CREATE SCHEMA mart;

-- ----------------------------------------------------------------- dimensions
-- Financial year runs October to September
CREATE TABLE mart.dim_date AS
SELECT d::date AS date_key,
       extract(year FROM d)::int  AS calendar_year,
       extract(month FROM d)::int AS month_no,
       to_char(d, 'Mon')          AS month_name,
       date_trunc('month', d)::date AS month_start,
       (date_trunc('month', d) + interval '1 month - 1 day')::date AS month_end,
       to_char(d, 'Mon YYYY')     AS month_label,
       (extract(year FROM d) * 100 + extract(month FROM d))::int AS month_sort,
       extract(year FROM d + interval '3 months')::int AS financial_year,
       'FY' || extract(year FROM d + interval '3 months')::int AS financial_year_label,
       extract(quarter FROM d + interval '3 months')::int AS financial_quarter,
       'FY' || extract(year FROM d + interval '3 months')::int || ' Q' || extract(quarter FROM d + interval '3 months')::int AS financial_quarter_label,
       extract(month FROM d + interval '3 months')::int AS financial_month_no,
       extract(isodow FROM d)::int AS weekday_no,
       to_char(d, 'Dy')            AS weekday_name,
       d < DATE '2023-10-01'       AS is_before_fy2024
FROM generate_series(DATE '2023-01-01', DATE '2026-12-31', interval '1 day') AS d;
ALTER TABLE mart.dim_date ADD PRIMARY KEY (date_key);

CREATE TABLE mart.dim_branch AS
SELECT row_number() OVER (ORDER BY branch_code)::int AS branch_key, branch_code, branch_name, state, region
FROM stg.branches;
ALTER TABLE mart.dim_branch ADD PRIMARY KEY (branch_key), ADD UNIQUE (branch_code);

CREATE TABLE mart.dim_sales_rep AS
SELECT row_number() OVER (ORDER BY r.rep_code)::int AS rep_key, r.rep_code, r.rep_name, b.branch_name AS home_branch
FROM stg.sales_reps r JOIN stg.branches b USING (branch_code);
ALTER TABLE mart.dim_sales_rep ADD PRIMARY KEY (rep_key), ADD UNIQUE (rep_code);

CREATE TABLE mart.dim_product AS
SELECT row_number() OVER (ORDER BY sku)::int AS product_key, sku, product_name, brand, category, pack_size, vat_rate_pct
FROM stg.products;
ALTER TABLE mart.dim_product ADD PRIMARY KEY (product_key), ADD UNIQUE (sku);

-- Report by master_customer_name to combine duplicate accounts
CREATE TABLE mart.dim_customer AS
SELECT row_number() OVER (ORDER BY c.customer_code)::int AS customer_key,
       c.customer_code, c.customer_name,
       m.customer_code AS master_customer_code, m.customer_name AS master_customer_name,
       c.channel, c.state, b.branch_name, b.region,
       c.payment_terms_days, c.credit_limit, c.trade_discount_pct, c.opened_date, c.is_duplicate_account
FROM stg.customers c
JOIN stg.customers m ON m.customer_code = c.master_customer_code
JOIN stg.branches b ON b.branch_code = c.branch_code;
ALTER TABLE mart.dim_customer ADD PRIMARY KEY (customer_key), ADD UNIQUE (customer_code);

-- ---------------------------------------------------------------------- facts
-- One row per invoice line
CREATE TABLE mart.fact_sales AS
SELECT l.invoice_no, l.line_no, i.order_no,
       i.invoice_date, i.delivery_date,
       c.customer_key, p.product_key, b.branch_key, r.rep_key,
       l.qty_ordered, l.qty_invoiced, l.unit_price, l.list_price, l.unit_cost,
       (l.unit_price * l.qty_invoiced)::numeric(16,2)                AS gross_sales,
       (l.unit_price * l.qty_invoiced - l.net_amount)::numeric(16,2) AS discount_amount,
       l.net_amount                                                  AS net_sales,
       l.vat_amount,
       (l.unit_cost * l.qty_invoiced)::numeric(16,2)                 AS cost_of_sales,
       (l.net_amount - l.unit_cost * l.qty_invoiced)::numeric(16,2)  AS gross_profit,
       i.is_duplicate, i.is_cutoff_error,
       l.price_not_on_list, l.billed_more_than_ordered, l.vat_missing
FROM stg.invoice_lines l
JOIN stg.invoices i USING (invoice_no)
JOIN stg.customers sc USING (customer_code)
JOIN mart.dim_customer c USING (customer_code)
JOIN mart.dim_product p USING (sku)
JOIN mart.dim_branch b ON b.branch_code = sc.branch_code
JOIN mart.dim_sales_rep r ON r.rep_code = i.rep_code;
ALTER TABLE mart.fact_sales ADD PRIMARY KEY (invoice_no, line_no),
    ADD FOREIGN KEY (invoice_date) REFERENCES mart.dim_date,
    ADD FOREIGN KEY (customer_key) REFERENCES mart.dim_customer,
    ADD FOREIGN KEY (product_key) REFERENCES mart.dim_product,
    ADD FOREIGN KEY (branch_key) REFERENCES mart.dim_branch,
    ADD FOREIGN KEY (rep_key) REFERENCES mart.dim_sales_rep;

-- One row per credit note
CREATE TABLE mart.fact_credit_notes AS
SELECT n.credit_note_no, n.credit_note_date, n.invoice_no, c.customer_key, p.product_key, b.branch_key,
       n.reason, n.qty_credited, n.net_amount AS net_credit, n.vat_amount, n.total_amount
FROM stg.credit_notes n
JOIN stg.customers sc USING (customer_code)
JOIN mart.dim_customer c USING (customer_code)
JOIN mart.dim_product p USING (sku)
JOIN mart.dim_branch b ON b.branch_code = sc.branch_code;
ALTER TABLE mart.fact_credit_notes ADD PRIMARY KEY (credit_note_no),
    ADD FOREIGN KEY (credit_note_date) REFERENCES mart.dim_date,
    ADD FOREIGN KEY (customer_key) REFERENCES mart.dim_customer,
    ADD FOREIGN KEY (product_key) REFERENCES mart.dim_product,
    ADD FOREIGN KEY (branch_key) REFERENCES mart.dim_branch;

-- One row per movement on the customer account. The running total is the AR balance
CREATE TABLE mart.fact_ar_transactions AS
WITH movements AS (
    SELECT 'Invoice' AS transaction_type, invoice_no AS document_no, invoice_date AS transaction_date,
           customer_code, total_amount AS amount, is_duplicate
    FROM stg.invoices
    UNION ALL
    SELECT 'Credit note', credit_note_no, credit_note_date, customer_code, -total_amount, false FROM stg.credit_notes
    UNION ALL
    SELECT 'Receipt', receipt_no, receipt_date, customer_code, -amount, is_duplicate FROM stg.receipts
    UNION ALL
    SELECT 'Write-off', write_off_no, write_off_date, customer_code, -amount, false FROM stg.write_offs
)
SELECT m.document_no, m.transaction_type, m.transaction_date, c.customer_key, b.branch_key, m.amount, m.is_duplicate
FROM movements m
JOIN stg.customers sc USING (customer_code)
JOIN mart.dim_customer c USING (customer_code)
JOIN mart.dim_branch b ON b.branch_code = sc.branch_code;
ALTER TABLE mart.fact_ar_transactions ADD PRIMARY KEY (document_no),
    ADD FOREIGN KEY (transaction_date) REFERENCES mart.dim_date,
    ADD FOREIGN KEY (customer_key) REFERENCES mart.dim_customer,
    ADD FOREIGN KEY (branch_key) REFERENCES mart.dim_branch;

-- One row per open item at each month end: unpaid invoices, and cash not yet
-- matched to an invoice (shown as a negative balance)
CREATE TABLE mart.fact_ar_snapshot AS
WITH month_ends AS (
    SELECT DISTINCT month_end AS snapshot_date
    FROM mart.dim_date
    WHERE month_end BETWEEN DATE '2023-07-31' AND DATE '2026-09-30'
), settled AS (
    SELECT invoice_no, credit_note_date AS settled_date, total_amount AS amount FROM stg.credit_notes
    UNION ALL
    SELECT invoice_no, allocated_date, amount FROM stg.receipt_allocations
    UNION ALL
    SELECT invoice_no, write_off_date, amount FROM stg.write_offs
), invoice_items AS (
    SELECT e.snapshot_date, i.invoice_no AS document_no, i.customer_code, i.invoice_date AS document_date,
           i.due_date, i.is_duplicate, i.total_amount - coalesce(sum(s.amount), 0) AS balance
    FROM month_ends e
    JOIN stg.invoices i ON i.invoice_date <= e.snapshot_date
    LEFT JOIN settled s ON s.invoice_no = i.invoice_no AND s.settled_date <= e.snapshot_date
    GROUP BY e.snapshot_date, i.invoice_no
), receipt_items AS (
    SELECT e.snapshot_date, r.receipt_no, r.customer_code, r.receipt_date, r.is_duplicate,
           -(r.amount - coalesce(sum(a.amount), 0)) AS balance
    FROM month_ends e
    JOIN stg.receipts r ON r.receipt_date <= e.snapshot_date
    LEFT JOIN stg.receipt_allocations a ON a.receipt_no = r.receipt_no AND a.allocated_date <= e.snapshot_date
    GROUP BY e.snapshot_date, r.receipt_no
), items AS (
    SELECT snapshot_date, 'Invoice' AS item_type, document_no, customer_code, document_date, due_date, is_duplicate, balance
    FROM invoice_items WHERE balance <> 0
    UNION ALL
    SELECT snapshot_date, 'Unallocated cash', receipt_no, customer_code, receipt_date, NULL, is_duplicate, balance
    FROM receipt_items WHERE balance <> 0
), aged AS (
    SELECT *, CASE WHEN item_type = 'Invoice' THEN greatest(snapshot_date - due_date, 0) END AS days_overdue
    FROM items
)
SELECT g.snapshot_date, g.item_type, g.document_no, c.customer_key, b.branch_key,
       g.document_date, g.due_date, g.days_overdue,
       CASE WHEN g.days_overdue IS NULL THEN 'Unallocated cash'
            WHEN g.days_overdue = 0     THEN 'Not yet due'
            WHEN g.days_overdue <= 30   THEN '1-30 days'
            WHEN g.days_overdue <= 60   THEN '31-60 days'
            WHEN g.days_overdue <= 90   THEN '61-90 days'
            WHEN g.days_overdue <= 180  THEN '91-180 days'
            WHEN g.days_overdue <= 360  THEN '181-360 days'
            ELSE 'Over 360 days' END AS ageing_bucket,
       CASE WHEN g.days_overdue IS NULL THEN 8
            WHEN g.days_overdue = 0     THEN 1
            WHEN g.days_overdue <= 30   THEN 2
            WHEN g.days_overdue <= 60   THEN 3
            WHEN g.days_overdue <= 90   THEN 4
            WHEN g.days_overdue <= 180  THEN 5
            WHEN g.days_overdue <= 360  THEN 6
            ELSE 7 END AS ageing_sort,
       g.balance::numeric(16,2) AS balance,
       g.is_duplicate,
       EXISTS (SELECT 1 FROM stg.disputes d
               WHERE d.invoice_no = g.document_no AND d.opened_date <= g.snapshot_date
                 AND (d.closed_date IS NULL OR d.closed_date > g.snapshot_date)) AS is_disputed
FROM aged g
JOIN stg.customers sc USING (customer_code)
JOIN mart.dim_customer c USING (customer_code)
JOIN mart.dim_branch b ON b.branch_code = sc.branch_code;
ALTER TABLE mart.fact_ar_snapshot ADD PRIMARY KEY (snapshot_date, document_no),
    ADD FOREIGN KEY (snapshot_date) REFERENCES mart.dim_date,
    ADD FOREIGN KEY (customer_key) REFERENCES mart.dim_customer,
    ADD FOREIGN KEY (branch_key) REFERENCES mart.dim_branch;

-- One row per month, branch and category
CREATE TABLE mart.fact_targets AS
SELECT t.target_month, b.branch_key, t.category, t.target_net_sales
FROM stg.sales_targets t JOIN mart.dim_branch b USING (branch_code);
ALTER TABLE mart.fact_targets ADD PRIMARY KEY (target_month, branch_key, category),
    ADD FOREIGN KEY (target_month) REFERENCES mart.dim_date,
    ADD FOREIGN KEY (branch_key) REFERENCES mart.dim_branch;

CREATE INDEX ON mart.fact_sales (invoice_date);
CREATE INDEX ON mart.fact_sales (customer_key);
CREATE INDEX ON mart.fact_sales (product_key);
CREATE INDEX ON mart.fact_ar_transactions (customer_key, transaction_date);
CREATE INDEX ON mart.fact_ar_snapshot (customer_key);
ANALYZE;
