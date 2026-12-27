-- ============================================================================
-- Stage 3: accounting controls (ctl), as at 30 September 2026
--   1. AR subledger to GL reconciliation, built document by document
--   2. Exceptions with their value and the action needed
--   3. IFRS 9 expected credit loss, simplified approach (provision matrix)
--   4. Proposed journals, proving that both ledgers then agree
-- Safe to re-run: it drops and rebuilds the ctl schema only.
-- ============================================================================
DROP SCHEMA IF EXISTS ctl CASCADE;
CREATE SCHEMA ctl;

-- Every assumption used below sits here, so it can be challenged and changed
CREATE TABLE ctl.assumptions (
    as_of                 date,
    history_from          date,     -- loss history: invoices due from this date
    history_to            date,     -- ... to this date (old enough to have been written off)
    forward_looking       numeric,  -- uplift on past loss rates for the economic outlook
    impaired_overdue_days int,      -- individually assessed if this overdue AND
    impaired_silent_days  int       -- nothing has been received for this long
);
INSERT INTO ctl.assumptions VALUES ('2026-09-30', '2023-07-01', '2025-12-31', 1.10, 90, 120);

-- ------------------------------------------------- 1. AR to GL reconciliation
CREATE TABLE ctl.ar_gl_differences AS
WITH a AS (SELECT as_of FROM ctl.assumptions),
subledger AS (
    SELECT document_no, transaction_type, transaction_date, amount
    FROM mart.fact_ar_transactions, a WHERE transaction_date <= as_of
), ledger AS (
    SELECT g.document_ref AS document_no, g.source, min(g.posting_date) AS posting_date,
           sum(g.debit - g.credit) AS amount, min(g.posting_date) <= a.as_of AS in_period
    FROM stg.gl_postings g CROSS JOIN a
    WHERE g.account_code = '1200'
    GROUP BY g.document_ref, g.source, a.as_of
), compared AS (
    SELECT coalesce(s.document_no, l.document_no)    AS document_no,
           coalesce(s.transaction_type, l.source)    AS document_type,
           s.transaction_date, l.posting_date,
           coalesce(s.amount, 0)                     AS subledger_amount,
           CASE WHEN l.in_period THEN l.amount ELSE 0 END AS gl_amount,
           CASE WHEN s.document_no IS NULL       THEN 'In the GL but not in the subledger'
                WHEN l.document_no IS NULL       THEN 'Never posted to the GL'
                WHEN NOT l.in_period             THEN 'Posted to the GL in the next period'
                ELSE 'Posted to the GL at the wrong amount' END AS cause
    FROM subledger s
    FULL JOIN ledger l USING (document_no)
)
SELECT document_no, document_type, transaction_date, posting_date, subledger_amount, gl_amount,
       gl_amount - subledger_amount AS difference, cause
FROM compared
WHERE gl_amount <> subledger_amount;

-- gross_value ignores signs, because errors that cancel out are still errors
CREATE VIEW ctl.v_ar_gl_reconciliation AS
WITH a AS (SELECT as_of FROM ctl.assumptions),
sub AS (SELECT sum(amount) AS v FROM mart.fact_ar_transactions, a WHERE transaction_date <= as_of),
gl  AS (SELECT sum(debit - credit) AS v FROM stg.gl_postings, a WHERE account_code = '1200' AND posting_date <= as_of)
SELECT 1 AS line_no, 'Balance per AR subledger' AS description, NULL::bigint AS documents,
       v AS amount, NULL::numeric AS gross_value FROM sub
UNION ALL
SELECT 1 + row_number() OVER (ORDER BY cause), cause, count(*), sum(difference), sum(abs(difference))
FROM ctl.ar_gl_differences GROUP BY cause
UNION ALL
SELECT 8, 'Balance per GL control account', NULL, v, NULL FROM gl
UNION ALL
SELECT 9, 'Unexplained', NULL, gl.v - sub.v - (SELECT sum(difference) FROM ctl.ar_gl_differences), NULL FROM gl, sub;

-- --------------------------------------------------- 2. exceptions with values
CREATE VIEW ctl.v_exceptions AS
SELECT * FROM (
    SELECT 1 AS item_no, 'Duplicate invoices' AS exception, count(*) AS records, sum(total_amount) AS value_ngn,
           'Overstated' AS effect_on_ar, 'Cancel the second invoice' AS action
    FROM stg.invoices WHERE is_duplicate
    UNION ALL
    SELECT 2, 'Duplicate receipts', count(*), sum(amount), 'Understated', 'Reverse the second entry after checking the bank statement'
    FROM stg.receipts WHERE is_duplicate
    UNION ALL
    SELECT 3, 'VAT missing on taxable products', count(*), sum(round(l.net_amount * p.vat_rate_pct / 100, 2)), 'Understated',
           'Bill the VAT to the customer'
    FROM stg.invoice_lines l JOIN stg.products p USING (sku) WHERE l.vat_missing
    UNION ALL
    SELECT 4, 'Invoiced below approved price', count(*), sum((l.list_price - l.unit_price) * l.qty_invoiced * (1 - l.discount_pct / 100))::numeric(16,2),
           'Review', 'Confirm approval or rebill the shortfall'
    FROM stg.invoice_lines l WHERE l.price_not_on_list AND l.unit_price < l.list_price
    UNION ALL
    SELECT 5, 'Invoiced above approved price', count(*), sum((l.unit_price - l.list_price) * l.qty_invoiced * (1 - l.discount_pct / 100))::numeric(16,2),
           'Review', 'Likely dispute: confirm or credit the excess'
    FROM stg.invoice_lines l WHERE l.price_not_on_list AND l.unit_price > l.list_price
    UNION ALL
    SELECT 6, 'Billed more than ordered', count(*), sum((l.qty_invoiced - l.qty_ordered) * l.unit_price * (1 - l.discount_pct / 100))::numeric(16,2),
           'Review', 'Check the delivery note, then credit if needed'
    FROM stg.invoice_lines l WHERE l.billed_more_than_ordered
    UNION ALL
    SELECT 7, 'Header does not equal lines', count(*), sum(abs(net_amount - lines_net_amount)), 'Review', 'Correct the invoice total'
    FROM stg.invoices WHERE header_differs_from_lines
    UNION ALL
    SELECT 8, 'Cash on the wrong customer', count(*), sum(amount), 'None in total', 'Move the cash to the right account'
    FROM stg.receipt_allocations WHERE is_wrong_customer
    UNION ALL
    SELECT 9, 'Delivered in the month after invoice', count(*), sum(net_amount), 'Timing', 'Recognise revenue in the month of delivery'
    FROM stg.invoices WHERE is_cutoff_error
) t;

-- --------------------------------------------- 3. IFRS 9 expected credit loss
CREATE TABLE ctl.ageing_buckets (ageing_sort int PRIMARY KEY, ageing_bucket text, from_day int);
INSERT INTO ctl.ageing_buckets VALUES (1, 'Not yet due', 0), (2, '1-30 days', 1), (3, '31-60 days', 31),
    (4, '61-90 days', 61), (5, '91-180 days', 91), (6, '181-360 days', 181), (7, 'Over 360 days', 361);

-- Loss rate = of the money still owed when invoices entered a bucket, how much was finally written off
CREATE TABLE ctl.ecl_loss_rates AS
WITH a AS (SELECT * FROM ctl.assumptions),
cohort AS (
    SELECT i.invoice_no, i.due_date, i.total_amount,
           coalesce((SELECT sum(w.amount) FROM stg.write_offs w WHERE w.invoice_no = i.invoice_no), 0) AS written_off
    FROM stg.invoices i, a
    WHERE i.due_date BETWEEN a.history_from AND a.history_to AND NOT i.is_duplicate
), settled AS (
    SELECT invoice_no, credit_note_date AS settled_date, total_amount AS amount FROM stg.credit_notes
    UNION ALL SELECT invoice_no, allocated_date, amount FROM stg.receipt_allocations
), entered AS (          -- balance on the day each invoice entered each bucket
    SELECT b.ageing_sort, c.invoice_no, c.written_off, w.first_write_off,
           c.due_date + b.from_day AS entry_date,
           c.total_amount - coalesce(sum(s.amount) FILTER (WHERE s.settled_date < c.due_date + b.from_day), 0) AS balance
    FROM cohort c
    CROSS JOIN ctl.ageing_buckets b
    LEFT JOIN settled s USING (invoice_no)
    LEFT JOIN (SELECT invoice_no, min(write_off_date) AS first_write_off FROM stg.write_offs GROUP BY 1) w USING (invoice_no)
    GROUP BY b.ageing_sort, b.from_day, c.invoice_no, c.due_date, c.total_amount, c.written_off, w.first_write_off
)
SELECT ageing_sort, sum(balance)::numeric(18,2) AS balance_entering, sum(written_off)::numeric(18,2) AS written_off,
       round(sum(written_off) / sum(balance), 6) AS historical_loss_rate
FROM entered, a
WHERE balance > 0 AND entry_date <= a.as_of AND (first_write_off IS NULL OR first_write_off >= entry_date)
GROUP BY ageing_sort;

-- Open invoices at the reporting date. Duplicates are left out: they are errors, not credit losses
CREATE TABLE ctl.ecl_invoices AS
WITH a AS (SELECT * FROM ctl.assumptions),
last_cash AS (SELECT customer_code, max(receipt_date) AS last_receipt FROM stg.receipts WHERE NOT is_duplicate GROUP BY 1),
worst AS (
    SELECT customer_key, max(days_overdue) AS max_overdue
    FROM mart.fact_ar_snapshot, a
    WHERE snapshot_date = as_of AND item_type = 'Invoice' AND NOT is_duplicate GROUP BY 1
)
SELECT s.document_no AS invoice_no, s.customer_key, s.branch_key, s.ageing_sort, s.ageing_bucket, s.days_overdue, s.balance,
       w.max_overdue > a.impaired_overdue_days
         AND coalesce(l.last_receipt, DATE '1900-01-01') < a.as_of - a.impaired_silent_days AS is_individually_impaired
FROM mart.fact_ar_snapshot s
CROSS JOIN a
JOIN mart.dim_customer c USING (customer_key)
JOIN worst w USING (customer_key)
LEFT JOIN last_cash l ON l.customer_code = c.customer_code
WHERE s.snapshot_date = a.as_of AND s.item_type = 'Invoice' AND NOT s.is_duplicate;
ALTER TABLE ctl.ecl_invoices ADD PRIMARY KEY (invoice_no);

CREATE VIEW ctl.v_ecl_provision AS
WITH rates AS (
    SELECT b.*, r.historical_loss_rate,
           CASE WHEN b.ageing_sort = 7 THEN 1.0                      -- over 360 days: provided in full
                ELSE least(r.historical_loss_rate * a.forward_looking, 1.0) END AS loss_rate
    FROM ctl.ageing_buckets b JOIN ctl.ecl_loss_rates r USING (ageing_sort) CROSS JOIN ctl.assumptions a
)
SELECT r.ageing_sort AS line_no, 'Provision matrix' AS method, r.ageing_bucket,
       coalesce(sum(e.balance), 0) AS gross_receivable,
       round(r.historical_loss_rate * 100, 2) AS historical_loss_pct, round(r.loss_rate * 100, 2) AS loss_rate_pct,
       round(coalesce(sum(e.balance), 0) * r.loss_rate, 2) AS expected_credit_loss
FROM rates r
LEFT JOIN ctl.ecl_invoices e ON e.ageing_sort = r.ageing_sort AND NOT e.is_individually_impaired
GROUP BY r.ageing_sort, r.ageing_bucket, r.historical_loss_rate, r.loss_rate
UNION ALL
SELECT 8, 'Individually assessed', 'Customers who have stopped paying', coalesce(sum(balance), 0), NULL, 100.00, coalesce(sum(balance), 0)
FROM ctl.ecl_invoices WHERE is_individually_impaired;

-- ------------------------------------------------------ 4. proposed journals
CREATE TABLE ctl.proposed_journals (
    journal_no text, affects text, description text, account_code text, account_name text,
    debit numeric(16,2) NOT NULL DEFAULT 0, credit numeric(16,2) NOT NULL DEFAULT 0
);
INSERT INTO ctl.proposed_journals
WITH missing AS (
    SELECT CASE d.cause WHEN 'Never posted to the GL' THEN 'J1' ELSE 'J2' END AS j,
           sum(i.net_amount) AS net, sum(i.vat_amount) AS vat, sum(i.total_amount) AS total
    FROM ctl.ar_gl_differences d JOIN stg.invoices i ON i.invoice_no = d.document_no
    WHERE d.cause IN ('Never posted to the GL', 'Posted to the GL in the next period') GROUP BY 1
), wrong_cash AS (SELECT sum(difference) AS v FROM ctl.ar_gl_differences WHERE cause = 'Posted to the GL at the wrong amount'
), manual AS (SELECT sum(difference) AS v FROM ctl.ar_gl_differences WHERE cause = 'In the GL but not in the subledger'
), dup_inv AS (SELECT sum(net_amount) AS net, sum(vat_amount) AS vat, sum(total_amount) AS total FROM stg.invoices WHERE is_duplicate
), dup_rec AS (SELECT sum(amount) AS v FROM stg.receipts WHERE is_duplicate
), vat AS (SELECT value_ngn AS v FROM ctl.v_exceptions WHERE item_no = 3
), ecl AS (SELECT sum(expected_credit_loss) AS v FROM ctl.v_ecl_provision
), txt (j, affects, description) AS (VALUES
    ('J1', 'GL only', 'Post invoices that never reached the GL'),
    ('J2', 'GL only', 'Bring September invoices posted in October into September'),
    ('J3', 'GL only', 'Correct customer receipts posted at the wrong amount'),
    ('J4', 'GL only', 'Reverse unsupported manual journals to AR control'),
    ('J5', 'GL and subledger', 'Cancel duplicate invoices'),
    ('J6', 'GL and subledger', 'Reverse receipts entered twice'),
    ('J7', 'GL and subledger', 'Bill VAT left off taxable products'),
    ('J8', 'GL only', 'Recognise the IFRS 9 expected credit loss allowance')
), entries (j, code, name, amount) AS (     -- positive = debit, negative = credit
    SELECT j, '1200', 'AR control', total FROM missing
    UNION ALL SELECT j, '4000', 'Revenue', -net FROM missing
    UNION ALL SELECT j, '2210', 'VAT payable', -vat FROM missing
    UNION ALL SELECT 'J3', '1200', 'AR control', -v FROM wrong_cash
    UNION ALL SELECT 'J3', '1010', 'Bank', v FROM wrong_cash
    UNION ALL SELECT 'J4', '1200', 'AR control', -v FROM manual
    UNION ALL SELECT 'J4', '6500', 'Bad debts', v FROM manual
    UNION ALL SELECT 'J5', '4000', 'Revenue', net FROM dup_inv
    UNION ALL SELECT 'J5', '2210', 'VAT payable', vat FROM dup_inv
    UNION ALL SELECT 'J5', '1200', 'AR control', -total FROM dup_inv
    UNION ALL SELECT 'J6', '1200', 'AR control', v FROM dup_rec
    UNION ALL SELECT 'J6', '1010', 'Bank', -v FROM dup_rec
    UNION ALL SELECT 'J7', '1200', 'AR control', v FROM vat
    UNION ALL SELECT 'J7', '2210', 'VAT payable', -v FROM vat
    UNION ALL SELECT 'J8', '6510', 'Impairment loss on receivables', v FROM ecl
    UNION ALL SELECT 'J8', '1290', 'Expected credit loss allowance', -v FROM ecl
)
SELECT e.j, t.affects, t.description, e.code, e.name, greatest(e.amount, 0), greatest(-e.amount, 0)
FROM entries e JOIN txt t ON t.j = e.j
ORDER BY e.j, (e.amount < 0), e.code;

CREATE VIEW ctl.v_corrected_ar AS
WITH rec AS (SELECT sum(amount) FILTER (WHERE line_no = 1) AS sub, sum(amount) FILTER (WHERE line_no = 8) AS gl FROM ctl.v_ar_gl_reconciliation),
j AS (SELECT sum(debit - credit) FILTER (WHERE account_code = '1200') AS all_ar,
             sum(debit - credit) FILTER (WHERE account_code = '1200' AND affects = 'GL and subledger') AS sub_ar,
             -sum(debit - credit) FILTER (WHERE account_code = '1290') AS allowance FROM ctl.proposed_journals)
SELECT rec.gl AS gl_before, rec.gl + j.all_ar AS gl_after, rec.sub AS subledger_before, rec.sub + j.sub_ar AS subledger_after,
       j.allowance AS ecl_allowance, rec.gl + j.all_ar - j.allowance AS net_receivable
FROM rec, j;

-- ------------------------------------------------------------ 5. control tests
CREATE TABLE ctl.test_results (test_no int PRIMARY KEY, test text, problems numeric,
    result text GENERATED ALWAYS AS (CASE WHEN problems = 0 THEN 'PASS' ELSE 'FAIL' END) STORED);
INSERT INTO ctl.test_results (test_no, test, problems)
SELECT 25, 'AR to GL reconciliation has nothing unexplained', (SELECT abs(amount) FROM ctl.v_ar_gl_reconciliation WHERE line_no = 9)
UNION ALL SELECT 26, 'Every proposed journal balances',
    (SELECT count(*) FROM (SELECT 1 FROM ctl.proposed_journals GROUP BY journal_no HAVING sum(debit) <> sum(credit)) x)
UNION ALL SELECT 27, 'GL and subledger agree after the journals', (SELECT abs(gl_after - subledger_after) FROM ctl.v_corrected_ar)
UNION ALL SELECT 28, 'Every open invoice is in the credit loss calculation once',
    (SELECT abs((SELECT sum(gross_receivable) FROM ctl.v_ecl_provision)
              - (SELECT sum(balance) FROM mart.fact_ar_snapshot, ctl.assumptions
                 WHERE snapshot_date = as_of AND item_type = 'Invoice' AND NOT is_duplicate)))
UNION ALL SELECT 29, 'Loss rates rise with age',
    (SELECT count(*) FROM (SELECT historical_loss_rate - lag(historical_loss_rate) OVER (ORDER BY ageing_sort) AS step
                           FROM ctl.ecl_loss_rates WHERE ageing_sort < 7) x WHERE step < 0);
