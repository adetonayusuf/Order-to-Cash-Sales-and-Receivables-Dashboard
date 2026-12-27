# Data model

## How the data flows

```mermaid
flowchart LR
    A[CSV extracts] --> B[raw<br/>text, exactly as received]
    B --> C[stg<br/>typed, cleaned, de-duplicated]
    C --> D[mart<br/>star schema]
    D --> E[Power BI]
    C --> F[ctl<br/>exceptions and AR to GL reconciliation]
    F --> E
```

| Layer | Purpose | Stage |
|---|---|---|
| `raw` | Unchanged source data, all text | 1 |
| `stg` | Correct types, keys, standard names. Suspect records are flagged, never silently deleted | 2 |
| `mart` | Star schema for analysis and Power BI | 2 |
| `ctl` | AR to GL reconciliation, exceptions, expected credit loss, journals | 3 |

## Source tables

```mermaid
erDiagram
    branches ||--o{ customers : serves
    branches ||--o{ sales_reps : employs
    customers ||--o{ sales_orders : places
    sales_orders ||--|{ sales_order_lines : contains
    sales_orders ||--o{ invoices : "billed on"
    invoices ||--|{ invoice_lines : contains
    products ||--o{ invoice_lines : "sold on"
    products ||--|{ price_history : "priced by"
    invoices ||--o{ credit_notes : "reduced by"
    invoices ||--o{ receipt_allocations : "settled by"
    receipts ||--o{ receipt_allocations : "split into"
    invoices ||--o{ write_offs : "written off by"
    invoices ||--o{ disputes : "queried in"
```

`gl_postings` links to documents through `document_ref`. `sales_targets` links on month, branch and category.

## Star schema

| Table | One row per | Main measures |
|---|---|---|
| `fact_sales` | Invoice line | Quantity, gross sales, discount, net sales, VAT, cost, gross profit |
| `fact_credit_notes` | Credit note | Quantity, net credit |
| `fact_ar_transactions` | AR movement (invoice, credit note, receipt, write-off) | Signed amount |
| `fact_ar_snapshot` | Open item at each month end | Balance, days overdue, ageing bucket |
| `fact_targets` | Month, branch, category | Target net sales |

Dimensions: `dim_date`, `dim_customer`, `dim_product`, `dim_branch`, `dim_sales_rep`.

`fact_ar_snapshot` is a balance, so never add it up across month ends. Use one month end at a time.

## How data problems are handled

| Problem | Treatment |
|---|---|
| Duplicate invoices and receipts | Kept and marked `is_duplicate`, because they are in the books |
| Duplicate customer accounts | Kept, linked through `master_customer_code` |
| State spelling, mixed date formats | Standardised, with a flag showing it was changed |
| Payment terms missing | Filled with the terms used on the customer's invoices, and flagged |
| Sales rep missing | Filled with the customer's own rep, and flagged |
| Header differs from lines | Flagged. Sales reports use the lines, AR uses the header |
| Price, quantity, VAT and cut-off errors | Flagged on the invoice or line |

## Accounting controls (`ctl`)

| Object | What it answers |
|---|---|
| `v_ar_gl_reconciliation`, `ar_gl_differences` | Why the AR subledger and GL differ, document by document |
| `v_exceptions` | What each type of error is worth and what to do about it |
| `ecl_loss_rates`, `v_ecl_provision` | IFRS 9 expected credit loss |
| `proposed_journals`, `v_corrected_ar` | The correcting entries, and proof that both ledgers then agree |
| `assumptions` | Every judgement used, in one place |

### Expected credit loss: method and judgements

- **Approach:** IFRS 9 simplified approach for trade receivables, using a provision matrix.
- **Loss rate:** of the balance still owed when invoices entered each ageing bucket, the share later written off. Based on invoices due July 2023 to December 2025.
- **Forward-looking uplift:** past loss rates x 1.10. This is an illustrative judgement, not a forecast.
- **Over 360 days:** provided in full.
- **Individually assessed:** customers with debt over 90 days overdue and nothing received for 120 days are provided in full.
- **Left out:** duplicate invoices (errors, not credit losses) and unallocated cash (not netted off, which is prudent).
- **Opening allowance:** nil in the GL, so the whole allowance goes to profit or loss in this journal.

## Rules used throughout

- **Financial year:** October to September. FY2026 is October 2025 to September 2026.
- **Run-in period:** July to September 2023 gives FY2024 a real opening AR balance. Leave it out of year-on-year growth.
- **Net sales:** invoiced value after trade discount and before VAT. `fact_sales` is before credit notes; subtract `fact_credit_notes` for sales after returns.
- **AR balance:** includes VAT. Invoices less credit notes, receipts and write-offs. Unallocated cash reduces it.
- **Days overdue:** counted from the due date, not the invoice date.
- **VAT:** 7.5% on most products and nil on Staples. A modelling assumption, not tax advice.
- **Withholding tax:** not modelled.
