-- ============================================================================
-- Stage 1: load checks. Run in pgAdmin after 02_load_raw.py.
-- Each query has its expected result above it.
-- ============================================================================

-- 1. Journals balance. Expected: difference = 0.00
SELECT sum(debit::numeric)                         AS total_debits,
       sum(credit::numeric)                        AS total_credits,
       sum(debit::numeric) - sum(credit::numeric)  AS difference
FROM raw.gl_postings;

-- 2. Orphan records. Expected: 0 on every row
SELECT 'invoices without a customer' AS check_name, count(*) AS problems
FROM raw.invoices i LEFT JOIN raw.customers c USING (customer_code) WHERE c.customer_code IS NULL
UNION ALL
SELECT 'invoices without an order', count(*)
FROM raw.invoices i LEFT JOIN raw.sales_orders o USING (order_no) WHERE o.order_no IS NULL
UNION ALL
SELECT 'invoice lines without an invoice', count(*)
FROM raw.invoice_lines l LEFT JOIN raw.invoices i USING (invoice_no) WHERE i.invoice_no IS NULL
UNION ALL
SELECT 'allocations without a receipt', count(*)
FROM raw.receipt_allocations a LEFT JOIN raw.receipts r USING (receipt_no) WHERE r.receipt_no IS NULL
UNION ALL
SELECT 'allocations without an invoice', count(*)
FROM raw.receipt_allocations a LEFT JOIN raw.invoices i USING (invoice_no) WHERE i.invoice_no IS NULL;

-- 3. AR subledger against the GL control account at 30 September 2026.
--    Expected: a difference. Finding out why is the reconciliation in Stage 3.
WITH subledger AS (
    SELECT (SELECT sum(total_amount::numeric) FROM raw.invoices     WHERE invoice_date::date     <= DATE '2026-09-30')
         - (SELECT sum(total_amount::numeric) FROM raw.credit_notes WHERE credit_note_date::date <= DATE '2026-09-30')
         - (SELECT sum(amount::numeric)       FROM raw.receipts     WHERE receipt_date::date     <= DATE '2026-09-30')
         - (SELECT sum(amount::numeric)       FROM raw.write_offs   WHERE write_off_date::date   <= DATE '2026-09-30') AS balance
), ledger AS (
    SELECT sum(debit::numeric - credit::numeric) AS balance
    FROM raw.gl_postings
    WHERE account_code = '1200' AND posting_date::date <= DATE '2026-09-30'
)
SELECT s.balance AS ar_subledger, l.balance AS gl_control, s.balance - l.balance AS difference
FROM subledger s CROSS JOIN ledger l;

-- 4. First look: net invoiced sales by financial year (October to September)
SELECT CASE WHEN extract(month FROM invoice_date::date) >= 10
            THEN extract(year FROM invoice_date::date) + 1
            ELSE extract(year FROM invoice_date::date) END::int AS financial_year,
       count(*)                                                 AS invoices,
       round(sum(net_amount::numeric) / 1e9, 2)                 AS net_sales_ngn_bn
FROM raw.invoices
GROUP BY 1
ORDER BY 1;
