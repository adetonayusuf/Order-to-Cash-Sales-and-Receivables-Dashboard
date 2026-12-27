# Order-to-Cash Analytics: Sales and Receivables

**We made the sale. Did we get the money?** An end-to-end analytics project that follows 50,000 invoices from sales order to cash collected, proves the ledgers agree, and presents the findings in a Power BI report.

`Python` → `PostgreSQL` → `Power BI`

![Executive Summary](images/01_executive_summary.png)

> Palmgate Consumer Goods Ltd is **fictional**. All companies, people, brands and transactions are synthetic.

---

## The idea in plain English

A distributor delivers goods today and gets paid weeks later. In between, the customer owes it money. This project answers four questions any owner would ask:

1. **Are we selling more?** And is it because we raised prices or moved more goods?
2. **Who owes us, and how late are they?**
3. **Can we trust the numbers?** Two sets of records should show the same amount owed.
4. **How much might we never collect?**

## The one-minute version, no accounting needed

[![Five slides from the carousel](images/story_preview.png)](media/order-to-cash-carousel.pdf)

**[Read the carousel (PDF)](media/order-to-cash-carousel.pdf)** · **[Watch the video (MP4, 64 seconds)](media/order-to-cash-story.mp4)**

## Headline results (FY2026, October 2025 to September 2026)

| Question | Answer |
|---|---|
| Net sales | ₦62.8bn, up 32% |
| What drove the growth | Volume added ₦9.8bn, price ₦5.2bn |
| Owed by customers | ₦9.6bn |
| Share of that already overdue | 36% |
| Average time a payment arrives after its due date | 17 days |
| Difference between the two ledgers | ₦58.5m, fully explained by 36 documents |
| Expected credit loss (IFRS 9) | ₦147.6m |

**The finding that matters most:** the Kano branch beat its sales target (102%), yet half of its debt is overdue, and its customers went from paying about 16 days late to 29. On a sales report alone, Kano looks like a success.

The full write-up is in [docs/findings.md](docs/findings.md).

## Report preview

### Sales Performance
![Sales Performance](images/02_sales_performance.png)

### Customers and Products
![Customers and Products](images/03_customers_and_products.png)

### Receivables Ageing
![Receivables Ageing](images/04_receivables_ageing.png)

### Collections and Credit Risk
![Collections and Credit Risk](images/05_collections_and_credit_risk.png)

### Reconciliation and Provision
![Reconciliation and Provision](images/06_reconciliation_and_provision.png)

There is also a **Customer Detail** page: right-click any customer and drill through to see what they buy, owe and how late they pay. Chart titles are measures, so they state the finding for whatever year and branch is selected.

## How it works

```
01_generate_data.py      →  data/raw/*.csv      16 source files, about 1 million rows, with errors planted on purpose
02_load_raw.py           →  schema raw          loaded exactly as received
03_build_warehouse.py    →  schemas stg, mart   cleaned and flagged, then a star schema, then 24 tests
04_run_analysis.py       →  schema ctl          reconciliation, credit loss, journals, 30 business questions, 5 tests
05_prepare_power_bi.py   →  schema pbi          views for the report, plus the figures it should show
power_bi/                →  six pages + drill-through, 199 measures, stored as text files (PBIP)
```

## Getting started

**Requirements:** Python 3.11 or later, PostgreSQL (tested on 16 and 17) and Power BI Desktop.

```powershell
git clone https://github.com/adetonayusuf/Order-to-Cash-Sales-and-Receivables-Dashboard.git
cd Order-to-Cash-Sales-and-Receivables-Dashboard
python -m venv .venv
.venv\Scripts\python -m pip install -r requirements.txt
copy .env.example .env      # then open .env and enter your PostgreSQL password

.venv\Scripts\python python\01_generate_data.py
.venv\Scripts\python python\02_load_raw.py
.venv\Scripts\python python\03_build_warehouse.py
.venv\Scripts\python python\04_run_analysis.py
.venv\Scripts\python python\05_prepare_power_bi.py
```

Then open `power_bi/Order to Cash.pbip` in Power BI Desktop and choose **Refresh**. If your server or database name differs, change it under **Transform data > Edit parameters**.

The password is read from `.env`, which Git ignores.

## Design decisions worth noting

- **Nothing is deleted or quietly corrected.** Suspect records stay in and carry a flag, so totals still agree to the books and every fix is visible.
- **The errors are planted, and there is an answer key.** 1,010 errors of 17 types, from duplicate invoices to cash posted to the wrong customer. `data/answer_key` lets you check whether the SQL finds them.
- **The ledger difference is explained document by document.** Eight proposed journals then bring both ledgers to the same balance, and a test proves it.
- **The credit loss judgements are in one table** (`ctl.assumptions`), so they can be challenged. The 10% forward-looking uplift is illustrative, not a forecast.
- **Balances are never added up across months.** The ageing is a snapshot at each of 39 month ends, and each one is tested against the running ledger balance.
- **Simplifications:** VAT is 7.5% except on staples, and withholding tax is not modelled.

## Repository structure

```
├── python/          generator, loader, build and analysis scripts
├── sql/             schemas, tests, controls and 30 analysis queries
├── power_bi/        the report and data model (open the .pbip file)
├── results/         the answer to each business question, as CSV
├── data/answer_key/ what was planted in the data
├── docs/            findings and data model
├── media/           plain-English carousel and video
└── images/          report pages
```

See also my [Accounts Payable Reconciliation Dashboard](https://github.com/adetonayusuf/Account-Payable-Reconciliation-Dashboard), which covers the other side of working capital.

## About

Built by **Adetona Yusuf**, Chartered Accountant (ICAN) and Microsoft Certified Power BI Data Analyst, with experience across financial reporting, treasury, business intelligence and data engineering.

## Licence

MIT. See [LICENSE](LICENSE).
