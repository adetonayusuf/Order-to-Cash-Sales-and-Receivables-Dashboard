"""
Stage 4 - Create the Power BI views and print the figures the report should show.

Run : python python/05_prepare_power_bi.py
Then open "power_bi/Order to Cash.pbip" in Power BI Desktop and choose Refresh.
Needs the controls from 04_run_analysis.py. Safe to re-run.
"""
import getpass
import os
import sys
from pathlib import Path

import psycopg2
from dotenv import load_dotenv

ROOT = Path(__file__).resolve().parents[1]

# The same definitions as the report, worked out separately in SQL. FY2026, all branches.
EXPECTED = """
WITH s AS (
    SELECT d.financial_year AS fy, sum(net_sales) AS sales, sum(gross_profit) AS profit, sum(qty_invoiced) AS cartons
    FROM mart.fact_sales f JOIN mart.dim_date d ON d.date_key = f.invoice_date WHERE NOT is_duplicate GROUP BY 1
), t AS (
    SELECT sum(target_net_sales) AS target FROM mart.fact_targets t JOIN mart.dim_date d ON d.date_key = t.target_month
    WHERE d.financial_year = 2026
), a AS (
    SELECT sum(balance) AS ar, sum(balance) FILTER (WHERE days_overdue > 0) AS overdue,
           sum(balance) FILTER (WHERE days_overdue > 90) AS over_90
    FROM mart.fact_ar_snapshot WHERE snapshot_date = DATE '2026-09-30' AND item_type = 'Invoice' AND NOT is_duplicate
), b AS (
    SELECT sum(amount) AS billed FROM mart.fact_ar_transactions
    WHERE transaction_type = 'Invoice' AND NOT is_duplicate AND transaction_date BETWEEN DATE '2026-07-01' AND DATE '2026-09-30'
), p AS (
    SELECT sum(amount * days_late) / sum(amount) AS late, sum(amount) FILTER (WHERE days_late <= 0) / sum(amount) AS on_time
    FROM pbi.payments WHERE allocated_date BETWEEN DATE '2025-10-01' AND DATE '2026-09-30'
), l AS (
    SELECT count(*) AS over_limit FROM (
        SELECT 1 FROM mart.fact_ar_snapshot a JOIN mart.dim_customer c USING (customer_key)
        WHERE snapshot_date = DATE '2026-09-30' AND NOT is_duplicate
        GROUP BY customer_key, c.credit_limit HAVING sum(balance) > c.credit_limit) x
)
SELECT v.* FROM s y JOIN s ly ON ly.fy = 2025 AND y.fy = 2026, t, a, b, p, l,
LATERAL (VALUES
    ('Executive Summary', 'Net sales',            to_char(y.sales / 1e6, 'FM999,999') || 'm'),
    ('Executive Summary', 'Growth on last year',  to_char((y.sales / ly.sales - 1) * 100, 'FM990.0') || '%'),
    ('Executive Summary', 'Gross margin',         to_char(y.profit / y.sales * 100, 'FM990.0') || '%'),
    ('Executive Summary', 'Receivables',          to_char(a.ar / 1e6, 'FM999,990.0') || 'm'),
    ('Executive Summary', 'DSO (days)',           to_char(a.ar / b.billed * 92, 'FM990.0')),
    ('Executive Summary', 'Overdue share',        to_char(a.overdue / a.ar * 100, 'FM990.0') || '%'),
    ('Sales Performance', 'Target achieved',      to_char(y.sales / t.target * 100, 'FM990.0') || '%'),
    ('Sales Performance', 'Cartons sold',         to_char(y.cartons, 'FM999,999,999')),
    ('Receivables Ageing', 'Over 90 days overdue', to_char(a.over_90 / 1e6, 'FM999,990.0') || 'm'),
    ('Collections and Credit Risk', 'Average days late',    to_char(p.late, 'FM990.0')),
    ('Collections and Credit Risk', 'Paid on time',         to_char(p.on_time * 100, 'FM990.0') || '%'),
    ('Collections and Credit Risk', 'Customers over limit', l.over_limit::text)
) AS v (page, card, value)
"""


def connect():
    load_dotenv(ROOT / ".env")
    return psycopg2.connect(
        host=os.getenv("PGHOST", "localhost"),
        port=os.getenv("PGPORT", "5432"),
        user=os.getenv("PGUSER", "postgres"),
        password=os.getenv("PGPASSWORD") or getpass.getpass("PostgreSQL password: "),
        dbname=os.getenv("PGDATABASE", "order_to_cash"),
    )


def main():
    try:
        conn = connect()
    except psycopg2.OperationalError as error:
        sys.exit(f"Could not connect to PostgreSQL. Check .env and that the service is running.\n{error}")
    conn.set_client_encoding("UTF8")
    try:
        with conn.cursor() as cur:
            cur.execute("SELECT to_regclass('ctl.v_ecl_provision'), to_regclass('mart.fact_sales')")
            if None in cur.fetchone():
                sys.exit("The controls are missing. Run python/04_run_analysis.py first.")
            cur.execute((ROOT / "sql" / "09_power_bi_views.sql").read_text(encoding="utf-8"))
            conn.commit()
            cur.execute("SELECT count(*) FROM information_schema.views WHERE table_schema = 'pbi'")
            print(f"{cur.fetchone()[0]} Power BI views created\n")
            print("The report should show these figures (FY2026, all branches, naira)")
            cur.execute(EXPECTED)
            last = None
            for page, card, value in cur.fetchall():
                if page != last:
                    print(f"\n  {page}")
                last = page
                print(f"    {card:<26}{value:>14}")
    finally:
        conn.close()
    print('\nNow open "power_bi\\Order to Cash.pbip" in Power BI Desktop and choose Refresh.')


if __name__ == "__main__":
    main()
