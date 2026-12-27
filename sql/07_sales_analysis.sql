-- ============================================================================
-- Stage 3: sales analysis, 16 business questions
-- Duplicate invoices are excluded unless a question says "as reported".
-- Money is in millions of naira (ngn_m) before VAT. FY = October to September.
-- Each query runs on its own: highlight one and press F5.
-- ============================================================================

-- S01. How far are reported sales from corrected sales?
WITH s AS (
    SELECT d.financial_year, sum(f.net_sales) AS reported, sum(f.net_sales) FILTER (WHERE f.is_duplicate) AS duplicates
    FROM mart.fact_sales f JOIN mart.dim_date d ON d.date_key = f.invoice_date GROUP BY 1
), c AS (
    SELECT d.financial_year, sum(n.net_credit) AS credits
    FROM mart.fact_credit_notes n JOIN mart.dim_date d ON d.date_key = n.credit_note_date GROUP BY 1
)
SELECT s.financial_year,
       round(s.reported / 1e6, 1)                 AS invoiced_ngn_m,
       round(coalesce(s.duplicates, 0) / 1e6, 1)  AS duplicate_invoices_ngn_m,
       round(coalesce(c.credits, 0) / 1e6, 1)     AS credit_notes_ngn_m,
       round((s.reported - coalesce(s.duplicates, 0) - coalesce(c.credits, 0)) / 1e6, 1) AS corrected_ngn_m
FROM s LEFT JOIN c USING (financial_year)
WHERE s.financial_year >= 2024
ORDER BY 1;

-- S02. How fast are sales and profit growing?
WITH y AS (
    SELECT d.financial_year, sum(f.net_sales) AS sales, sum(f.gross_profit) AS profit,
           count(DISTINCT f.invoice_no) AS invoices, sum(f.qty_invoiced) AS cartons
    FROM mart.fact_sales f JOIN mart.dim_date d ON d.date_key = f.invoice_date
    WHERE NOT f.is_duplicate AND d.financial_year >= 2024 GROUP BY 1
)
SELECT financial_year, round(sales / 1e6, 1) AS net_sales_ngn_m,
       round((sales / lag(sales) OVER w - 1) * 100, 1) AS sales_growth_pct,
       round((cartons::numeric / lag(cartons) OVER w - 1) * 100, 1) AS volume_growth_pct,
       round(profit / 1e6, 1) AS gross_profit_ngn_m, round(profit / sales * 100, 2) AS gross_margin_pct,
       invoices, round(sales / invoices / 1e6, 2) AS avg_invoice_ngn_m
FROM y WINDOW w AS (ORDER BY financial_year) ORDER BY 1;

-- S03. What does the monthly trend look like against last year?
WITH m AS (
    SELECT d.month_start, d.month_label, sum(f.net_sales) AS sales
    FROM mart.fact_sales f JOIN mart.dim_date d ON d.date_key = f.invoice_date
    WHERE NOT f.is_duplicate GROUP BY 1, 2
), t AS (
    SELECT *, lag(sales, 12) OVER w AS last_year,
           sum(sales) OVER (ORDER BY month_start ROWS 11 PRECEDING) AS rolling_12m,
           row_number() OVER w AS n
    FROM m WINDOW w AS (ORDER BY month_start)
)
SELECT month_start, month_label, round(sales / 1e6, 1) AS net_sales_ngn_m,
       round((sales / last_year - 1) * 100, 1) AS growth_on_last_year_pct,
       CASE WHEN n >= 12 THEN round(rolling_12m / 1e6, 1) END AS rolling_12m_ngn_m
FROM t WHERE month_start >= DATE '2023-10-01' ORDER BY 1;

-- S04. Did FY2026 grow from price, volume or product mix?
WITH p AS (
    SELECT dp.category, f.product_key,
           coalesce(sum(f.net_sales)    FILTER (WHERE d.financial_year = 2025), 0) AS r0,
           coalesce(sum(f.net_sales)    FILTER (WHERE d.financial_year = 2026), 0) AS r1,
           coalesce(sum(f.qty_invoiced) FILTER (WHERE d.financial_year = 2025), 0)::numeric AS q0,
           coalesce(sum(f.qty_invoiced) FILTER (WHERE d.financial_year = 2026), 0)::numeric AS q1
    FROM mart.fact_sales f JOIN mart.dim_date d ON d.date_key = f.invoice_date JOIN mart.dim_product dp USING (product_key)
    WHERE NOT f.is_duplicate GROUP BY 1, 2
), c AS (
    SELECT category, sum(r0) AS r0, sum(r1) AS r1, sum(q1) / sum(q0) - 1 AS volume_growth,
           sum(r1 - q1 * r0 / q0) AS price_effect
    FROM p GROUP BY 1
)
SELECT coalesce(category, 'Total') AS category, round(sum(r0) / 1e6, 1) AS fy2025_ngn_m,
       round(sum(price_effect) / 1e6, 1) AS price_ngn_m,
       round(sum(r0 * volume_growth) / 1e6, 1) AS volume_ngn_m,
       round(sum(r1 - r0 - price_effect - r0 * volume_growth) / 1e6, 1) AS mix_ngn_m,
       round(sum(r1) / 1e6, 1) AS fy2026_ngn_m
FROM c GROUP BY ROLLUP (category) ORDER BY grouping(category), sum(r1) DESC;

-- S05. Are selling prices keeping up with cost inflation?
WITH q AS (
    SELECT valid_from, avg(list_price) AS price, avg(unit_cost) AS cost FROM (
        SELECT valid_from, list_price / first_value(list_price) OVER w AS list_price,
               unit_cost / first_value(unit_cost) OVER w AS unit_cost
        FROM stg.price_history WINDOW w AS (PARTITION BY sku ORDER BY valid_from)) x
    GROUP BY 1
), m AS (
    SELECT date_trunc('quarter', invoice_date)::date AS valid_from, sum(gross_profit) / sum(net_sales) AS margin
    FROM mart.fact_sales WHERE NOT is_duplicate GROUP BY 1
)
SELECT valid_from AS quarter_start, round(cost * 100, 1) AS cost_index, round(price * 100, 1) AS price_index,
       round((price / cost - 1) * 100, 1) AS price_ahead_of_cost_pct, round(margin * 100, 2) AS gross_margin_pct
FROM q JOIN m USING (valid_from) ORDER BY 1;

-- S06. Which branches beat their FY2026 target?
WITH a AS (
    SELECT f.branch_key, sum(f.net_sales) AS actual, sum(f.gross_profit) AS profit
    FROM mart.fact_sales f JOIN mart.dim_date d ON d.date_key = f.invoice_date
    WHERE d.financial_year = 2026 AND NOT f.is_duplicate GROUP BY 1
), t AS (
    SELECT t.branch_key, sum(t.target_net_sales) AS target
    FROM mart.fact_targets t JOIN mart.dim_date d ON d.date_key = t.target_month WHERE d.financial_year = 2026 GROUP BY 1
)
SELECT b.branch_name, round(a.actual / 1e6, 1) AS actual_ngn_m, round(t.target / 1e6, 1) AS target_ngn_m,
       round((a.actual - t.target) / 1e6, 1) AS variance_ngn_m, round(a.actual / t.target * 100, 1) AS achieved_pct,
       round(a.profit / a.actual * 100, 2) AS gross_margin_pct
FROM a JOIN t USING (branch_key) JOIN mart.dim_branch b USING (branch_key) ORDER BY achieved_pct DESC;

-- S07. Which categories bring sales, and which bring profit?
SELECT p.category, round(sum(f.net_sales) / 1e6, 1) AS net_sales_ngn_m,
       round(sum(f.net_sales) / sum(sum(f.net_sales)) OVER () * 100, 1) AS share_of_sales_pct,
       round(sum(f.gross_profit) / sum(sum(f.gross_profit)) OVER () * 100, 1) AS share_of_profit_pct,
       round(sum(f.gross_profit) / sum(f.net_sales) * 100, 2) AS gross_margin_pct
FROM mart.fact_sales f JOIN mart.dim_product p USING (product_key) JOIN mart.dim_date d ON d.date_key = f.invoice_date
WHERE d.financial_year = 2026 AND NOT f.is_duplicate GROUP BY 1 ORDER BY 2 DESC;

-- S08. Which products matter most (ABC analysis)?
WITH p AS (
    SELECT p.product_name, p.category, sum(f.net_sales) AS sales, sum(f.gross_profit) AS profit
    FROM mart.fact_sales f JOIN mart.dim_product p USING (product_key) JOIN mart.dim_date d ON d.date_key = f.invoice_date
    WHERE d.financial_year = 2026 AND NOT f.is_duplicate GROUP BY 1, 2
), r AS (
    SELECT *, sum(sales) OVER (ORDER BY sales DESC) / sum(sales) OVER () AS cumulative,
           rank() OVER (ORDER BY sales DESC) AS sales_rank, rank() OVER (ORDER BY profit DESC) AS profit_rank FROM p
)
SELECT sales_rank, product_name, category, round(sales / 1e6, 1) AS net_sales_ngn_m,
       round(cumulative * 100, 1) AS cumulative_pct, profit_rank, round(profit / sales * 100, 2) AS gross_margin_pct,
       CASE WHEN cumulative <= .70 THEN 'A' WHEN cumulative <= .90 THEN 'B' ELSE 'C' END AS abc_class
FROM r ORDER BY 1;

-- S09. How dependent are we on our biggest customers?
WITH c AS (
    SELECT d.financial_year, m.master_customer_code, sum(f.net_sales) AS sales
    FROM mart.fact_sales f JOIN mart.dim_customer m USING (customer_key) JOIN mart.dim_date d ON d.date_key = f.invoice_date
    WHERE NOT f.is_duplicate AND d.financial_year >= 2024 GROUP BY 1, 2
), r AS (
    SELECT *, row_number() OVER (PARTITION BY financial_year ORDER BY sales DESC) AS rn,
           count(*) OVER (PARTITION BY financial_year) AS n, sales / sum(sales) OVER (PARTITION BY financial_year) AS share
    FROM c
)
SELECT financial_year, max(n) AS customers, round(max(share) * 100, 1) AS largest_customer_pct,
       round(sum(share) FILTER (WHERE rn <= 10) * 100, 1) AS top_10_pct,
       round(sum(share) FILTER (WHERE rn <= n * .2) * 100, 1) AS top_fifth_of_customers_pct,
       round(sum(share * share) * 10000) AS hhi_index
FROM r GROUP BY 1 ORDER BY 1;

-- S10. Who are the top 15 customers, and are they growing?
WITH c AS (
    SELECT m.master_customer_code, m.master_customer_name, min(m.channel) AS channel, min(m.branch_name) AS branch_name,
           coalesce(sum(f.net_sales) FILTER (WHERE d.financial_year = 2025), 0) AS fy25,
           coalesce(sum(f.net_sales) FILTER (WHERE d.financial_year = 2026), 0) AS fy26,
           sum(f.gross_profit) FILTER (WHERE d.financial_year = 2026) AS profit
    FROM mart.fact_sales f JOIN mart.dim_customer m USING (customer_key) JOIN mart.dim_date d ON d.date_key = f.invoice_date
    WHERE NOT f.is_duplicate GROUP BY 1, 2
)
SELECT rank() OVER (ORDER BY fy26 DESC) AS position, master_customer_name AS customer, channel, branch_name,
       round(fy26 / 1e6, 1) AS fy2026_ngn_m, round((fy26 / nullif(fy25, 0) - 1) * 100, 1) AS growth_pct,
       round(profit / fy26 * 100, 2) AS gross_margin_pct
FROM c ORDER BY fy26 DESC LIMIT 15;

-- S11. Which sales channel is worth the most after discounts?
SELECT c.channel, count(DISTINCT c.master_customer_code) AS customers, round(sum(f.net_sales) / 1e6, 1) AS net_sales_ngn_m,
       round(sum(f.net_sales) / count(DISTINCT f.invoice_no) / 1e6, 2) AS avg_invoice_ngn_m,
       round(sum(f.discount_amount) / sum(f.gross_sales) * 100, 2) AS discount_pct,
       round(sum(f.gross_profit) / sum(f.net_sales) * 100, 2) AS gross_margin_pct
FROM mart.fact_sales f JOIN mart.dim_customer c USING (customer_key) JOIN mart.dim_date d ON d.date_key = f.invoice_date
WHERE d.financial_year = 2026 AND NOT f.is_duplicate GROUP BY 1 ORDER BY 3 DESC;

-- S12. How do sales reps rank within their branch?
SELECT r.home_branch, rank() OVER (PARTITION BY r.home_branch ORDER BY sum(f.net_sales) DESC) AS rank_in_branch, r.rep_name,
       round(sum(f.net_sales) / 1e6, 1) AS net_sales_ngn_m, count(DISTINCT f.customer_key) AS customers_served,
       round(sum(f.net_sales) / sum(sum(f.net_sales)) OVER (PARTITION BY r.home_branch) * 100, 1) AS share_of_branch_pct,
       round(sum(f.gross_profit) / sum(f.net_sales) * 100, 2) AS gross_margin_pct
FROM mart.fact_sales f JOIN mart.dim_sales_rep r USING (rep_key) JOIN mart.dim_date d ON d.date_key = f.invoice_date
WHERE d.financial_year = 2026 AND NOT f.is_duplicate GROUP BY 1, r.rep_key, 3 ORDER BY 1, 2;

-- S13. Why are customers sending goods back?
SELECT n.reason, count(*) AS credit_notes, round(sum(n.net_credit) / 1e6, 1) AS value_ngn_m,
       round(sum(n.net_credit) / sum(sum(n.net_credit)) OVER () * 100, 1) AS share_pct,
       round(sum(n.net_credit) / (SELECT sum(f.net_sales) FROM mart.fact_sales f JOIN mart.dim_date x ON x.date_key = f.invoice_date
                                  WHERE x.financial_year = 2026 AND NOT f.is_duplicate) * 100, 3) AS pct_of_sales
FROM mart.fact_credit_notes n JOIN mart.dim_date d ON d.date_key = n.credit_note_date
WHERE d.financial_year = 2026 GROUP BY 1 ORDER BY 3 DESC;

-- S14. How much do short deliveries cost us?
SELECT b.branch_name,
       round(sum(least(f.qty_invoiced, f.qty_ordered))::numeric / sum(f.qty_ordered) * 100, 2) AS fill_rate_pct,
       count(*) FILTER (WHERE f.qty_invoiced < f.qty_ordered) AS short_lines,
       round(sum(greatest(f.qty_ordered - f.qty_invoiced, 0) * f.net_sales / f.qty_invoiced) / 1e6, 1) AS sales_not_delivered_ngn_m
FROM mart.fact_sales f JOIN mart.dim_branch b USING (branch_key) JOIN mart.dim_date d ON d.date_key = f.invoice_date
WHERE d.financial_year = 2026 AND NOT f.is_duplicate GROUP BY 1 ORDER BY 4 DESC;

-- S15. Are we winning more customers than we lose?
WITH c AS (
    SELECT m.master_customer_code AS code, d.financial_year AS fy, sum(f.net_sales) AS sales
    FROM mart.fact_sales f JOIN mart.dim_customer m USING (customer_key) JOIN mart.dim_date d ON d.date_key = f.invoice_date
    WHERE NOT f.is_duplicate AND d.financial_year >= 2024 GROUP BY 1, 2
), p AS (
    SELECT coalesce(n.fy, o.fy + 1) AS fy, coalesce(n.sales, 0) AS now, coalesce(o.sales, 0) AS before
    FROM c n FULL JOIN c o ON o.code = n.code AND o.fy = n.fy - 1
)
SELECT fy AS financial_year, count(*) FILTER (WHERE now > 0 AND before > 0) AS retained,
       count(*) FILTER (WHERE before = 0) AS new_customers, count(*) FILTER (WHERE now = 0) AS lost_customers,
       round(sum(now - before) FILTER (WHERE now > 0 AND before > 0) / 1e6, 1) AS growth_from_retained_ngn_m,
       round(sum(now) FILTER (WHERE before = 0) / 1e6, 1) AS sales_from_new_ngn_m,
       round(sum(before) FILTER (WHERE now = 0) / 1e6, 1) AS sales_lost_ngn_m
FROM p WHERE fy IN (2025, 2026) GROUP BY 1 ORDER BY 1;

-- S16. Which months are always strong or weak?
WITH m AS (
    SELECT d.financial_year, d.financial_month_no, d.month_name, sum(f.qty_invoiced) AS cartons
    FROM mart.fact_sales f JOIN mart.dim_date d ON d.date_key = f.invoice_date
    WHERE NOT f.is_duplicate AND d.financial_year >= 2024 GROUP BY 1, 2, 3
), x AS (SELECT *, cartons / avg(cartons) OVER (PARTITION BY financial_year) * 100 AS idx FROM m)
SELECT financial_month_no, month_name, round(avg(idx), 1) AS seasonal_index,
       round(min(idx), 1) AS lowest_year, round(max(idx), 1) AS highest_year
FROM x GROUP BY 1, 2 ORDER BY 1;
