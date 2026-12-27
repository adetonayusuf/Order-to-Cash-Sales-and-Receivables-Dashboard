"""
Stage 2 - Build the staging layer and star schema, then run the tests.

Run : python python/03_build_warehouse.py
Needs the raw layer from 02_load_raw.py. Safe to re-run.
"""
import getpass
import os
import sys
import time
from pathlib import Path

import psycopg2
from dotenv import load_dotenv

ROOT = Path(__file__).resolve().parents[1]
STEPS = [("Staging layer", "03_build_staging.sql"),
         ("Star schema", "04_build_star_schema.sql"),
         ("Tests", "05_run_tests.sql")]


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
            cur.execute("SELECT to_regclass('raw.invoices')")
            if cur.fetchone()[0] is None:
                sys.exit("The raw layer is missing. Run python/02_load_raw.py first.")
            for name, file in STEPS:
                started = time.perf_counter()
                cur.execute((ROOT / "sql" / file).read_text(encoding="utf-8"))
                conn.commit()
                print(f"{name:<15} built in {time.perf_counter() - started:5.1f} seconds")

            print("\nTable sizes")
            for table in ("dim_date", "dim_branch", "dim_sales_rep", "dim_product", "dim_customer", "fact_sales",
                          "fact_credit_notes", "fact_ar_transactions", "fact_ar_snapshot", "fact_targets"):
                cur.execute(f"SELECT count(*) FROM mart.{table}")
                print(f"  mart.{table:<22}{cur.fetchone()[0]:>10,}")

            print("\nData quality issues flagged")
            cur.execute("SELECT issue, found_in, records FROM stg.v_data_quality_summary ORDER BY item_no")
            for issue, found_in, records in cur.fetchall():
                print(f"  {issue:<34}{found_in:<15}{records:>5,}")

            print("\nTests")
            cur.execute("SELECT test_no, test, problems, result FROM test.results ORDER BY test_no")
            results = cur.fetchall()
            for number, test, problems, result in results:
                note = "" if result == "PASS" else f"   <-- {problems:,} problems"
                print(f"  {result}  {number:>2}. {test}{note}")
    finally:
        conn.close()
    failed = sum(r[3] == "FAIL" for r in results)
    print(f"\n{len(results) - failed} of {len(results)} tests passed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
