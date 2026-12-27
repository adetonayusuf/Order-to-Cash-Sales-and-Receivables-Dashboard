-- ============================================================================
-- Stage 4: Power BI layer (pbi)
-- Views only, so no data is copied. Power BI imports from this schema.
-- Run again after rebuilding the warehouse (python/05_prepare_power_bi.py).
-- ============================================================================
DROP SCHEMA IF EXISTS pbi CASCADE;
CREATE SCHEMA pbi;

-- The calendar stops at the reporting date so charts have no empty months
CREATE VIEW pbi.dates AS
SELECT date_key, month_start, month_label, month_sort, month_name, financial_month_no,
       CASE WHEN is_before_fy2024 THEN 'FY2023 (part)' ELSE financial_year_label END AS financial_year,
       CASE WHEN is_before_fy2024 THEN 'FY2023 Q4' ELSE financial_quarter_label END AS financial_quarter,
       financial_year * 10 + financial_quarter AS financial_quarter_sort
FROM mart.dim_date WHERE date_key BETWEEN DATE '2023-07-01' AND DATE '2026-09-30';

CREATE VIEW pbi.customer AS
SELECT customer_key, customer_code, customer_name, master_customer_name AS customer_group, channel,
       payment_terms_days, credit_limit
FROM mart.dim_customer;
CREATE VIEW pbi.product AS SELECT product_key, sku, product_name, brand, category, pack_size FROM mart.dim_product;
CREATE VIEW pbi.branch AS SELECT branch_key, branch_name, region FROM mart.dim_branch;
CREATE VIEW pbi.sales_rep AS SELECT rep_key, rep_name FROM mart.dim_sales_rep;

CREATE VIEW pbi.sales AS
SELECT invoice_no, invoice_date, customer_key, product_key, branch_key, rep_key, qty_ordered, qty_invoiced,
       gross_sales, discount_amount, net_sales, cost_of_sales, is_duplicate
FROM mart.fact_sales;
CREATE VIEW pbi.credit_notes AS
SELECT credit_note_no, credit_note_date, customer_key, product_key, branch_key, reason, net_credit FROM mart.fact_credit_notes;
CREATE VIEW pbi.targets AS SELECT target_month, branch_key, category, target_net_sales FROM mart.fact_targets;
CREATE VIEW pbi.ar_movements AS
SELECT document_no, transaction_type, transaction_date, customer_key, branch_key, amount::numeric(18,2) AS amount, is_duplicate
FROM mart.fact_ar_transactions;
CREATE VIEW pbi.ar_snapshot AS
SELECT snapshot_date, item_type, document_no, customer_key, branch_key, days_overdue, ageing_bucket, ageing_sort, balance,
       is_duplicate, is_disputed
FROM mart.fact_ar_snapshot;

-- One row per payment matched to an invoice; cash on the wrong customer is left out
CREATE VIEW pbi.payments AS
SELECT a.allocation_id, a.allocated_date, c.customer_key, b.branch_key, a.amount,
       a.allocated_date - i.due_date     AS days_late,
       a.allocated_date - i.invoice_date AS days_to_pay
FROM stg.receipt_allocations a
JOIN stg.invoices i USING (invoice_no)
JOIN stg.customers sc USING (customer_code)
JOIN mart.dim_customer c USING (customer_code)
JOIN mart.dim_branch b ON b.branch_code = sc.branch_code
WHERE NOT a.is_wrong_customer;

CREATE VIEW pbi.reconciliation AS
SELECT line_no::int AS line_no, description, documents::int AS documents, amount::numeric(18,2) AS amount, gross_value::numeric(18,2) AS gross_value
FROM ctl.v_ar_gl_reconciliation;
CREATE VIEW pbi.exceptions AS
SELECT item_no, exception, records::int AS records, value_ngn::numeric(18,2) AS value_ngn, effect_on_ar, action FROM ctl.v_exceptions;
CREATE VIEW pbi.credit_loss AS
SELECT line_no, ageing_bucket, gross_receivable::numeric(18,2) AS gross_receivable, (loss_rate_pct / 100)::float8 AS loss_rate,
       expected_credit_loss::numeric(18,2) AS expected_credit_loss
FROM ctl.v_ecl_provision;
CREATE VIEW pbi.journals AS
SELECT (row_number() OVER (ORDER BY journal_no, debit = 0, account_code))::int AS line_no,
       journal_no, description, account_code || ' ' || account_name AS account, debit, credit
FROM ctl.proposed_journals;
