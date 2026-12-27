-- ============================================================================
-- Stage 1: raw layer
-- Every column is TEXT on purpose. The raw layer keeps source data exactly as it
-- arrived, so a badly typed date or a blank field never stops a load. Types,
-- keys and cleaning rules are applied in the next layer (stg).
-- Safe to re-run: it drops and rebuilds the raw schema only.
-- ============================================================================
DROP SCHEMA IF EXISTS raw CASCADE;
CREATE SCHEMA raw;

-- Branches and their regions
CREATE TABLE raw.branches (
    branch_code  text,
    branch_name  text,
    state        text,
    region       text,
    _loaded_at   timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE raw.branches IS 'Branches and their regions';

-- Sales representatives
CREATE TABLE raw.sales_reps (
    rep_code     text,
    rep_name     text,
    branch_code  text,
    _loaded_at   timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE raw.sales_reps IS 'Sales representatives';

-- Customer master, including credit terms and limits
CREATE TABLE raw.customers (
    customer_code       text,
    customer_name       text,
    channel             text,
    state               text,
    branch_code         text,
    rep_code            text,
    payment_terms_days  text,
    credit_limit        text,
    trade_discount_pct  text,
    opened_date         text,
    _loaded_at          timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE raw.customers IS 'Customer master, including credit terms and limits';

-- Product master
CREATE TABLE raw.products (
    sku           text,
    product_name  text,
    brand         text,
    category      text,
    pack_size     text,
    vat_rate_pct  text,
    _loaded_at    timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE raw.products IS 'Product master';

-- Approved list price and unit cost by quarter
CREATE TABLE raw.price_history (
    sku             text,
    effective_from  text,
    list_price      text,
    unit_cost       text,
    _loaded_at      timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE raw.price_history IS 'Approved list price and unit cost by quarter';

-- Sales order headers
CREATE TABLE raw.sales_orders (
    order_no       text,
    order_date     text,
    customer_code  text,
    customer_po    text,
    order_status   text,
    _loaded_at     timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE raw.sales_orders IS 'Sales order headers';

-- Sales order lines
CREATE TABLE raw.sales_order_lines (
    order_no     text,
    line_no      text,
    sku          text,
    qty_ordered  text,
    _loaded_at   timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE raw.sales_order_lines IS 'Sales order lines';

-- Sales invoice headers
CREATE TABLE raw.invoices (
    invoice_no     text,
    order_no       text,
    customer_code  text,
    rep_code       text,
    invoice_date   text,
    delivery_date  text,
    due_date       text,
    net_amount     text,
    vat_amount     text,
    total_amount   text,
    _loaded_at     timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE raw.invoices IS 'Sales invoice headers';

-- Sales invoice lines
CREATE TABLE raw.invoice_lines (
    invoice_no    text,
    line_no       text,
    sku           text,
    qty_invoiced  text,
    unit_price    text,
    discount_pct  text,
    unit_cost     text,
    net_amount    text,
    vat_amount    text,
    _loaded_at    timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE raw.invoice_lines IS 'Sales invoice lines';

-- Credit notes, one product line each
CREATE TABLE raw.credit_notes (
    credit_note_no    text,
    credit_note_date  text,
    invoice_no        text,
    customer_code     text,
    sku               text,
    qty_credited      text,
    reason            text,
    net_amount        text,
    vat_amount        text,
    total_amount      text,
    _loaded_at        timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE raw.credit_notes IS 'Credit notes, one product line each';

-- Cash received from customers
CREATE TABLE raw.receipts (
    receipt_no      text,
    receipt_date    text,
    customer_code   text,
    payment_method  text,
    bank_reference  text,
    amount          text,
    _loaded_at      timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE raw.receipts IS 'Cash received from customers';

-- How each receipt was matched to invoices
CREATE TABLE raw.receipt_allocations (
    receipt_no      text,
    invoice_no      text,
    allocated_date  text,
    amount          text,
    _loaded_at      timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE raw.receipt_allocations IS 'How each receipt was matched to invoices';

-- Bad debts written off
CREATE TABLE raw.write_offs (
    write_off_no    text,
    write_off_date  text,
    invoice_no      text,
    customer_code   text,
    amount          text,
    _loaded_at      timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE raw.write_offs IS 'Bad debts written off';

-- Customer disputes raised on invoices
CREATE TABLE raw.disputes (
    dispute_no       text,
    invoice_no       text,
    opened_date      text,
    closed_date      text,
    reason           text,
    disputed_amount  text,
    status           text,
    _loaded_at       timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE raw.disputes IS 'Customer disputes raised on invoices';

-- General ledger journals (account 1200 = AR control)
CREATE TABLE raw.gl_postings (
    entry_no      text,
    posting_date  text,
    account_code  text,
    source        text,
    document_ref  text,
    description   text,
    debit         text,
    credit        text,
    _loaded_at    timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE raw.gl_postings IS 'General ledger journals (account 1200 = AR control)';

-- Monthly net sales targets by branch and category
CREATE TABLE raw.sales_targets (
    target_month      text,
    branch_code       text,
    category          text,
    target_net_sales  text,
    _loaded_at        timestamptz NOT NULL DEFAULT now()
);
COMMENT ON TABLE raw.sales_targets IS 'Monthly net sales targets by branch and category';
