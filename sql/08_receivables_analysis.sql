-- ============================================================================
-- Stage 3: receivables analysis, 14 business questions
-- Balances include VAT and are in millions of naira (ngn_m).
-- Ageing excludes duplicate invoices unless a question says "as reported".
-- Each query runs on its own: highlight one and press F5.
-- ============================================================================

-- R01. How old is the money we are owed at 30 September 2026?
SELECT ageing_bucket, count(*) AS invoices, round(sum(balance) / 1e6, 1) AS balance_ngn_m,
       round(sum(balance) / sum(sum(balance)) OVER () * 100, 1) AS share_pct,
       round(sum(balance) FILTER (WHERE is_disputed) / 1e6, 1) AS in_dispute_ngn_m
FROM mart.fact_ar_snapshot
WHERE snapshot_date = DATE '2026-09-30' AND item_type = 'Invoice' AND NOT is_duplicate
GROUP BY ageing_bucket, ageing_sort ORDER BY ageing_sort;

-- R02. Is the debt getting older over time?
SELECT snapshot_date, round(sum(balance) / 1e6, 1) AS receivables_ngn_m,
       round(sum(balance) FILTER (WHERE ageing_sort = 1) / sum(balance) * 100, 1) AS not_yet_due_pct,
       round(sum(balance) FILTER (WHERE ageing_sort = 2) / sum(balance) * 100, 1) AS days_1_30_pct,
       round(sum(balance) FILTER (WHERE ageing_sort IN (3, 4)) / sum(balance) * 100, 1) AS days_31_90_pct,
       round(coalesce(sum(balance) FILTER (WHERE ageing_sort > 4), 0) / sum(balance) * 100, 1) AS over_90_pct
FROM mart.fact_ar_snapshot
WHERE item_type = 'Invoice' AND NOT is_duplicate AND extract(month FROM snapshot_date) IN (3, 6, 9, 12)
GROUP BY 1 ORDER BY 1;

-- R03. How many days of sales are tied up (DSO), and how much is lateness?
-- DSO = receivables / last 3 months' invoices x days. Best possible DSO uses only invoices not yet due.
WITH b AS (
    SELECT snapshot_date, sum(balance) AS ar, sum(balance) FILTER (WHERE ageing_sort = 1) AS not_due
    FROM mart.fact_ar_snapshot WHERE item_type = 'Invoice' AND NOT is_duplicate GROUP BY 1
), s AS (
    SELECT b.snapshot_date, sum(t.amount) AS billed,
           b.snapshot_date - (date_trunc('month', b.snapshot_date) - interval '2 months')::date + 1 AS days
    FROM b JOIN mart.fact_ar_transactions t
      ON t.transaction_type = 'Invoice' AND NOT t.is_duplicate
     AND t.transaction_date BETWEEN (date_trunc('month', b.snapshot_date) - interval '2 months')::date AND b.snapshot_date
    GROUP BY 1
)
SELECT snapshot_date, round(ar / 1e6, 1) AS receivables_ngn_m, round(ar / billed * days, 1) AS dso_days,
       round(not_due / billed * days, 1) AS best_possible_dso, round((ar - not_due) / billed * days, 1) AS days_lost_to_lateness
FROM b JOIN s USING (snapshot_date) WHERE snapshot_date >= DATE '2023-09-30' ORDER BY 1;

-- R04. How good are we at collecting what was collectable (CEI)?
-- CEI = (opening + billed - closing) / (opening + billed - closing not yet due). 100% is perfect.
WITH b AS (
    SELECT snapshot_date, sum(balance) AS closing, sum(balance) FILTER (WHERE ageing_sort = 1) AS not_due
    FROM mart.fact_ar_snapshot WHERE item_type = 'Invoice' AND NOT is_duplicate GROUP BY 1
), i AS (
    SELECT d.month_end AS snapshot_date, sum(t.amount) AS billed
    FROM mart.fact_ar_transactions t JOIN mart.dim_date d ON d.date_key = t.transaction_date
    WHERE t.transaction_type = 'Invoice' AND NOT t.is_duplicate GROUP BY 1
), x AS (SELECT *, lag(closing) OVER (ORDER BY snapshot_date) AS opening FROM b JOIN i USING (snapshot_date))
SELECT snapshot_date, round(billed / 1e6, 1) AS billed_ngn_m, round((opening + billed - closing) / 1e6, 1) AS cleared_ngn_m,
       round((opening + billed - closing) / (opening + billed - not_due) * 100, 1) AS cei_pct
FROM x WHERE snapshot_date >= DATE '2023-10-31' ORDER BY 1;

-- R05. Which branches carry the most overdue debt?
WITH s AS (
    SELECT c.branch_name, sum(t.amount) AS billed FROM mart.fact_ar_transactions t JOIN mart.dim_customer c USING (customer_key)
    WHERE t.transaction_type = 'Invoice' AND NOT t.is_duplicate AND t.transaction_date BETWEEN DATE '2026-07-01' AND DATE '2026-09-30' GROUP BY 1
)
SELECT c.branch_name, round(sum(a.balance) / 1e6, 1) AS receivables_ngn_m,
       round(sum(a.balance) FILTER (WHERE a.days_overdue > 0) / 1e6, 1) AS overdue_ngn_m,
       round(sum(a.balance) FILTER (WHERE a.days_overdue > 0) / sum(a.balance) * 100, 1) AS overdue_pct,
       round(sum(a.balance) FILTER (WHERE a.days_overdue > 30) / sum(a.balance) * 100, 1) AS over_30_days_pct,
       round(sum(a.balance) / s.billed * 92, 1) AS dso_days
FROM mart.fact_ar_snapshot a JOIN mart.dim_customer c USING (customer_key) JOIN s USING (branch_name)
WHERE a.snapshot_date = DATE '2026-09-30' AND a.item_type = 'Invoice' AND NOT a.is_duplicate
GROUP BY c.branch_name, s.billed ORDER BY overdue_pct DESC;

-- R06. Is any branch's payment behaviour getting worse?
-- Average days between due date and payment, weighted by value
SELECT c.branch_name,
       round(sum(x.late * x.amount) FILTER (WHERE x.q = '2025Q3') / sum(x.amount) FILTER (WHERE x.q = '2025Q3'), 1) AS jul_sep_2025,
       round(sum(x.late * x.amount) FILTER (WHERE x.q = '2025Q4') / sum(x.amount) FILTER (WHERE x.q = '2025Q4'), 1) AS oct_dec_2025,
       round(sum(x.late * x.amount) FILTER (WHERE x.q = '2026Q1') / sum(x.amount) FILTER (WHERE x.q = '2026Q1'), 1) AS jan_mar_2026,
       round(sum(x.late * x.amount) FILTER (WHERE x.q = '2026Q2') / sum(x.amount) FILTER (WHERE x.q = '2026Q2'), 1) AS apr_jun_2026,
       round(sum(x.late * x.amount) FILTER (WHERE x.q = '2026Q3') / sum(x.amount) FILTER (WHERE x.q = '2026Q3'), 1) AS jul_sep_2026
FROM (SELECT i.customer_code, a.allocated_date - i.due_date AS late, a.amount, to_char(a.allocated_date, 'YYYY"Q"Q') AS q
      FROM stg.receipt_allocations a JOIN stg.invoices i USING (invoice_no) WHERE NOT a.is_wrong_customer) x
JOIN mart.dim_customer c USING (customer_code) GROUP BY 1 ORDER BY jul_sep_2026 DESC;

-- R07. Which channels ignore their credit terms?
SELECT c.channel, round(sum(c.payment_terms_days * a.amount) / sum(a.amount), 1) AS agreed_terms_days,
       round(sum((a.allocated_date - i.invoice_date) * a.amount) / sum(a.amount), 1) AS actual_days_to_pay,
       round(sum((a.allocated_date - i.due_date) * a.amount) / sum(a.amount), 1) AS days_late,
       round(sum(a.amount) FILTER (WHERE a.allocated_date <= i.due_date) / sum(a.amount) * 100, 1) AS paid_on_time_pct
FROM stg.receipt_allocations a JOIN stg.invoices i USING (invoice_no) JOIN mart.dim_customer c USING (customer_code)
WHERE a.allocated_date BETWEEN DATE '2025-10-01' AND DATE '2026-09-30' AND NOT a.is_wrong_customer
GROUP BY 1 ORDER BY days_late DESC;

-- R08. Who should the collections team call first?
SELECT rank() OVER (ORDER BY sum(a.balance) FILTER (WHERE a.days_overdue > 0) DESC NULLS LAST) AS call_order,
       c.master_customer_name AS customer, min(c.branch_name) AS branch_name, min(c.channel) AS channel,
       round(sum(a.balance) / 1e6, 1) AS owed_ngn_m,
       round(sum(a.balance) FILTER (WHERE a.days_overdue > 0) / 1e6, 1) AS overdue_ngn_m,
       max(a.days_overdue) AS oldest_days_overdue, bool_or(a.is_disputed) AS has_open_dispute
FROM mart.fact_ar_snapshot a JOIN mart.dim_customer c USING (customer_key)
WHERE a.snapshot_date = DATE '2026-09-30' AND a.item_type = 'Invoice' AND NOT a.is_duplicate
GROUP BY c.master_customer_code, 2 ORDER BY 1 LIMIT 20;

-- R09. Which customers are over their credit limit?
SELECT c.customer_name, c.branch_name, c.channel, round(c.credit_limit / 1e6, 1) AS credit_limit_ngn_m,
       round(sum(a.balance) / 1e6, 1) AS owed_ngn_m, round((sum(a.balance) - c.credit_limit) / 1e6, 1) AS over_limit_ngn_m,
       round(sum(a.balance) / c.credit_limit * 100) AS used_pct,
       round(coalesce(sum(a.balance) FILTER (WHERE a.days_overdue > 0), 0) / 1e6, 1) AS overdue_ngn_m
FROM mart.fact_ar_snapshot a JOIN mart.dim_customer c USING (customer_key)
WHERE a.snapshot_date = DATE '2026-09-30' AND NOT a.is_duplicate
GROUP BY c.customer_key HAVING sum(a.balance) > c.credit_limit ORDER BY over_limit_ngn_m DESC;

-- R10. How much customer cash is sitting unallocated?
SELECT CASE WHEN a.is_duplicate THEN 'Receipt entered twice' ELSE 'Paid on account, not matched' END AS cause,
       count(*) AS receipts, round(-sum(a.balance) / 1e6, 1) AS value_ngn_m,
       round(avg(a.snapshot_date - a.document_date)) AS average_age_days, max(a.snapshot_date - a.document_date) AS oldest_days
FROM mart.fact_ar_snapshot a WHERE a.snapshot_date = DATE '2026-09-30' AND a.item_type = 'Unallocated cash'
GROUP BY 1 ORDER BY 3 DESC;

-- R11. What do customers dispute, and how long does it take to settle?
SELECT reason, count(*) AS disputes, round(sum(disputed_amount) / 1e6, 1) AS disputed_ngn_m,
       round(avg(closed_date - opened_date), 1) AS avg_days_to_settle,
       count(*) FILTER (WHERE closed_date IS NULL) AS still_open,
       round(coalesce(sum(disputed_amount) FILTER (WHERE closed_date IS NULL), 0) / 1e6, 1) AS open_value_ngn_m
FROM stg.disputes GROUP BY 1 ORDER BY 2 DESC;

-- R12. How risky is each customer?
-- Score out of 9: up to 3 points each for lateness, share overdue and limit use
WITH pay AS (
    SELECT c.customer_key, sum((a.allocated_date - i.due_date) * a.amount) / sum(a.amount) AS days_late
    FROM stg.receipt_allocations a JOIN stg.invoices i USING (invoice_no) JOIN mart.dim_customer c USING (customer_code)
    WHERE a.allocated_date > DATE '2026-03-31' AND NOT a.is_wrong_customer GROUP BY 1
), bal AS (
    SELECT customer_key, sum(balance) AS owed, coalesce(sum(balance) FILTER (WHERE days_overdue > 0), 0) AS overdue
    FROM mart.fact_ar_snapshot WHERE snapshot_date = DATE '2026-09-30' AND item_type = 'Invoice' AND NOT is_duplicate GROUP BY 1
), scored AS (
    SELECT b.*, CASE WHEN p.days_late IS NULL OR p.days_late > 30 THEN 3 WHEN p.days_late > 15 THEN 2 WHEN p.days_late > 5 THEN 1 ELSE 0 END
              + CASE WHEN b.overdue / b.owed > .6 THEN 3 WHEN b.overdue / b.owed > .4 THEN 2 WHEN b.overdue / b.owed > .2 THEN 1 ELSE 0 END
              + CASE WHEN b.owed / c.credit_limit > 1.2 THEN 3 WHEN b.owed / c.credit_limit > 1 THEN 2 WHEN b.owed / c.credit_limit > .8 THEN 1 ELSE 0 END AS score
    FROM bal b JOIN mart.dim_customer c USING (customer_key) LEFT JOIN pay p USING (customer_key)
)
SELECT CASE WHEN score >= 7 THEN '1 High' WHEN score >= 4 THEN '2 Medium' ELSE '3 Low' END AS risk_group,
       count(*) AS customers, round(sum(owed) / 1e6, 1) AS owed_ngn_m, round(sum(overdue) / 1e6, 1) AS overdue_ngn_m,
       round(sum(owed) / sum(sum(owed)) OVER () * 100, 1) AS share_of_debt_pct
FROM scored GROUP BY 1 ORDER BY 1;

-- R13. What moved the receivables balance each year (as reported)?
WITH y AS (
    SELECT d.financial_year AS fy, sum(t.amount) AS net,
           sum(t.amount) FILTER (WHERE t.transaction_type = 'Invoice') AS invoices,
           sum(t.amount) FILTER (WHERE t.transaction_type = 'Credit note') AS credit_notes,
           sum(t.amount) FILTER (WHERE t.transaction_type = 'Receipt') AS receipts,
           sum(t.amount) FILTER (WHERE t.transaction_type = 'Write-off') AS write_offs
    FROM mart.fact_ar_transactions t JOIN mart.dim_date d ON d.date_key = t.transaction_date GROUP BY 1
), r AS (SELECT *, sum(net) OVER (ORDER BY fy) AS closing FROM y)
SELECT fy AS financial_year, round((closing - net) / 1e6, 1) AS opening_ngn_m, round(invoices / 1e6, 1) AS invoices_ngn_m,
       round(credit_notes / 1e6, 1) AS credit_notes_ngn_m, round(receipts / 1e6, 1) AS receipts_ngn_m,
       round(coalesce(write_offs, 0) / 1e6, 1) AS write_offs_ngn_m, round(closing / 1e6, 1) AS closing_ngn_m
FROM r WHERE fy >= 2024 ORDER BY 1;

-- R14. How much cash would better collection release?
WITH ar AS (
    SELECT c.branch_name, a.balance, a.days_overdue
    FROM mart.fact_ar_snapshot a JOIN mart.dim_customer c USING (customer_key)
    WHERE a.snapshot_date = DATE '2026-09-30' AND a.item_type = 'Invoice' AND NOT a.is_duplicate
), b AS (
    SELECT branch_name, sum(balance) AS owed, coalesce(sum(balance) FILTER (WHERE days_overdue > 0), 0) AS overdue FROM ar GROUP BY 1
), others AS (SELECT sum(overdue) / sum(owed) AS rate FROM b WHERE branch_name <> 'Kano')
SELECT 'Collect everything more than 30 days overdue' AS action, round(sum(balance) / 1e6, 1) AS cash_released_ngn_m FROM ar WHERE days_overdue > 30
UNION ALL
SELECT 'Halve all overdue debt', round(sum(balance) / 2 / 1e6, 1) FROM ar WHERE days_overdue > 0
UNION ALL
SELECT 'Bring Kano to the overdue share of other branches', round((overdue - (owed - overdue) * rate / (1 - rate)) / 1e6, 1)
FROM b, others WHERE branch_name = 'Kano';
