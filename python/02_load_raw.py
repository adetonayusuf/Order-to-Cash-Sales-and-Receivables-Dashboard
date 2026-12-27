"""
Stage 1 - Create the database, build the raw schema and load every CSV.

Run : python python/02_load_raw.py
Reads the connection from .env (see .env.example); asks for the password if it is blank.
Safe to re-run. The rebuild and load are one transaction, so a failure changes nothing.
"""
import csv
import getpass
import os
import sys
import time
from pathlib import Path

import psycopg2
from dotenv import load_dotenv
from psycopg2 import sql

ROOT = Path(__file__).resolve().parents[1]
RAW = ROOT / "data" / "raw"
DDL = ROOT / "sql" / "01_create_raw_tables.sql"

TABLES = ["branches", "sales_reps", "customers", "products", "price_history", "sales_orders",
          "sales_order_lines", "invoices", "invoice_lines", "credit_notes", "receipts",
          "receipt_allocations", "write_offs", "disputes", "gl_postings", "sales_targets"]


def settings():
    load_dotenv(ROOT / ".env")
    return {
        "host": os.getenv("PGHOST", "localhost"),
        "port": os.getenv("PGPORT", "5432"),
        "user": os.getenv("PGUSER", "postgres"),
        "password": os.getenv("PGPASSWORD") or getpass.getpass("PostgreSQL password: "),
    }, os.getenv("PGDATABASE", "order_to_cash")


def create_database(conn_args, name):
    conn = psycopg2.connect(dbname="postgres", **conn_args)
    conn.autocommit = True
    try:
        with conn.cursor() as cur:
            cur.execute("SELECT 1 FROM pg_database WHERE datname = %s", (name,))
            if cur.fetchone() is None:
                cur.execute(sql.SQL("CREATE DATABASE {} ENCODING 'UTF8' TEMPLATE template0").format(sql.Identifier(name)))
                print(f"Created database {name}")
    finally:
        conn.close()


def load(conn_args, name):
    conn = psycopg2.connect(dbname=name, **conn_args)
    conn.set_client_encoding("UTF8")
    total, started = 0, time.perf_counter()
    try:
        with conn, conn.cursor() as cur:
            cur.execute(DDL.read_text(encoding="utf-8"))
            for table in TABLES:
                path = RAW / f"{table}.csv"
                with path.open(encoding="utf-8", newline="") as f:
                    reader = csv.reader(f)
                    header = next(reader)
                    expected = sum(1 for _ in reader)
                    f.seek(0)
                    cur.copy_expert(
                        sql.SQL("COPY raw.{} ({}) FROM STDIN WITH (FORMAT csv, HEADER true)").format(
                            sql.Identifier(table), sql.SQL(", ").join(map(sql.Identifier, header))), f)
                cur.execute(sql.SQL("SELECT count(*) FROM raw.{}").format(sql.Identifier(table)))
                loaded = cur.fetchone()[0]
                if loaded != expected:
                    raise RuntimeError(f"{table}: file has {expected:,} rows but {loaded:,} loaded")
                total += loaded
                print(f"  {table:<22}{loaded:>10,} rows  OK")
    finally:
        conn.close()
    print(f"Loaded {total:,} rows in {time.perf_counter() - started:.1f} seconds")


if __name__ == "__main__":
    missing = [t for t in TABLES if not (RAW / f"{t}.csv").exists()]
    if missing:
        sys.exit(f"Missing files: {', '.join(missing)}. Run python/01_generate_data.py first.")
    args, database = settings()
    try:
        create_database(args, database)
    except psycopg2.OperationalError as error:
        sys.exit(f"Could not connect to PostgreSQL. Check .env and that the service is running.\n{error}")
    load(args, database)
