"""
Stage 3 - Build the controls, run all 30 analysis questions and save the answers.

Run    : python python/04_run_analysis.py
Output : results/*.csv, one file per question (they open in Excel)
Needs the star schema from 03_build_warehouse.py. Safe to re-run.
"""
import csv
import getpass
import os
import re
import sys
from pathlib import Path

import psycopg2
from dotenv import load_dotenv

ROOT = Path(__file__).resolve().parents[1]
RESULTS = ROOT / "results"
QUESTION = re.compile(r"^-- ([SR]\d\d)\. (.+)$", re.MULTILINE)
CONTROLS = [
    ("C01", "AR to GL reconciliation", "SELECT description, documents, amount, gross_value FROM ctl.v_ar_gl_reconciliation ORDER BY line_no"),
    ("C02", "Documents behind the difference", "SELECT * FROM ctl.ar_gl_differences ORDER BY cause, document_no"),
    ("C03", "Exceptions and actions", "SELECT * FROM ctl.v_exceptions ORDER BY item_no"),
    ("C04", "Expected credit loss", "SELECT * FROM ctl.v_ecl_provision ORDER BY line_no"),
    ("C05", "Proposed journals", "SELECT * FROM ctl.proposed_journals ORDER BY journal_no, debit = 0, account_code"),
    ("C06", "Corrected receivables", "SELECT * FROM ctl.v_corrected_ar"),
]


def connect():
    load_dotenv(ROOT / ".env")
    return psycopg2.connect(
        host=os.getenv("PGHOST", "localhost"),
        port=os.getenv("PGPORT", "5432"),
        user=os.getenv("PGUSER", "postgres"),
        password=os.getenv("PGPASSWORD") or getpass.getpass("PostgreSQL password: "),
        dbname=os.getenv("PGDATABASE", "order_to_cash"),
    )


def questions(file):
    """Split a SQL file into (code, question, query) using its '-- S01. ...' headings."""
    parts = QUESTION.split((ROOT / "sql" / file).read_text(encoding="utf-8"))
    return list(zip(parts[1::3], parts[2::3], parts[3::3]))


def main():
    try:
        conn = connect()
    except psycopg2.OperationalError as error:
        sys.exit(f"Could not connect to PostgreSQL. Check .env and that the service is running.\n{error}")
    conn.set_client_encoding("UTF8")
    RESULTS.mkdir(exist_ok=True)
    empty = []
    try:
        with conn.cursor() as cur:
            cur.execute("SELECT to_regclass('mart.fact_ar_snapshot')")
            if cur.fetchone()[0] is None:
                sys.exit("The star schema is missing. Run python/03_build_warehouse.py first.")
            cur.execute((ROOT / "sql" / "06_build_controls.sql").read_text(encoding="utf-8"))
            conn.commit()
            print("Controls built\n")
            for code, title, query in CONTROLS + questions("07_sales_analysis.sql") + questions("08_receivables_analysis.sql"):
                cur.execute(query)
                rows = cur.fetchall()
                with (RESULTS / f"{code}.csv").open("w", encoding="utf-8-sig", newline="") as f:
                    writer = csv.writer(f)
                    writer.writerow([c.name for c in cur.description])
                    writer.writerows(rows)
                if not rows:
                    empty.append(code)
                print(f"  {code}  {title:<72}{len(rows):>4} rows")

            print("\nAR to GL reconciliation at 30 September 2026 (NGN)")
            cur.execute(CONTROLS[0][2])
            for description, documents, amount, _ in cur.fetchall():
                count = f"({documents} documents)" if documents else ""
                print(f"  {description:<40}{count:<16}{amount:>20,.2f}")

            cur.execute("SELECT gl_after, subledger_after, ecl_allowance, net_receivable FROM ctl.v_corrected_ar")
            gl, sub, ecl, net = cur.fetchone()
            print("\nAfter the proposed journals (NGN)")
            for label, value in (("GL control account", gl), ("AR subledger", sub), ("Expected credit loss allowance", -ecl), ("Net receivables", net)):
                print(f"  {label:<56}{value:>20,.2f}")

            print("\nControl tests")
            cur.execute("SELECT test_no, test, problems, result FROM ctl.test_results ORDER BY test_no")
            tests = cur.fetchall()
            for number, test, problems, result in tests:
                print(f"  {result}  {number}. {test}" + ("" if result == "PASS" else f"   <-- {problems:,}"))
    finally:
        conn.close()
    failed = sum(t[3] == "FAIL" for t in tests)
    print(f"\n{len(tests) - failed} of {len(tests)} control tests passed. Answers saved in {RESULTS}")
    if empty:
        print(f"No rows returned by: {', '.join(empty)}")
    sys.exit(1 if failed or empty else 0)


if __name__ == "__main__":
    main()
