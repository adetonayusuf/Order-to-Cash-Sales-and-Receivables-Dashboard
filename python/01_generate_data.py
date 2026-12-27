"""
Stage 1 - Generate the order-to-cash dataset.

Palmgate Consumer Goods Ltd is a FICTIONAL Nigerian distributor. Every company,
person, brand and transaction below is invented by this script.

Period   : 1 Jul 2023 to 30 Sep 2026 (financial year = October to September)
           Jul-Sep 2023 is a run-in so that FY2024 opens with a real AR balance.
Output   : data/raw/*.csv                   (the source-system extracts)
           data/answer_key/*.csv            (what was planted, for checking your SQL)

Run      : python python/01_generate_data.py
The seed is fixed, so with the pinned requirements every run gives the same data.
Money is calculated in whole kobo (integers) to avoid rounding drift.
"""
from pathlib import Path

import numpy as np
import pandas as pd

SEED = 20260930
START = pd.Timestamp("2023-07-01")
AS_OF = pd.Timestamp("2026-09-30")
TARGET_ORDERS = 52_500
N_CUSTOMERS = 420

ROOT = Path(__file__).resolve().parents[1]
RAW = ROOT / "data" / "raw"
KEY = ROOT / "data" / "answer_key"
rng = np.random.default_rng(SEED)
planted = []                       # one row per deliberate error


def plant(error_type, table, record_id, detail, amount_kobo=0):
    planted.append((error_type, table, record_id, detail, amount_kobo / 100))


def day(n):
    """Day number (days since START) to timestamp."""
    return START + pd.to_timedelta(n, unit="D")


def naira(kobo):
    return (pd.Series(kobo) / 100).map("{:.2f}".format).values


def pick(frame_index, n):
    return rng.choice(np.asarray(frame_index), size=n, replace=False)


AS_OF_DAY = (AS_OF - START).days

# --------------------------------------------------------------------------
# 1. Master data
# --------------------------------------------------------------------------
branches = pd.DataFrame([
    ("BR01", "Lagos Mainland", "Lagos", "South West", 0.24),
    ("BR02", "Lagos Island", "Lagos", "South West", 0.17),
    ("BR03", "Ibadan", "Oyo", "South West", 0.12),
    ("BR04", "Abuja", "FCT", "North Central", 0.14),
    ("BR05", "Kano", "Kano", "North West", 0.13),
    ("BR06", "Port Harcourt", "Rivers", "South South", 0.10),
    ("BR07", "Onitsha", "Anambra", "South East", 0.10),
], columns=["branch_code", "branch_name", "state", "region", "weight"])

first = ["Adaeze", "Bola", "Chidi", "Damilola", "Emeka", "Fatima", "Gbenga", "Halima", "Ibrahim",
         "Joy", "Kunle", "Lami", "Musa", "Ngozi", "Obinna", "Patience", "Rasheed", "Sade",
         "Tunde", "Uche", "Victor", "Yetunde", "Zainab", "Kelechi", "Amina", "Segun", "Ifeoma", "Bashir"]
last = ["Adeyemi", "Balogun", "Chukwu", "Danjuma", "Eze", "Folarin", "Garba", "Hassan", "Igwe",
        "Johnson", "Kalu", "Lawal", "Mohammed", "Nwosu", "Okafor", "Peters", "Raji", "Sule",
        "Taiwo", "Udo", "Williams", "Yakubu", "Abiola", "Okon", "Bello", "Ojo", "Nnamdi", "Usman"]
last = list(rng.permutation(last))
reps = pd.DataFrame({
    "rep_code": [f"SR{i + 1:03d}" for i in range(28)],
    "rep_name": [f"{a} {b}" for a, b in zip(first, last)],
    "branch_code": np.repeat(branches.branch_code.values, 4),
})

# category: (vat permille, base margin, discount sensitivity, items(name, pack, base cost in naira, popularity))
catalogue = {
    "Staples": (0, 0.105, [("Doravita Parboiled Rice", "25kg bag", 24500, 9), ("Doravita Wheat Flour", "10kg bag", 9800, 6),
                ("Doravita Semolina", "10 x 1kg", 9200, 6), ("Doravita Iodised Salt", "20 x 500g", 3900, 4),
                ("Kemsolo Vegetable Oil", "4 x 3L", 17800, 7), ("Kemsolo Palm Oil", "4 x 3L", 14600, 4)]),
    "Noodles & Pasta": (75, 0.135, [("Wurapak Chicken Noodles", "40 x 70g", 7400, 12), ("Wurapak Onion Noodles", "40 x 70g", 7400, 9),
                ("Wurapak Family Noodles", "24 x 120g", 8100, 6), ("Wurapak Spaghetti", "20 x 500g", 12100, 8),
                ("Wurapak Macaroni", "20 x 500g", 11800, 4)]),
    "Beverages": (75, 0.165, [("Zenfola Cola", "24 x 50cl", 5200, 9), ("Zenfola Orange", "24 x 50cl", 5200, 7),
                ("Zenfola Malt", "24 x 33cl", 8300, 8), ("Zenfola Table Water", "12 x 75cl", 1500, 8),
                ("Zenfola Energy", "24 x 25cl", 9400, 5), ("Obirex Cocoa Drink", "12 x 450g", 26500, 5),
                ("Obirex Black Tea", "24 x 50 bags", 14300, 3)]),
    "Dairy": (75, 0.145, [("Tulmara Evaporated Milk", "24 x 160g", 13600, 8), ("Tulmara Powdered Milk", "12 x 400g", 31500, 6),
                ("Tulmara Milk Sachet", "210 x 14g", 18200, 9), ("Tulmara Yoghurt Drink", "12 x 1L", 11900, 4)]),
    "Seasoning": (75, 0.19, [("Nakwisi Seasoning Cubes", "24 x 400g", 19800, 9), ("Nakwisi Chicken Powder", "10 x 500g", 12400, 5),
                ("Nakwisi Tomato Paste", "50 x 70g", 8900, 10), ("Nakwisi Curry & Thyme", "144 x 5g", 6700, 4)]),
    "Biscuits & Snacks": (75, 0.205, [("Pakaluna Cream Biscuit", "48 x 45g", 4300, 8), ("Pakaluna Digestive", "24 x 200g", 9100, 4),
                ("Pakaluna Cabin Biscuit", "60 x 35g", 4600, 6), ("Pakaluna Plantain Chips", "40 x 40g", 6900, 4),
                ("Pakaluna Candy Mix", "24 x 300g", 7800, 3)]),
    "Home Care": (75, 0.18, [("Brelosan Detergent", "12 x 900g", 11200, 9), ("Brelosan Bar Soap", "24 x 250g", 8700, 7),
                ("Brelosan Dishwash", "12 x 750ml", 9600, 5), ("Brelosan Bleach", "12 x 1L", 6100, 4),
                ("Brelosan Insecticide", "12 x 300ml", 15100, 3)]),
    "Personal Care": (75, 0.225, [("Mirovelle Bath Soap", "72 x 110g", 15400, 6), ("Mirovelle Toothpaste", "72 x 120g", 25800, 6),
                ("Mirovelle Body Lotion", "12 x 400ml", 16700, 4), ("Mirovelle Petroleum Jelly", "24 x 225g", 12900, 3)]),
}
rows = []
for cat, (vat, margin, items) in catalogue.items():
    for name, pack, cost, pop in items:
        rows.append((f"SKU{len(rows) + 1:03d}", name, name.split()[0], cat, pack, vat, margin, cost, pop))
products = pd.DataFrame(rows, columns=["sku", "product_name", "brand", "category", "pack_size",
                                       "vat_permille", "margin", "base_cost", "pop"])
P = len(products)

# Quarterly cost inflation from Jul 2023. Selling prices follow with a lag, which squeezes margin.
cost_step = np.array([0, .07, .10, .09, .06, .05, .04, .03, .02, .02, .015, .01, .01])
prev_step = np.concatenate([[0], cost_step[:-1]])
price_step = 0.6 * cost_step + 0.4 * prev_step
Q = len(cost_step)
quarter_start = pd.date_range(START, periods=Q, freq="QS")
noise = rng.normal(1, 0.006, (Q, P))
unit_cost = np.rint(products.base_cost.values * np.cumprod(1 + cost_step)[:, None] * noise / 10).astype(int) * 10
base_price = products.base_cost.values / (1 - products.margin.values)
list_price = np.rint(base_price * np.cumprod(1 + price_step)[:, None] / 50).astype(int) * 50
price_history = pd.DataFrame({
    "sku": np.tile(products.sku.values, Q),
    "effective_from": np.repeat(quarter_start.strftime("%Y-%m-%d"), P),
    "list_price": list_price.ravel(),
    "unit_cost": unit_cost.ravel(),
})

# channel: (share, terms, terms prob, max discount permille, order-size factor, basket size, behaviour prob)
# behaviour = prompt / normal / slow / very slow
channels = {
    "Key Distributor": (.09, [30, 45], [.7, .3], 80, 3.2, 8.5, [.35, .45, .15, .05]),
    "Wholesaler": (.33, [14, 30], [.5, .5], 50, 1.5, 5.8, [.25, .45, .22, .08]),
    "Supermarket": (.20, [30, 45, 60], [.4, .4, .2], 40, 1.0, 6.8, [.20, .45, .25, .10]),
    "Retailer": (.28, [7, 14], [.4, .6], 20, 0.45, 4.2, [.30, .40, .20, .10]),
    "Institution": (.10, [30, 60], [.4, .6], 30, 0.9, 4.6, [.10, .35, .35, .20]),
}
ch_names = list(channels)
name_a = ["Harmattan", "Silverleaf", "Oakmere", "Greenfold", "Rivergate", "Sunfield", "Bluecrest", "Ironwood",
          "Goldmarsh", "Clearbrook", "Palmridge", "Eastmoor", "Northgate", "Stonebay", "Fairwell", "Highmark",
          "Amberton", "Redcliff", "Springvale", "Lakemont", "Whitmore", "Crestline", "Meadowlark", "Broadway",
          "Kingsmoor", "Unityfield", "Cedarpoint", "Morningstar", "Sandgrove", "Westbridge"]
name_b = {"Key Distributor": ["Distribution", "Trading", "Global Supplies"],
          "Wholesaler": ["Wholesale", "Merchants", "Ventures", "Enterprises"],
          "Supermarket": ["Supermarket", "Superstores", "Mart"],
          "Retailer": ["Stores", "Provisions", "Mini Mart", "Corner Shop"],
          "Institution": ["Schools", "Catering", "Hotels", "Hospital"]}
places = {"BR01": ["Ikeja", "Yaba", "Oshodi", "Agege"], "BR02": ["Lekki", "Ajah", "Epe", "Marina"],
          "BR03": ["Bodija", "Challenge", "Ogbomoso", "Oyo"], "BR04": ["Wuse", "Garki", "Gwagwalada", "Kubwa"],
          "BR05": ["Sabon Gari", "Nasarawa", "Fagge", "Bichi"], "BR06": ["Trans Amadi", "Rumuola", "Oyigbo", "Eleme"],
          "BR07": ["Main Market", "Awka", "Nnewi", "Fegge"]}

ch = rng.choice(ch_names, N_CUSTOMERS, p=[channels[c][0] for c in ch_names])
br = rng.choice(branches.branch_code, N_CUSTOMERS, p=branches.weight / branches.weight.sum())
names, used = [], set()
for c, b in zip(ch, br):
    while True:
        nm = f"{rng.choice(name_a)} {rng.choice(name_b[c])} {rng.choice(places[b])}"
        if nm not in used:
            used.add(nm)
            names.append(nm + (" Ltd" if c != "Retailer" else ""))
            break
# 70% of customers exist at go-live, the rest join over the period; some later stop buying
join = np.where(rng.random(N_CUSTOMERS) < .70, 0, rng.integers(30, AS_OF_DAY - 120, N_CUSTOMERS))
leave = np.where(rng.random(N_CUSTOMERS) < .10, join + rng.integers(200, 900, N_CUSTOMERS), 99_999)
behaviour = np.array([rng.choice(4, p=channels[c][6]) for c in ch])
cust = pd.DataFrame({
    "customer_code": [f"C{i + 1:04d}" for i in range(N_CUSTOMERS)], "customer_name": names, "channel": ch,
    "branch_code": br, "join": join, "leave": leave, "behaviour": behaviour,
    "terms": [rng.choice(channels[c][1], p=channels[c][2]) for c in ch],
    "disc": [int(rng.integers(0, channels[c][3] // 5 + 1)) * 5 for c in ch],
    "size": [channels[c][4] for c in ch] * rng.lognormal(0, .45, N_CUSTOMERS),
    "basket": [channels[c][5] for c in ch], "freq": rng.lognormal(0, .55, N_CUSTOMERS),
})
cust["rep_code"] = [rng.choice(reps.rep_code[reps.branch_code == b]) for b in br]
# 14 customers get into difficulty: they stop paying, then stop being supplied
cust["default_day"] = 99_999
eligible = cust.index[(cust.leave == 99_999) & (cust["join"] == 0) & (cust.channel != "Key Distributor")]
bad = pick(eligible, 14)
cust.loc[bad, "default_day"] = rng.integers(200, AS_OF_DAY - 100, 14)
cust.loc[bad, "leave"] = cust.loc[bad, "default_day"] + rng.integers(25, 60, 14)

# PLANTED: the same customer set up twice under a second code
dup_src = pick(cust.index[(cust.default_day == 99_999) & (cust.leave == 99_999) & (cust["join"] == 0)
                          & (cust.channel != "Retailer")], 8)
dup = cust.loc[dup_src].copy()
dup["customer_code"] = [f"C{N_CUSTOMERS + i + 1:04d}" for i in range(8)]
dup["customer_name"] = [n.replace(" Ltd", " Limited").upper() for n in dup.customer_name]
dup["join"] = rng.integers(200, 700, 8)
dup["freq"] *= .35
for a, b in zip(cust.loc[dup_src, "customer_code"], dup["customer_code"]):
    plant("duplicate_customer", "customers", b, f"Same customer as {a}")
cust = pd.concat([cust, dup], ignore_index=True)
C = len(cust)

# --------------------------------------------------------------------------
# 2. Orders and order lines
# --------------------------------------------------------------------------
months = pd.date_range(START, AS_OF, freq="MS")
season = {1: .86, 2: .90, 3: 1.0, 4: 1.02, 5: .96, 6: .94, 7: .93, 8: .95, 9: 1.0, 10: 1.05, 11: 1.17, 12: 1.32}
M_season = np.array([season[m.month] for m in months])
M_growth = 1.008 ** np.arange(len(months))
m_first = np.array([(m - START).days for m in months])
m_len = np.array([m.days_in_month for m in months])
active = (cust["join"].values[:, None] < m_first + m_len) & (cust["leave"].values[:, None] > m_first)
rate = cust.freq.values[:, None] * M_season * M_growth * active
counts = rng.poisson(rate * TARGET_ORDERS / rate.sum())
ci, mi = np.nonzero(counts)
rep_n = counts[ci, mi]
o_c, o_m = np.repeat(ci, rep_n), np.repeat(mi, rep_n)
o_day = m_first[o_m] + (rng.random(len(o_m)) * m_len[o_m]).astype(int)
sunday = day(o_day).dayofweek == 6
o_day = np.where(sunday, np.where(o_day == m_first[o_m], o_day + 1, o_day - 1), o_day)
keep = (o_day >= cust["join"].values[o_c]) & (o_day <= cust["leave"].values[o_c])
orders = pd.DataFrame({"c": o_c[keep], "day": o_day[keep]}).sort_values(["day", "c"], kind="stable", ignore_index=True)
N = len(orders)
orders["order_no"] = [f"SO{i + 1:06d}" for i in range(N)]
orders["customer_po"] = [f"PO-{x}" for x in rng.permutation(np.arange(100_000, 100_000 + N))]
orders["status"] = np.where(rng.random(N) < .03, "Cancelled", "Invoiced")
orders.loc[(orders.day > AS_OF_DAY - 4) & (rng.random(N) < .5) & (orders.status == "Invoiced"), "status"] = "Open"

n_lines = np.clip(1 + rng.poisson(cust.basket.values[orders.c] - 1), 1, 16)
o_ix = np.repeat(np.arange(N), n_lines)
gumbel = rng.gumbel(size=(N, P)) + np.log(products["pop"].values)          # weighted choice, no repeats
rank = np.argsort(-gumbel, axis=1)
line_pos = np.concatenate([np.arange(k) for k in n_lines])
lines = pd.DataFrame({"o": o_ix, "line_no": line_pos + 1, "p": rank[o_ix, line_pos]})
qty = 17 * cust["size"].values[orders.c.values[o_ix]] * rng.lognormal(0, .6, len(lines)) \
      * np.sqrt(12_000 / products.base_cost.values[lines.p])
lines["qty_ordered"] = np.clip(np.rint(qty), 1, None).astype(int)

# --------------------------------------------------------------------------
# 3. Invoices and invoice lines (one invoice per order, some short deliveries)
# --------------------------------------------------------------------------
inv = orders[orders.status == "Invoiced"].copy()
inv["o"] = inv.index
inv["day"] = np.minimum(inv.day + rng.choice([0, 1, 2, 3], len(inv), p=[.35, .40, .18, .07]), AS_OF_DAY)
inv = inv.sort_values(["day", "o"], kind="stable", ignore_index=True)
inv["invoice_no"] = [f"INV{i + 1:06d}" for i in range(len(inv))]
inv["delivery_day"] = inv.day
inv["terms"] = cust.terms.values[inv.c]
inv["due_day"] = inv.day + inv.terms

il = lines.merge(pd.DataFrame({"o": inv.o, "i": inv.index}), on="o").sort_values(["i", "line_no"], ignore_index=True)
short = rng.random(len(il)) < .05
il["qty"] = np.where(short, np.maximum((il.qty_ordered * rng.uniform(.5, .95, len(il))).astype(int), 1), il.qty_ordered)
q_ix = np.searchsorted(quarter_start.values, day(inv.day.values[il.i]).values, side="right") - 1
il["price"] = list_price[q_ix, il.p]
il["cost"] = unit_cost[q_ix, il.p]
il["disc"] = cust.disc.values[inv.c.values[il.i]]
il["vat_pm"] = products.vat_permille.values[il.p]

inv_no = inv.invoice_no.values
# PLANTED: price differs from the approved list
ix = pick(il.index, 380)
factor = rng.choice([.80, .85, .90, 1.10], 380)
old = il.loc[ix, "price"].values
il.loc[ix, "price"] = np.rint(old * factor / 10).astype(int) * 10
for k, o in zip(ix, old):
    r = il.loc[k]
    plant("price_not_on_list", "invoice_lines", f"{inv_no[r.i]}-{r.line_no}",
          f"List {o}, invoiced {r.price}", int((r.price - o) * r.qty * (1000 - r.disc) // 10))
# PLANTED: billed more than ordered
ix2 = pick(il.index.difference(ix)[~short[il.index.difference(ix)]], 150)
extra = np.maximum((il.loc[ix2, "qty"].values * .25).astype(int), 1)
il.loc[ix2, "qty"] += extra
for k, e in zip(ix2, extra):
    r = il.loc[k]
    plant("billed_more_than_ordered", "invoice_lines", f"{inv_no[r.i]}-{r.line_no}",
          f"Ordered {r.qty_ordered}, invoiced {r.qty}", int(e * r.price * (1000 - r.disc) // 10))
# PLANTED: VAT left off a taxable product
taxable = il.index[(il.vat_pm > 0)].difference(ix).difference(ix2)
ix3 = pick(taxable, 120)
il["net"] = il.price * il.qty * (1000 - il.disc) // 10                      # kobo
il["vat"] = (il.net * il.vat_pm + 500) // 1000
for k in ix3:
    plant("vat_missing", "invoice_lines", f"{inv_no[il.at[k, 'i']]}-{il.at[k, 'line_no']}",
          "Taxable product billed with no VAT", int(il.at[k, "vat"]))
il.loc[ix3, "vat"] = 0

g = il.groupby("i")
inv["net"], inv["vat"] = g.net.sum(), g.vat.sum()
# PLANTED: header does not equal the sum of its lines
hx = pick(inv.index, 25)
delta = rng.choice([-1, 1], 25) * rng.integers(5, 60, 25) * 100_000
delta = np.where(inv.loc[hx, "net"].values + delta <= inv.loc[hx, "net"].values * .5, -delta, delta)
inv.loc[hx, "net"] += delta
for k, d in zip(hx, delta):
    plant("header_not_equal_lines", "invoices", inv_no[k], "Header net differs from line total", int(d))
inv["total"] = inv.net + inv.vat
# PLANTED: invoiced before month end, delivered after it (cut-off)
inv_date = day(inv.day)
near_end = inv.index[(inv_date.dt.days_in_month - inv_date.dt.day <= 2) & (inv.day < AS_OF_DAY - 10)].difference(hx)
cx = pick(near_end, 60)
inv.loc[cx, "delivery_day"] = inv.loc[cx, "day"] + rng.integers(4, 9, 60)
for k in cx:
    plant("cutoff_error", "invoices", inv_no[k], f"Delivered {day(inv.at[k, 'delivery_day']):%Y-%m-%d}", int(inv.at[k, "net"]))
# Genuine 30 Sep deliveries need no change; rep missing on some invoices is a data quality issue
rx = pick(inv.index, 40)
inv["rep_code"] = cust.rep_code.values[inv.c]
inv.loc[rx, "rep_code"] = ""
for k in rx:
    plant("missing_sales_rep", "invoices", inv_no[k], "Sales rep left blank")

# --------------------------------------------------------------------------
# 4. Credit notes (one product line each)
# --------------------------------------------------------------------------
cn_i = np.sort(pick(inv.index.difference(hx), int(len(inv) * .035)))
first_line = g.head(1).index.values
size = g.size().values
cl = first_line[cn_i] + (rng.random(len(cn_i)) * size[cn_i]).astype(int)
cn = pd.DataFrame({"i": cn_i, "line": cl})
cn["day"] = inv.day.values[cn_i] + rng.integers(2, 21, len(cn))
cn["qty"] = np.maximum((il.qty.values[cl] * rng.uniform(.1, 1, len(cn))).astype(int), 1)
cn["net"] = il.net.values[cl] * cn.qty // il.qty.values[cl]
cn["vat"] = il.vat.values[cl] * cn.qty // il.qty.values[cl]
cn["total"] = cn.net + cn.vat
cn["reason"] = rng.choice(["Damaged goods", "Short delivery", "Expired or near expiry", "Pricing correction"],
                          len(cn), p=[.42, .25, .20, .13])
cn = cn[cn.day <= AS_OF_DAY].sort_values(["day", "i"], kind="stable", ignore_index=True)
cn["credit_note_no"] = [f"CN{i + 1:05d}" for i in range(len(cn))]
inv["credited"] = cn.groupby("i").total.sum().reindex(inv.index, fill_value=0)
inv["cn_day"] = cn.groupby("i").day.max().reindex(inv.index, fill_value=-1)

# --------------------------------------------------------------------------
# 5. Payments, receipts and allocations
# --------------------------------------------------------------------------
b = cust.behaviour.values[inv.c]
late = np.array([-2, 6, 21, 44])[b] + rng.normal(0, 1, len(inv)) * np.array([3, 6, 12, 20])[b]
# Two real stories for the analysis to find
kano_late = (cust.branch_code.values[inv.c] == "BR05") & (inv.day.values > (pd.Timestamp("2026-01-01") - START).days)
late = np.where(kano_late, late + 24, late)
tight = (inv_date >= "2024-02-01") & (inv_date < "2024-08-01")
late = np.where(tight, late + 7, late)
pay = np.maximum(inv.due_day + np.rint(late), np.maximum(inv.day + 1, inv.cn_day + 1)).astype(int)
due_amt = inv.total - inv.credited
unpaid = pay >= cust.default_day.values[inv.c]
u = rng.random(len(inv))
part, shortpay = (u < .09) & ~unpaid, (u >= .09) & (u < .115) & ~unpaid
first_amt = due_amt.copy()
first_amt[part] = (due_amt[part] * rng.uniform(.4, .7, part.sum())).astype("int64")
first_amt[shortpay] = (due_amt[shortpay] * rng.uniform(.90, .98, shortpay.sum())).astype("int64")
resolved = shortpay & (rng.random(len(inv)) < .7)
second = part | resolved
second_day = pay + np.where(part, rng.integers(10, 35, len(inv)), rng.integers(25, 80, len(inv)))
second &= second_day < cust.default_day.values[inv.c]
pays = pd.concat([
    pd.DataFrame({"i": inv.index[~unpaid], "day": pay[~unpaid], "amt": first_amt[~unpaid]}),
    pd.DataFrame({"i": inv.index[second], "day": second_day[second], "amt": (due_amt - first_amt)[second]}),
], ignore_index=True)
pays = pays[pays.amt > 0]
# Each customer pays on a fixed weekday, so several invoices settle in one receipt
weekday = rng.integers(0, 5, C)
pays["c"] = inv.c.values[pays.i]
pays["day"] += (weekday[pays.c] - day(pays.day.values).dayofweek) % 7
pays = pays[pays.day <= AS_OF_DAY]
rec = pays.groupby(["day", "c"], as_index=False).amt.sum().rename(columns={"amt": "allocated"})
rec["receipt_no"] = [f"RC{i + 1:06d}" for i in range(len(rec))]
rec["amount"] = rec.allocated
extra_ix = pick(rec.index, int(len(rec) * .008))                            # paid on account, not allocated
rec.loc[extra_ix, "amount"] += rng.integers(1, 9, len(extra_ix)) * 5_000_000
rec["bank_ref"] = [f"TRF{x}" for x in rng.permutation(np.arange(40_000_000, 40_000_000 + len(rec) * 37, 37))]
rec["method"] = rng.choice(["Bank transfer", "Cheque", "POS"], len(rec), p=[.82, .11, .07])
alloc = pays.merge(rec[["day", "c", "receipt_no"]], on=["day", "c"])[["receipt_no", "i", "amt", "day", "c"]]

# PLANTED: cash allocated to another customer's invoice
paid = alloc.groupby("i").amt.sum().reindex(inv.index, fill_value=0)
bal = inv.total - inv.credited - paid
open_ix = bal.index[(bal > 0) & (inv.day < AS_OF_DAY - 40)]
done = set()
for k in rng.permutation(alloc.index[alloc.day > AS_OF_DAY - 60]):
    if len(done) == 15:
        break
    a = alloc.loc[k]
    fits = [j for j in open_ix if bal[j] >= a.amt and inv.c[j] != a.c and j not in done and inv.day[j] < a.day]
    if not fits:
        continue
    j = fits[int(rng.integers(len(fits)))]
    alloc.at[k, "i"] = j
    done.add(j)
    plant("cash_on_wrong_customer", "receipt_allocations", a.receipt_no,
          f"Paid {inv_no[a.i]} but allocated to {inv_no[j]}", int(a.amt))

# PLANTED: the same bank receipt entered twice
dr = pick(rec.index[rec.day < AS_OF_DAY - 5], 30)
dup_rec = rec.loc[dr].copy()
dup_rec["allocated"] = 0
dup_rec["receipt_no"] = [f"RC{len(rec) + i + 1:06d}" for i in range(30)]
for a, x in zip(rec.loc[dr, "receipt_no"], dup_rec.itertuples()):
    plant("duplicate_receipt", "receipts", x.receipt_no, f"Same bank reference as {a}", int(x.amount))
rec = pd.concat([rec, dup_rec], ignore_index=True)

# PLANTED: the same order invoiced twice
di = pick(inv.index[(inv.day < AS_OF_DAY - 5) & (inv.credited == 0)].difference(hx).difference(cx).difference(rx)
          .difference(il.loc[ix.tolist() + ix2.tolist() + ix3.tolist(), "i"]), 45)
dup_inv = inv.loc[di].copy()
moved = dup_inv["day"] + rng.integers(0, 5, 45)
same_quarter = day(moved).dt.to_period("Q") == day(dup_inv["day"]).dt.to_period("Q")
dup_inv["day"] = np.where(same_quarter, moved, dup_inv["day"])            # keeps the original price valid
dup_inv["delivery_day"] = dup_inv["day"]
dup_inv["due_day"] = dup_inv["day"] + dup_inv.terms
dup_inv["invoice_no"] = [f"INV{len(inv) + i + 1:06d}" for i in range(45)]
dup_inv.index = range(len(inv), len(inv) + 45)
for src, x in zip(di, dup_inv.itertuples()):
    plant("duplicate_invoice", "invoices", x.invoice_no, f"Order already billed on {inv_no[src]}", int(x.total))
dl = pd.concat([il[il.i == s].assign(i=n) for s, n in zip(di, dup_inv.index)])
inv = pd.concat([inv, dup_inv])
il = pd.concat([il, dl], ignore_index=True)
inv_no = inv.invoice_no.values

# --------------------------------------------------------------------------
# 6. Bad debt write-offs (each 30 September) and disputes
# --------------------------------------------------------------------------
paid = alloc.groupby("i").amt.sum().reindex(inv.index, fill_value=0)
bal = inv.total - inv.credited - paid
wo = []
for year_end in ("2024-09-30", "2025-09-30", "2026-09-30"):
    ye = (pd.Timestamp(year_end) - START).days
    done_wo = {w[0] for w in wo}
    hit = inv.index[(cust.default_day.values[inv.c] < ye) & (inv.due_day < ye - 270) & (bal > 0)]
    # An invoice the cashier credited by mistake is left for the team to correct first
    wo += [(i, ye, bal[i]) for i in hit if i not in done_wo and i not in done]
wo = pd.DataFrame(wo, columns=["i", "day", "amt"])
wo["write_off_no"] = [f"WO{i + 1:04d}" for i in range(len(wo))]

orig = np.arange(len(shortpay))
dis_i = np.sort(np.concatenate([orig[shortpay.values & (pay <= AS_OF_DAY)],
                                pick(orig[~shortpay.values & ~unpaid], 260)]))
dis = pd.DataFrame({"i": dis_i})
dis["day"] = inv.day.values[dis_i] + rng.integers(2, 15, len(dis))
dis = dis[dis.day <= AS_OF_DAY]
dis["reason"] = rng.choice(["Price difference", "Quantity short", "Damaged goods", "Not ordered", "Missing paperwork"],
                           len(dis), p=[.34, .27, .18, .08, .13])
dis["close"] = dis.day + rng.gamma(2.2, 11, len(dis)).astype(int) + 2
still_open = (shortpay & ~second).values[dis.i.values]
dis["is_open"] = still_open | (dis.close > AS_OF_DAY)
dis["amt"] = np.where(shortpay.values[dis.i], (due_amt - first_amt).values[dis.i],
                      (inv.total.values[dis.i] * .08).astype("int64"))
dis = dis.sort_values(["day", "i"], ignore_index=True)

# --------------------------------------------------------------------------
# 7. General ledger postings (balanced journals)
# --------------------------------------------------------------------------
AR, BANK, REV, VAT, BAD = "1200", "1010", "4000", "2210", "6500"
used_ix = set(di) | set(dup_inv.index) | set(hx)
late_sep = inv.index[(inv.day > AS_OF_DAY - 4)].difference(list(used_ix))
timing = pick(late_sep, 8)
missing = pick(inv.index[(inv.day > 300) & (inv.day < AS_OF_DAY - 10)].difference(list(used_ix)), 12)
cand = rec.index[(rec.day > 300) & (rec.allocated > 0) & ((rec.amount // 100_000_00) % 10 != (rec.amount // 1_000_000_00) % 10)
                 & (rec.amount > 1_000_000_00)]
swap = pick(cand, 10)

gl_inv = inv.drop(index=missing).copy()
gl_inv["post"] = gl_inv.day
gl_inv.loc[timing, "post"] = AS_OF_DAY + 1
for k in timing:
    plant("gl_posted_next_month", "gl_postings", inv_no[k], "September invoice posted to the GL on 1 October", int(inv.total[k]))
for k in missing:
    plant("gl_invoice_missing", "gl_postings", inv_no[k], "Invoice never reached the GL", int(inv.total[k]))
gl_amt = rec.amount.copy()
for k in swap:                                                               # swap two neighbouring digits
    a = int(rec.amount[k])
    d1, d2 = (a // 100_000_00) % 10, (a // 1_000_000_00) % 10
    gl_amt[k] = a + (d1 - d2) * 1_000_000_00 + (d2 - d1) * 100_000_00
    plant("gl_receipt_transposed", "gl_postings", rec.receipt_no[k], f"Receipt {a / 100:.2f} posted as {gl_amt[k] / 100:.2f}",
          int(a - gl_amt[k]))


def post(days, account, source, ref, dr=0, cr=0, text=""):
    return pd.DataFrame({"day": days, "account_code": account, "source": source, "document_ref": ref,
                         "dr": dr, "cr": cr, "description": text})


cn_no, cn_day = cn.credit_note_no.values, cn.day.values
manual = pd.DataFrame({"day": rng.integers(400, AS_OF_DAY - 5, 6), "ref": [f"MJ{i + 1:03d}" for i in range(6)],
                       "amt": rng.integers(3, 40, 6) * 10_000_000 * rng.choice([-1, 1], 6)})
for r in manual.itertuples():
    plant("gl_manual_journal", "gl_postings", r.ref, "Manual journal to AR control, nothing in the subledger", int(r.amt))
gl = pd.concat([
    post(gl_inv.post, AR, "Sales invoice", gl_inv.invoice_no, dr=gl_inv.total, text="Sales invoice"),
    post(gl_inv.post, REV, "Sales invoice", gl_inv.invoice_no, cr=gl_inv.net, text="Sales invoice"),
    post(gl_inv.post, VAT, "Sales invoice", gl_inv.invoice_no, cr=gl_inv.vat, text="Sales invoice"),
    post(cn_day, REV, "Credit note", cn_no, dr=cn.net.values, text="Credit note"),
    post(cn_day, VAT, "Credit note", cn_no, dr=cn.vat.values, text="Credit note"),
    post(cn_day, AR, "Credit note", cn_no, cr=cn.total.values, text="Credit note"),
    post(rec.day, BANK, "Receipt", rec.receipt_no, dr=gl_amt, text="Customer receipt"),
    post(rec.day, AR, "Receipt", rec.receipt_no, cr=gl_amt, text="Customer receipt"),
    post(wo.day, BAD, "Write-off", wo.write_off_no, dr=wo.amt, text="Bad debt write-off"),
    post(wo.day, AR, "Write-off", wo.write_off_no, cr=wo.amt, text="Bad debt write-off"),
    post(manual.day, AR, "Manual journal", manual.ref, dr=manual.amt.clip(lower=0), cr=(-manual.amt).clip(lower=0), text="AR control adjustment"),
    post(manual.day, BAD, "Manual journal", manual.ref, dr=(-manual.amt).clip(lower=0), cr=manual.amt.clip(lower=0), text="AR control adjustment"),
], ignore_index=True)
gl = gl[(gl.dr != 0) | (gl.cr != 0)].sort_values(["day", "document_ref", "account_code"], kind="stable", ignore_index=True)

# --------------------------------------------------------------------------
# 8. Credit limits and sales targets
# --------------------------------------------------------------------------
recent = inv[inv.day > AS_OF_DAY - 540]
monthly = recent.groupby("c").total.sum().reindex(range(C), fill_value=0) / 18
everyone = inv.groupby("c").total.sum().reindex(range(C), fill_value=0) / 39
monthly = np.where(monthly > 0, monthly, everyone)
wait = cust.terms + np.array([4, 10, 22, 40])[cust.behaviour]
limit = np.ceil(monthly * wait / 30 * rng.uniform(1.2, 2.6, C) / 50_000_000) * 500_000
cust["credit_limit"] = np.maximum(limit, 500_000).astype(int)

tl = il.assign(m=day(inv.day.reindex(il.i).values).to_period("M"), branch_code=cust.branch_code.values[inv.c.reindex(il.i).values],
               category=products.category.values[il.p])
act = tl.groupby(["branch_code", "category", "m"]).net.sum().reset_index()
act["fy"] = act.m.dt.year + (act.m.dt.month >= 10)
act = act[act.fy >= 2024]
act["w"] = act.m.dt.month.map(season) * 1.03 ** ((act.m.dt.month - 10) % 12)
fy_tot = act.groupby(["branch_code", "category", "fy"]).net.transform("sum")
w_tot = act.groupby(["branch_code", "category", "fy"]).w.transform("sum")
stretch = pd.Series(rng.uniform(.94, 1.13, 7), index=branches.branch_code)
act["target"] = np.rint(fy_tot * act.w / w_tot * act.branch_code.map(stretch) * rng.normal(1, .03, len(act)) / 1_000_000) * 10_000

# --------------------------------------------------------------------------
# 9. Messy text in the customer master, then write everything out
# --------------------------------------------------------------------------
state_of = branches.set_index("branch_code").state
cust["state"] = cust.branch_code.map(state_of)
sx = pick(cust.index, 60)
for k in sx:
    s = cust.at[k, "state"]
    cust.at[k, "state"] = rng.choice([v for v in (s.upper(), s.lower(), f"{s} State", f" {s} ") if v != s])
    plant("state_not_standard", "customers", cust.at[k, "customer_code"], f"State held as '{cust.at[k, 'state']}'")
cust["opened"] = [(START - pd.Timedelta(days=int(x))) if j == 0 else day(j)
                  for j, x in zip(cust["join"], rng.integers(30, 2000, C))]
cust["opened_text"] = cust.opened.dt.strftime("%Y-%m-%d")
fx = pick(cust.index, 35)
cust.loc[fx, "opened_text"] = cust.loc[fx, "opened"].dt.strftime("%d/%m/%Y")
for k in fx:
    plant("date_format_mixed", "customers", cust.at[k, "customer_code"], f"Opened date held as {cust.at[k, 'opened_text']}")
cust["terms_text"] = cust.terms.astype(str)
tx = pick(cust.index, 6)
cust.loc[tx, "terms_text"] = ""
for k in tx:
    plant("payment_terms_missing", "customers", cust.at[k, "customer_code"], "Payment terms left blank")

code = cust.customer_code.values
RAW.mkdir(parents=True, exist_ok=True)
KEY.mkdir(parents=True, exist_ok=True)


def d(n):
    return day(np.asarray(n)).strftime("%Y-%m-%d")


def save(name, columns, folder=RAW):
    frame = pd.DataFrame(columns)
    frame.to_csv(folder / f"{name}.csv", index=False, encoding="utf-8", lineterminator="\n")
    print(f"  {name:<22}{len(frame):>10,} rows")


print("Writing source extracts")
save("branches", branches.drop(columns="weight"))
save("sales_reps", reps)
save("customers", {"customer_code": code, "customer_name": cust.customer_name, "channel": cust.channel, "state": cust.state,
                   "branch_code": cust.branch_code, "rep_code": cust.rep_code, "payment_terms_days": cust.terms_text,
                   "credit_limit": cust.credit_limit, "trade_discount_pct": cust.disc / 10, "opened_date": cust.opened_text})
save("products", {"sku": products.sku, "product_name": products.product_name, "brand": products.brand,
                  "category": products.category, "pack_size": products.pack_size, "vat_rate_pct": products.vat_permille / 10})
save("price_history", price_history)
save("sales_orders", {"order_no": orders.order_no, "order_date": d(orders.day), "customer_code": code[orders.c],
                      "customer_po": orders.customer_po, "order_status": orders.status})
save("sales_order_lines", {"order_no": orders.order_no.values[lines.o], "line_no": lines.line_no,
                           "sku": products.sku.values[lines.p], "qty_ordered": lines.qty_ordered})
save("invoices", {"invoice_no": inv.invoice_no, "order_no": inv.order_no, "customer_code": code[inv.c], "rep_code": inv.rep_code,
                  "invoice_date": d(inv.day), "delivery_date": d(inv.delivery_day), "due_date": d(inv.due_day),
                  "net_amount": naira(inv.net.values), "vat_amount": naira(inv.vat.values), "total_amount": naira(inv.total.values)})
save("invoice_lines", {"invoice_no": inv_no[il.i], "line_no": il.line_no, "sku": products.sku.values[il.p], "qty_invoiced": il.qty,
                       "unit_price": il.price, "discount_pct": il.disc / 10, "unit_cost": il.cost,
                       "net_amount": naira(il.net.values), "vat_amount": naira(il.vat.values)})
save("credit_notes", {"credit_note_no": cn_no, "credit_note_date": d(cn_day), "invoice_no": inv_no[cn.i],
                      "customer_code": code[inv.c.values[cn.i]], "sku": products.sku.values[il.p.values[cn.line]],
                      "qty_credited": cn.qty, "reason": cn.reason, "net_amount": naira(cn.net.values),
                      "vat_amount": naira(cn.vat.values), "total_amount": naira(cn.total.values)})
save("receipts", {"receipt_no": rec.receipt_no, "receipt_date": d(rec.day), "customer_code": code[rec.c],
                  "payment_method": rec.method, "bank_reference": rec.bank_ref, "amount": naira(rec.amount.values)})
save("receipt_allocations", {"receipt_no": alloc.receipt_no, "invoice_no": inv_no[alloc.i], "allocated_date": d(alloc.day),
                             "amount": naira(alloc.amt.values)})
save("write_offs", {"write_off_no": wo.write_off_no, "write_off_date": d(wo.day), "invoice_no": inv_no[wo.i],
                    "customer_code": code[inv.c.values[wo.i]], "amount": naira(wo.amt.values)})
save("disputes", {"dispute_no": [f"DP{i + 1:04d}" for i in range(len(dis))], "invoice_no": inv_no[dis.i],
                  "opened_date": d(dis.day), "closed_date": np.where(dis.is_open, "", d(dis.close)), "reason": dis.reason,
                  "disputed_amount": naira(dis.amt.values), "status": np.where(dis.is_open, "Open", "Resolved")})
save("gl_postings", {"entry_no": np.arange(1, len(gl) + 1), "posting_date": d(gl.day), "account_code": gl.account_code,
                     "source": gl.source, "document_ref": gl.document_ref, "description": gl.description,
                     "debit": naira(gl.dr.values), "credit": naira(gl.cr.values)})
save("sales_targets", {"target_month": act.m.dt.strftime("%Y-%m-01"), "branch_code": act.branch_code,
                       "category": act.category, "target_net_sales": act.target.astype("int64")})

# --------------------------------------------------------------------------
# 10. Answer key
# --------------------------------------------------------------------------
print("Writing answer key")
save("planted_errors", pd.DataFrame(planted, columns=["error_type", "table_name", "record_id", "detail", "amount_naira"]), KEY)
sub = int(inv.total.sum() - cn.total.sum() - rec.amount.sum() - wo.amt.sum())
gl_ar = gl[(gl.account_code == AR) & (gl.day <= AS_OF_DAY)]
ledger = int(gl_ar.dr.sum() - gl_ar.cr.sum())
steps = [("AR subledger balance", sub),
         ("Less: invoices missing from the GL", -int(inv.total[missing].sum())),
         ("Less: September invoices posted in October", -int(inv.total[timing].sum())),
         ("Add: receipts posted to the GL at the wrong amount", int((rec.amount - gl_amt).sum())),
         ("Add: manual journals to AR control", int(manual.amt.sum())),
         ("GL AR control balance", ledger)]
assert sum(v for _, v in steps[:-1]) == ledger, "Reconciliation does not close"
assert gl.dr.sum() == gl.cr.sum(), "Journals do not balance"
save("ar_gl_reconciliation", pd.DataFrame([(s, f"{v / 100:.2f}") for s, v in steps], columns=["item", "amount_naira"]), KEY)
print(f"Done. AR subledger at {AS_OF:%d %b %Y}: NGN {sub / 100:,.2f} | GL control: NGN {ledger / 100:,.2f}")
