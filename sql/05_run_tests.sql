-- ============================================================================
-- Stage 2: automated tests. Every test returns the number of problems found,
-- so 0 means PASS. Results are stored in test.results.
-- ============================================================================
DROP SCHEMA IF EXISTS test CASCADE;
CREATE SCHEMA test;
CREATE TABLE test.results (
    test_no  int PRIMARY KEY,
    area     text NOT NULL,
    test     text NOT NULL,
    problems numeric NOT NULL,
    result   text GENERATED ALWAYS AS (CASE WHEN problems = 0 THEN 'PASS' ELSE 'FAIL' END) STORED
);

INSERT INTO test.results (test_no, area, test, problems)
-- Completeness: no rows lost or gained between layers
SELECT 1, 'Completeness', 'Customers: raw = stg = mart',
       abs((SELECT count(*) FROM raw.customers) - (SELECT count(*) FROM stg.customers))
     + abs((SELECT count(*) FROM raw.customers) - (SELECT count(*) FROM mart.dim_customer))
UNION ALL SELECT 2, 'Completeness', 'Invoices: raw = stg',
       abs((SELECT count(*) FROM raw.invoices) - (SELECT count(*) FROM stg.invoices))
UNION ALL SELECT 3, 'Completeness', 'Invoice lines: raw = stg = fact_sales',
       abs((SELECT count(*) FROM raw.invoice_lines) - (SELECT count(*) FROM stg.invoice_lines))
     + abs((SELECT count(*) FROM raw.invoice_lines) - (SELECT count(*) FROM mart.fact_sales))
UNION ALL SELECT 4, 'Completeness', 'Receipt allocations: raw = stg',
       abs((SELECT count(*) FROM raw.receipt_allocations) - (SELECT count(*) FROM stg.receipt_allocations))
UNION ALL SELECT 5, 'Completeness', 'AR movements: all four document types reach fact_ar_transactions',
       abs((SELECT count(*) FROM raw.invoices) + (SELECT count(*) FROM raw.credit_notes)
         + (SELECT count(*) FROM raw.receipts) + (SELECT count(*) FROM raw.write_offs)
         - (SELECT count(*) FROM mart.fact_ar_transactions))
UNION ALL SELECT 6, 'Completeness', 'GL postings: raw = stg',
       abs((SELECT count(*) FROM raw.gl_postings) - (SELECT count(*) FROM stg.gl_postings))

-- Accuracy: money agrees between layers
UNION ALL SELECT 7, 'Accuracy', 'Net sales: raw lines = fact_sales',
       abs((SELECT sum(net_amount::numeric) FROM raw.invoice_lines) - (SELECT sum(net_sales) FROM mart.fact_sales))
UNION ALL SELECT 8, 'Accuracy', 'Gross sales less discount = net sales on every line',
       (SELECT count(*) FROM mart.fact_sales WHERE gross_sales - discount_amount <> net_sales)
UNION ALL SELECT 9, 'Accuracy', 'Net sales less cost = gross profit on every line',
       (SELECT count(*) FROM mart.fact_sales WHERE net_sales - cost_of_sales <> gross_profit)
UNION ALL SELECT 10, 'Accuracy', 'Invoice net plus VAT = invoice total',
       (SELECT count(*) FROM stg.invoices WHERE net_amount + vat_amount <> total_amount)
UNION ALL SELECT 11, 'Accuracy', 'GL debits = credits for every document',
       (SELECT count(*) FROM (SELECT 1 FROM stg.gl_postings GROUP BY document_ref HAVING sum(debit) <> sum(credit)) x)
UNION ALL SELECT 12, 'Accuracy', 'Targets: raw = mart',
       abs((SELECT sum(target_net_sales::numeric) FROM raw.sales_targets) - (SELECT sum(target_net_sales) FROM mart.fact_targets))

-- Receivables: the ageing must agree to the account balance
UNION ALL SELECT 13, 'Receivables', 'Ageing total = running AR balance at all 39 month ends',
       (SELECT count(*)
        FROM (SELECT snapshot_date, sum(balance) AS aged FROM mart.fact_ar_snapshot GROUP BY snapshot_date) s
        CROSS JOIN LATERAL (SELECT sum(amount) AS ledger FROM mart.fact_ar_transactions
                            WHERE transaction_date <= s.snapshot_date) t
        WHERE s.aged <> t.ledger)
UNION ALL SELECT 14, 'Receivables', 'All 39 month ends are present',
       39 - (SELECT count(DISTINCT snapshot_date) FROM mart.fact_ar_snapshot)
UNION ALL SELECT 15, 'Receivables', 'No invoice is settled for more than its value',
       (SELECT count(*) FROM mart.fact_ar_snapshot WHERE item_type = 'Invoice' AND balance < 0)
UNION ALL SELECT 16, 'Receivables', 'No receipt is allocated for more than its value',
       (SELECT count(*) FROM mart.fact_ar_snapshot WHERE item_type = 'Unallocated cash' AND balance > 0)
UNION ALL SELECT 17, 'Receivables', 'No cash is allocated before the invoice date',
       (SELECT count(*) FROM stg.receipt_allocations a JOIN stg.invoices i USING (invoice_no)
        WHERE a.allocated_date < i.invoice_date)

-- Validity: cleaned values make sense
UNION ALL SELECT 18, 'Validity', 'Every customer state matches its branch',
       (SELECT count(*) FROM stg.customers c JOIN stg.branches b USING (branch_code) WHERE c.state <> b.state)
UNION ALL SELECT 19, 'Validity', 'Customer opened dates are on or before their first invoice',
       (SELECT count(*) FROM stg.customers c
        JOIN (SELECT customer_code, min(invoice_date) AS first_invoice FROM stg.invoices GROUP BY 1) f USING (customer_code)
        WHERE c.opened_date > f.first_invoice)
UNION ALL SELECT 20, 'Validity', 'Due date = invoice date plus customer terms',
       (SELECT count(*) FROM stg.invoices i JOIN stg.customers c USING (customer_code)
        WHERE i.due_date <> i.invoice_date + c.payment_terms_days)
UNION ALL SELECT 21, 'Validity', 'Quantities and prices are above zero',
       (SELECT count(*) FROM mart.fact_sales WHERE qty_invoiced <= 0 OR unit_price <= 0 OR unit_cost <= 0)
UNION ALL SELECT 22, 'Validity', 'A master account is never itself a duplicate',
       (SELECT count(*) FROM stg.customers c JOIN stg.customers m ON m.customer_code = c.master_customer_code
        WHERE m.is_duplicate_account)
UNION ALL SELECT 23, 'Validity', 'Target categories all exist in dim_product',
       (SELECT count(*) FROM mart.fact_targets t
        WHERE NOT EXISTS (SELECT 1 FROM mart.dim_product p WHERE p.category = t.category))
UNION ALL SELECT 24, 'Validity', 'Date table has no gaps',
       (SELECT (max(date_key) - min(date_key) + 1) - count(*) FROM mart.dim_date);

SELECT test_no, area, test, problems, result FROM test.results ORDER BY test_no;
