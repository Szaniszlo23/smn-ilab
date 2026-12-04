# smn Industry Lab: Deep Momentum Networks backtest

We replicate Lim, Zohren & Roberts (2019), *Enhancing Time-Series Momentum Strategies Using Deep Neural Networks*, on smn's futures data. Only the linear model and the LSTM are in scope, both trained on a Sharpe-ratio loss. We also build our own backtest engine in R, which turns the model's positions into real trades: contract counts, rolls, fees and currencies.

The plan from the December 2026 presentation: R for everything, **engine first, models second**. The engine is tested with benchmark strategies before any model plugs in.

This README is the running record of what has been built, how it works and why it was built that way. Update it whenever something changes.

---

## Before you start: the data files

**The data isn't in this repository: it belongs to smn.** Put smn's files in the project folder, next to `run.R`:

| File | Needed? | What it is |
|---|---|---|
| `data_1.csv` | **Yes** | Contract specs, 56 instruments |
| `data_2.csv` | **Yes** | Daily prices, 1995-01-02 to 2024-10-23 |

Then, from the project folder: `Rscript run.R`, and open `output/data_2/report.html`.

**Software:** R (we use 4.5) with the packages `data.table`, `ggplot2` and `scales`. Used if installed: `ggrepel` (labels on charts), `ragg` (sharper charts) and `base64enc` (charts inside `report.html`). The Python scripts in `validation/` need `pandas` and `numpy`.

---

## Results

The latest results are in [`output/data_2/`](output/data_2/). They cover the paper's three benchmarks on the full history, scored from 12 Apr 1996 to 30 Dec 2022 (2023–2024 is held out as the final test). Our models will join them once their signal files exist.

- **[The report page](https://szaniszlo23.github.io/smn-ilab/output/data_2/report.html)** has everything on one page: summary, charts and tables. (The file is [`output/data_2/report.html`](output/data_2/report.html). On GitHub itself it shows as code; the link above opens it as a page through GitHub Pages.)
- **[`charts/`](output/data_2/charts/)** and **[`tables/`](output/data_2/tables/)**: GitHub shows these directly.
- `performance.rds` (every metric, for R) isn't uploaded because it's 6 MB; `Rscript run.R` makes it.

| Benchmark | Sharpe, paper preset | Sharpe, smn preset | Turnover, smn | Break-even cost, smn |
|---|---|---|---|---|
| Long only | 0.62 | 0.26 | 2.7× | 108 bp |
| TSMOM | 1.22 | 0.41 | 18.8× | 26 bp |
| MACD | 1.08 | 0.50 | 8.9× | 35 bp |

- **Paper preset** means the paper's assumptions: no costs and fractional contracts. **smn preset** means real trading: whole contracts, open fills and smn's fees.
- **The only clear difference** is TSMOM over long-only in the paper preset. After smn's fees, the three can't be told apart.
- **Fees cause almost all of the gap** between the two presets. Whole contracts, the 10% bracket and open fills move Sharpe ratios by at most ±0.04.
- Details are under `run.R` below.

![Growth of 1, raw returns](output/data_2/charts/01_growth.png)

![From the paper's assumptions to smn's trading](output/data_2/charts/09_ladder.png)

---

## Status

| Piece | File | Status |
|---|---|---|
| Development period 2013–2022 | The 2013–2022 rows of `data_2.csv` | Done |
| Load and reshape the data | `R/data.R` | Done, tested |
| Shared calculations (volatility, returns, MACD) | `R/indicators.R` | Done, checked against Python |
| Benchmark strategies as signal files | `R/benchmarks.R` | Done, tested |
| Backtest engine | `R/engine.R` | Done, reviewed, tested (39 checks) |
| Performance metrics | `R/metrics.R` | Done, tested (39 checks) |
| Script that runs everything and compares strategies | `run.R` + `R/report.R` | Done, tested (27 checks) |
| Folder for our models' signal files | `signals/` | Ready (format in `signals/README.md`); empty until the models exist |
| Results: report page, charts, tables | `output/data_2/` | Written by `run.R`; in the repository |
| Automated checks | `tests/` | Engine, metrics and `run.R` checks done; indicators check planned |

---

## Folder structure

```
iLab/
├── README.md                      this file
├── .gitignore                     keeps smn's data and the project documents out of git
├── data_1.csv                     contract specs, 56 instruments (from smn; not in the repository)
├── data_2.csv                     daily prices 1995-01-02 .. 2024-10-23 (from smn; not in the repository)
├── run.R                          runs everything and writes output/: Rscript run.R
├── R/
│   ├── data.R                     load_market(): the data object `mkt`
│   ├── indicators.R               compute_indicators(): volatility, returns, MACD
│   ├── benchmarks.R               make_benchmarks(): the paper's long-only, TSMOM and MACD signals
│   ├── engine.R                   run_backtest(): the backtest engine (built on smn's Word doc)
│   ├── metrics.R                  performance(): the paper's metrics, costs, breakdowns, uncertainty
│   └── report.R                   what run.R uses: comparison tables, charts, the report page
├── signals/                       our models' signal files (one CSV per strategy); see signals/README.md
├── output/data_2/                 the results, written by run.R: open report.html
├── tests/
│   ├── test_engine.R              39 checks of the engine: Rscript tests/test_engine.R
│   ├── test_metrics.R             39 checks of the metrics: Rscript tests/test_metrics.R
│   └── test_run.R                 27 checks of run.R and R/report.R: Rscript tests/test_run.R
├── validation/                    one-off Python checks behind numbers quoted here
│   ├── select_window.py           how the 2013-2022 period was chosen
│   └── reference_indicators.py    independent check of R/indicators.R
└── (project documents: paper, explainer, engine outline, Word doc, presentation, supervisor's notes; not in the repository)
```

## How to run what exists so far

Everything, from the project folder:

```
Rscript run.R                    # full history, scored 1996-2022 -> output/data_2/report.html
Rscript run.R from=2014-04-15    # scored on the same days as the old 2013-2022 cut
```

Checks: `Rscript tests/test_engine.R`, `Rscript tests/test_metrics.R` and `Rscript tests/test_run.R`.

Piece by piece, in R:

```r
source("R/data.R")
source("R/indicators.R")
source("R/benchmarks.R")
source("R/engine.R")
source("R/metrics.R")

mkt <- load_market("data_2.csv", "data_1.csv", end = "2022-12-31")   # 2023-2024 held out (methodology rule 2)
# the 2013-2022 window the tests use: load_market("data_2.csv", "data_1.csv", start = "2013-01-01", end = "2022-12-31")
ind <- compute_indicators(mkt)
sig <- make_benchmarks(ind)     # list of signal tables: long_only, tsmom, macd

bt <- run_backtest(mkt, ind, sig$tsmom)                            # smn preset (real-life)
bt <- run_backtest(mkt, ind, sig$tsmom, engine_settings("paper"))  # paper preset (theoretical)
bt$portfolio                    # one row per day: TotalEquity, Return, fees, orders, ...
instrument_table(bt)            # one row per instrument per day: Lots, Position, PLUSD, ...

perf <- performance(bt, mkt)    # perf$paper, perf$real_life, perf$by_year, perf$by_group, ...

mkt$close["2014-03-17", "GC"]   # one value
mkt$close[t, ]                  # one day, all 56 instruments (how the engine reads it)
ind$vol[, "GC"]                 # gold's volatility, all days (how a model reads it)
```

---

## The data

### Files from smn

- **`data_1.csv`** holds the contract specs, one row per instrument (56 rows): `N1`, `N2`, `Name`, `Bloomberg`, `Group` (7 asset classes), `Symbol`, `Fees_Trade`, `Fees_Roll`, `Currency`, `BigPointV` (money per 1.0 price move), `MinATR` (smn's minimum volatility, bonds and currencies only) and `CrossRate` (a constant exchange rate, local currency per USD).
- **`data_2.csv`** holds daily prices, one row per instrument per day (387,568 rows): `Date`, `DeliveryMonth`, `Symbol`, `Name`, `Open`, `High`, `Low`, `Close`, `UnadjustedClose`, `RoRLog`, `ATR10/20/200` and `CC10/20/200`.

### Facts about the data that the code relies on

These were checked against the data, not assumed.

- **`Close`, `Open`, `High` and `Low` are back-adjusted by adding a constant at each roll.**
  - Price *differences* are real price moves; use them for P&L.
  - Price *levels* are not real prices, and they contain future information, because each level depends on every roll that comes after it.
  - `Close` is negative for 15 instruments, on up to 57% of days (RBOB).
  - Never compute % returns from `Close`.
- **`UnadjustedClose` is the real traded price.** Use it for sizing.
- **`RoRLog` is the daily log return.**
  - On every non-roll day it equals exactly `log(1 + ΔClose / previous UnadjustedClose)`.
  - **On roll days it follows neither that formula nor the "new contract's previous price" version.** Only 15% of roll days match the latter; the typical gap is about 6% of the day's move (0.04% vs a typical 0.69% move).
  - So on roll days, smn's return and the change in the back-adjusted price disagree slightly. Over 2013–2022 this moves benchmark Sharpe ratios by up to 0.03. Question for smn.
- **A roll is the day `DeliveryMonth` changes.**
  - 30 instruments roll quarterly, 14 about monthly, and the rest 5–6 times a year (one once a year).
  - On roll days, the adjusted prices already remove the jump between contracts. The overnight gap is as normal as on other days (0.15 vs 0.12 of the 20-day average range). The engine only charges the roll fee.
- **`ATRn` is the average true range over the last n days, including the current day.** **`CCn` is the average absolute close-to-close change over the same days.** Both are in price points and both are known at the close.
- **Holidays differ by market.**
  - On 97 days in 2013–2022, fewer than 40 of the 56 instruments traded. On Christmas 2013, only 5 did.
  - Gaps of up to 11 days occur (Asian holidays).
  - There are no weekend dates.
  - The shared calendar (any instrument trading) has about 260 days a year.
- **Integrity checks pass:** no duplicate rows, High ≥ Low, Open and Close inside the day's range, and contract months never go backwards.
- **Quirks.** These appear in the full file only, not in 2013–2022:
  - 8 CFI days in 2007 have no return. The price of those emission certificates fell to 0.01–0.09 EUR.
  - CS1, FBQ, ST2 and TT1 show no price movement (High = Low) on 13–16% of days, so their open prices may not be real fills.
- **Stale prices in thin markets.** Some contracts' daily moves partly continue into the next day.
  - The lag-1 autocorrelation of daily returns is 0.10–0.17 for cheese (CS1), milk (DA), German power (FBQ), canola (RS), Dutch gas (TT1) and oats (O).
  - The median over all instruments is 0.00; the middle 80% lie between −0.05 and 0.09.
  - A signal that simply repeats yesterday's direction scores Sharpe 1.3–2.2 on these six instruments. Over all instruments, its median is 0.02.
  - This is a property of the closing prices: those closes probably can't be traded.
  - Be suspicious of any short-horizon gain a model finds on these instruments.
- **Extreme days are real market events**, not data errors. Examples: CHF +17% on 15 Jan 2015 (the Swiss central bank removed its cap), nickel +65% on 7 Mar 2022 (the short squeeze), GBP −7.8% on 24 Jun 2016 (Brexit).
- **Low-volatility instruments.**
  - The Australian 10Y bond (YTC) has annualised volatility below 2% on every day, with a low of 0.42%. Its price is quoted as 100 minus the yield, so % moves are tiny.
  - The JGB is below 2% on 67% of days, with a low of 0.62% in 2018, when the Bank of Japan held yields in place.

### Development period: 2013–2022 ("the cut")

**What it is:** the rows of `data_2.csv` dated 2013-01-01 to 2022-12-31: 141,414 rows, 2,604 days and all 56 instruments for the whole period. In this README, "the cut" means this period.
- The tests load it with `load_market("data_2.csv", "data_1.csv", start = "2013-01-01", end = "2022-12-31")`. The indicators then start in 2013, as they did when the numbers "on the cut" below were measured.
- `run.R` runs on the full history. `Rscript run.R from=2014-04-15` scores the same days as the cut, with indicators that have the whole history behind them.

**Why this period** (`validation/select_window.py`):
- **The test.** The paper's three benchmark strategies (long-only, TSMOM and MACD, with 15% volatility scaling) were run from scratch on every 5-, 6-, 8-, 10- and 12-year window. Each window's results were then compared with the full sample.
- **10 years is the minimum.** The model needs about one year of warm-up, plus years to train on and years to test on.
- **The best 10-year window overall was 2005–2014.** The team preferred a recent period, and 2013–2022 is the closest recent match.
- **Windows reaching 2024 match badly,** because 2023–24 were weak years for trend-following:

| Sharpe ratio | Full 1995–2024 | 2013–2022 (chosen) | 2005–2014 | 2015–2024 |
|---|---|---|---|---|
| Long-only | 0.63 | 0.40 | 0.58 | 0.67 |
| TSMOM | 1.26 | 1.14 | 1.07 | 0.68 |
| MACD | 1.11 | 1.18 | 1.04 | 0.58 |

**Known weaknesses of the cut:**
- Long-only is weaker than in the full sample.
- On TSMOM, softs (0.10 vs 0.59), indices (0.26 vs 0.54) and currencies (0.21 vs 0.51) are weaker.
- Volatility is lower: about 20% for the typical instrument vs 23% over the full sample.

Check any surprising per-asset-class result against the full file. 2023–2024 is the final untouched test: no model has seen it, and `run.R` leaves it out unless `final=true`. (Only the benchmarks have been scored on 2023–2024, before this rule was enforced: when choosing this cut (the table above), in the older full-file rows under "Reference numbers", and in the first full run of `run.R`. Only the choice of the development period used those results; no setting or model was fitted on them.)

---

## Code

### `R/data.R`: the data object `mkt`

**Purpose:** load smn's two files once, check them, and put them in the shape every other file uses.

**Input:**

```r
mkt <- load_market(prices_file, specs_file, start = NULL, end = NULL)
```

- `prices_file`: `data_2.csv`.
- `specs_file`: `data_1.csv`.
- `start` / `end`: optional date range, e.g. the cut's 2013-01-01 to 2022-12-31.

**Output:** `mkt`, one list.

| Item | Shape | What it is |
|---|---|---|
| `dates` | 2,604 dates (7,758 in the full file) | The calendar: every day on which at least one instrument traded. These are the rows of every table. |
| `symbols` | 56 | Instruments in `data_1` order, grouped by asset class. These are the columns of every table. |
| `open`, `high`, `low`, `close` | dates × instruments | Back-adjusted prices (use differences only) |
| `unadj` | dates × instruments | `UnadjustedClose`, the real price |
| `ret` | dates × instruments | Daily simple return from `RoRLog` (the log return is `log1p(ret)`) |
| `atr10`, `atr20`, `atr200` | dates × instruments | smn's average true range, in price points |
| `cc10`, `cc20`, `cc200` | dates × instruments | smn's average close-to-close change, in price points |
| `delivery` | dates × instruments | Contract held, as YYYYMM (e.g. 201406) |
| `traded` | dates × instruments, TRUE/FALSE | Did the instrument trade that day? |
| `roll` | dates × instruments, TRUE/FALSE | Did it switch to a new contract that day? |
| `specs` | 56 rows × 12 columns | All of `data_1`, in the same order as the table columns |
| `info` | list | Source file, first and last date, quirks found |

Every column of both files is in `mkt`. Only two duplicates are left out: data_2's row number and data_2's `Name`, which is already in `specs`.

**Features:**
- Stops with a clear message if the data can't be right: duplicate rows, an instrument missing from `data_1`, a real price ≤ 0, or High < Low.
- Reports known quirks without stopping: days without a return, and instruments with frequent no-movement days.
- The same code works for the full file and any date range.

**Design decisions and why:**
- **Tables of dates × instruments (matrices), all the same shape.**
  - The engine needs "all 56 instruments on day t", which is one row.
  - The indicators need "one instrument over time", which is one column.
  - Because row t is the same date in every table, prices from different days can't be mixed up by accident.
- **Holidays stay empty (NA), not filled with the previous price.** A filled price creates a fake 0% day: volatility looks lower, positions get bigger, and the engine could trade in a closed market. `traded` says which markets were open.
- **"Compared with the previous day" calculations (roll flag, return) are done before reshaping,** per instrument. They then compare with that instrument's own last trading day, never with a holiday.
- **Plain matrices, not data frames or xts.** Reading a row is instant, arithmetic across tables works directly (`mkt$close - mkt$open`), and no automatic date alignment can hide a mistake.
- **Built from one row/column index rather than eight reshapes.** The output is identical, the code is simpler and it runs about 40% faster.

**Performance:**

| | 2013–2022 | Full file |
|---|---|---|
| Loading | 0.2 s | 0.6 s |
| Memory | 18 MB | 53 MB |

**Rules for using `mkt` efficiently** (measured, see the log):
1. Inside loops, address days by row number (`mkt$close[t, ]`), not by date text. Date text was 4× slower on the full file.
2. Never grow results inside a loop (`rbind`). Create full-size tables before the loop and fill row `t`. Growing takes about 6 s on the cut and about a minute on the full file, against 0.1 s for filling.

### `R/indicators.R`: the shared calculations

**Purpose:** every number that more than one part of the project needs, written once. The engine, the benchmarks and the models then use identical values.

**Input:**

```r
ind <- compute_indicators(mkt,
                          vol_span = 60,
                          horizons = c(1, 21, 63, 126, 252),
                          macd_pairs = list(c(8, 24), c(16, 48), c(32, 96)),
                          winsorise_returns = FALSE)
```

**Output:** `ind`, 9 tables with the same shape as `mkt`'s.

| Table | Definition (Lim et al. 2019) | Used by | Warm-up (own trading days) |
|---|---|---|---|
| `vol` | Annualised volatility: exponentially weighted standard deviation of daily returns, 60-day span | Engine (sizing: 15% / vol), all benchmarks, models | 60 |
| `nret_1`, `nret_21`, `nret_63`, `nret_126`, `nret_252` | Return over the last n trading days ÷ (daily volatility × √n) | Models (inputs). TSMOM uses the sign of `nret_252`, which is the sign of the 12-month return. | n + 1, but at least 60 (they divide by the volatility) |
| `macd_8_24`, `macd_16_48`, `macd_32_96` | Baz et al. trend strength Y: (fast − slow exponentially weighted average of price) ÷ 63-day price std, then ÷ its own 252-day std. Time-scale S means a half-life of log(0.5)/log(1 − 1/S). | Models (inputs). The MACD benchmark uses the average of `phi(Y)` over the three pairs. | about 315 |

Together these are exactly the paper's 8 model inputs, plus the volatility for sizing. Each table has at least one user, and nothing the paper's method needs is missing.

**Building blocks** (separate functions, so the model team can reuse them): `ewm_mean`, `ewm_sd`, `roll_sd`, `trailing_return`, `macd_strength`, `phi`, `winsorise`, `alpha_span`, `alpha_halflife`.

**Timing rule:** a value in row t uses data up to and including day t's close. The engine trades on it on day t+1.

**Design decisions and why:**
- **Computed on each instrument's own trading days.** On the shared calendar, a Japanese holiday would count as a 0% day for the JGB, its volatility would drop, and "21 days" would no longer mean a month of trading. The paper counts in each asset's own trading days.
- **Prices for MACD and trailing returns come from a return index** (start at 1, multiply by 1 + each day's return), not from `Close`.
  - The paper used ratio-adjusted prices, and a return index is exactly that.
  - `Close` levels are additively adjusted, can be negative, and contain future information.
- **Formulas match pandas' conventions** (bias-corrected exponentially weighted std, sample rolling std), as in the paper's setup.
- **Computed once, before the engine runs,** instead of every day inside the loop. Every indicator only looks backward, so this is safe, much faster and easy to test. The engine's one-day shift is what prevents look-ahead.
- **No minimum volatility (floor) here.** The floor is a sizing rule, so it belongs in the engine (open decision, below). `vol` stays the raw measurement.
- **Capping extreme returns (`winsorise_returns`) is off by default.**
  - The paper caps returns at ±5 exponentially weighted standard deviations (252-day half-life). That affects only 200 of 141,414 returns (0.14%).
  - But one capped crash day changes the volatility for months, 37% of cells in total.
  - Keep it off for the engine and the benchmarks; the model team can switch it on for their inputs. Never cap the returns that make P&L.
  - No capping during the first 252 days, where the standard deviation is still unreliable.
- **Compute on the longest history available.** Cutting the data *before* computing loses the first ~315 days. On the 2013–2022 cut, that's accepted for development. For final runs, compute on the full file and score only the period wanted, e.g. `Rscript run.R data_2.csv from=2013-01-01`.

**Verification:**
- **Against pandas.** `validation/reference_indicators.py` computes the same 9 tables independently in pandas. On all 56 instruments and every day, the empty cells are in the same places. The largest difference is 1.4e-14 for `vol` and `nret_*` and 2.8e-9 for MACD, which is rounding.
- **Through the benchmarks.** Running long-only, TSMOM and MACD from these indicators the way the engine will (positions held over holidays, traded the next day, N = all active instruments, 1% volatility floor) reproduces the Python reference exactly: Sharpe 0.417 / 1.095 / 1.078. Both calculations include the ramp-up days, which distort these numbers; see "Reference numbers" for the corrected targets.
- **Speed:** 0.3 s on the cut, 1.2 s on the full file.

### `R/benchmarks.R`: the benchmark strategies as signal files

**Purpose:** the paper's three benchmark strategies (Long Only, Sgn(Returns) = TSMOM, MACD), written in exactly the format a model will produce.
- They're how the engine gets built and validated before any model exists (M1/M2).
- Later, they're what the models are compared against.

**Input:**

```r
sig <- make_benchmarks(ind)
```

Each strategy also has its own function, listed below.

**Output:** a list of three signal tables. Each has one row per instrument per day on which the instrument traded and is eligible; on the cut that's 123,886 rows each.

| Column | What it is |
|---|---|
| `Date` | The day whose close the signal is based on |
| `Symbol` | The instrument |
| `Signal` | Position from −1 (full short) to +1 (full long) |

| Function | Signal | Why it's there |
|---|---|---|
| `signal_long_only(ind)` | Always +1 | The paper's "risk premium" baseline: does being long, sized by volatility, make money? |
| `signal_tsmom(ind)` | +1 or −1: the sign of the last 12 months' return (`nret_252`) | Moskowitz et al. (2012), the classic trend rule and the paper's strongest benchmark |
| `signal_macd(ind)` | Average of `phi(Y)` over the three speed pairs, between −0.96 and +0.96 | Baz et al. (2015), the paper's third benchmark |
| `eligible(ind)` | TRUE from the first day on which all indicators exist for an instrument | Decides when an instrument joins; see the decision below |
| `make_benchmarks(ind)` | All three in one list | One call for `run.R` |

**Timing rule:** a signal dated t uses data up to t's close. Nothing is shifted here; the engine trades on the instrument's next trading day.

**Not in this file, deliberately:**
- **Sizing** (15% / vol, 1/N, contracts, the volatility floor) and **format checks** on signal files: the engine does both, identically for every strategy, model signals included.
- **Writing CSV files:** the functions return R tables; `fwrite()` saves one if needed (`tests/test_run.R` does this to make a test signal file).
- **The "smn benchmark":** we don't know yet what it is. If it's smn's ATR-based system, `mkt$atr*` is ready and it can be added as a fourth benchmark.

**Design decisions and why:**
- **Signals are a long table (`Date, Symbol, Signal`), not a matrix.**
  - This is the interface the models will also produce.
  - It carries its own dates and symbols, so the engine can check it (unknown symbols, dates outside the calendar, values outside [−1, 1], duplicates).
  - It's easy to read and to save. The engine converts it to a matrix once per backtest, which is negligible.
- **Benchmarks are signal tables, not built-in options of the engine.** Their purpose is to test exactly the path a model takes. Built-in, the interface would only be tested once the first model arrives.
- **Only the paper's benchmarks.** The file contains exactly the three benchmarks the paper reports, so every benchmark result can be compared with the paper's tables.

#### Decision: when does an instrument join a strategy? (Chosen: B, provisional; to discuss with smn)

Each indicator needs a different amount of history. On the cut, gold's data starts on 2 Jan 2013:
- volatility is ready on 27 Mar 2013,
- the 12-month return on 30 Dec 2013,
- MACD on 28 Mar 2014.

| | Option A: own start | Option B: same start (chosen) |
|---|---|---|
| Rule | Each strategy trades an instrument as soon as its own inputs exist: long-only after ~60 days, TSMOM after ~253, MACD after ~315 | An instrument joins all strategies on the same day: the first day all indicators exist |
| Gold on the cut | Long-only from Mar 2013, TSMOM from Dec 2013, MACD from Mar 2014 | All three from 28 Mar 2014 |
| Question it answers | "How would this strategy do as its own fund?" | "Is this signal better than that one?" |
| Sharpe on the cut (long / TSMOM / MACD) | 0.333 / 1.091 / 1.069 | 0.333 / 1.091 / 1.069 (identical) |
| Sharpe on the full file | 0.613 / 1.170 / 0.990 | 0.586 / 1.156 / 0.990 |

**Why the results differ only on the full file.**
- On the cut, all instruments start on the same day, so once scoring begins they're active in every strategy.
- In the full file, 11 instruments start after 1995. Under A, each of them joins long-only about a year before it joins MACD. On 2,499 scored days, long-only holds more instruments than MACD.

**Why we chose B:**
1. **The project compares signals:** models against benchmarks, as in the paper's tables. Under B, every strategy holds the same instruments on the same days, so any difference in results comes from the signal alone.
2. **Same sizing.** Every strategy has the same N (number of instruments) on every day, so each instrument gets the same risk budget everywhere. Under A, long-only's N would be larger on some days.
3. **Fair to the models.** The models need all 8 inputs before they can trade an instrument, so B's universe is the models' universe. Under A, the benchmarks would trade instruments the models aren't allowed to yet.

**What B costs:** on the full file, long-only and TSMOM trade each late-starting instrument about a year later than they could. Their full-file Sharpe ratios are a little lower (long-only 0.586 vs 0.613).

**Open with smn:** whether they'd rather see each benchmark as a standalone strategy (A). Switching is a one-line change: pass each strategy its own `ok` table instead of `eligible(ind)`.

**A related fix, independent of A or B:** scoring starts only once every instrument present at the start of the data is active. Before that, only a few instruments are active, so the portfolio is concentrated (see `R/metrics.R`).

**Checks** (all pass on the cut):
- All three tables have the same rows: only eligible, traded days, with no duplicates.
- Every signal is within [−1, 1]. Long-only is always 1; TSMOM is only −1, 0 or +1 (0 never occurs on the cut); MACD stays within ±0.97.
- **End to end:** converting the signal tables back to positions, sized the engine's way (1% floor, held over holidays, traded the next day, scored from 15 Apr 2014), gives Sharpe **0.333 / 1.091 / 1.069**, exactly the reference targets.
- **Speed:** 1.9 s on the cut.

### `R/engine.R`

`run_backtest(mkt, ind, signals, settings)` returns `bt`. `engine_settings(preset, ...)` makes the settings. `instrument_table(bt)` gives one row per instrument per day.

**Status:** built, reviewed and tested. 39 checks pass (`tests/test_engine.R`). One backtest takes about 0.4 s on the cut.

**Built on smn's Word doc** (`wu_backtesting.docx`) **and the supervisor's notes on it** (the red text in the WhatsApp image). Together they are "the docs" below. The notes say:
- the Word doc is kept "for a general understanding of a traditional backtesting logic";
- ATR as the volatility measure isn't needed, "as you will receive the weights from the model";
- the stop-loss logic isn't needed;
- the paper "only provides theoretical weights for your real-life position sizes";
- look at the R package PMwR for guidance.

So the engine keeps the Word doc's structure, timing, order types, P&L cases and variable names. It takes position sizes from the model's weights and leaves out the stops. Every difference from the docs is listed below, with its reason.

**Interface:** a signal table (`Date`, `Symbol`, `Signal` ∈ [−1, 1]) from `benchmarks.R` or a model. A signal dated t uses data up to t's close. The engine trades it on the instrument's next trading day, as in the Word doc ("entry & exit signals based on previous-day data"). That shift is the only place look-ahead can enter.

**A signal stays in force until a new one arrives.** This holds over holidays and over days without a signal. To close a position, send `Signal = 0`.
- *Why:* the alternative, "no signal = close the position", would make the engine trade on data gaps. In the full file, CFI has 8 trading days in 2007 with prices but no return, so no indicators. CFI would be sold and bought back 8 times. Carrying the signal is also what the reference calculation does.

**The engine refuses bad input** with a clear message:
- unknown symbols;
- dates outside the calendar;
- duplicate rows;
- signals outside [−1, 1];
- signals on days the instrument didn't trade;
- signals without a volatility estimate;
- a volatility of zero (the position would be infinite; use `vol_floor`);
- unknown or invalid settings.

**Sizing:** the Word doc's formula, with the model's weight in place of `1/ATRFactor × MarketWeight`.
- Word doc: `Lots[i] = TotalEquity[i-1] × (1/ATRFactor[i-1]) × (1/PointValue) × Leverage × MarketWeight[i] × FX`
- Engine: `Lots[i] = TotalEquity[i-1] × Leverage × |w[i-1]| × FX / (PointValue × UnadjClose[i-1])`, with `Position = sign(w)`.
- `w = Signal × 15% / σ / N` is the paper's weight. σ is the ex-ante volatility (`ind$vol`); N is the number of instruments with a valid signal that day.
- `PointValue` is `BigPointV` and `FX` is `CrossRate`, both from data_1.

**Daily loop,** in the Word doc's order. Each step runs for all instruments at once.
1. **Before the market opens.** Previous-day values come from each instrument's own calendar.
   - The target `Lots`.
   - The order:
     - entry; exit (Signal 0); reversal (exit plus entry);
     - or adjustment, when the size the model asks for has moved more than `size_change_bracket` since the last sizing (`SizeOpen`; see "Decision" below).
   - On roll days: the roll fee, for the contracts carried into the new contract. Contracts closed or reversed that day pay no roll fee: they are traded out of the old contract instead.
2. **During the day.** The Word doc's four P&L cases are one formula, with signed lots, where old or new can be 0:
   `PL = PointValue × [old × (Fill − previous Close) + new × (Close − Fill)]`.
   The four cases are: current position without an adjustment, current position with an adjustment, full entry and full exit. `PLUSD = PL / FX`, minus fees.
3. **End of day.** `NotionalUSD`, `TotalEquity`, `LongPLCum`, `ShortPLCum`, `NPosLong`, `NPosShort`, `OrdEnt`, `OrdEx`, `OrdAdj`, `Heat`.

An instrument that doesn't trade that day keeps its position, with no P&L, trades or fees (the Word doc's "move forward").

**Settings and presets:**

| Setting | Paper preset | smn preset | Where it acts |
|---|---|---|---|
| `InitialEquity` | $100m | $100m (decided) | starting value |
| `Leverage` | 1 | 1 | before the loop |
| `ddir` | 1 (long and short) | 1 | before the loop |
| `vol_floor` | none | none | before the loop |
| `trade_at_open` | no (previous close) | yes | fill price |
| `whole_lots` | no | yes | rounding |
| `size_change_bracket` | 0 | **10% (decided, see below)** | adjustment rule |
| `fees` | off | on | fee lines |

- **The smn preset is the real-life backtest and gives the reported results.** The paper preset reproduces the paper's theoretical returns. It is used only to check the engine against the reference numbers.
- **Keeping the code simple:** a setting changes a value, never the path through the code. There is one loop, and settings that only change inputs act before it. The file has about 280 lines including comments; inside the backtest, about 10 lines handle settings.
- **Testing:**
  - both presets, end to end;
  - each switch on its own against the paper preset;
  - the settings are saved with every result.
- **Cross-check:** the paper preset agrees with an independent one-line calculation (weights × price changes) to 10⁻¹² on every day, for all three benchmarks. The team decided not to use PMwR. The supervisor's note offered its documentation only as optional guidance ("you could look at").

**Outputs** (`bt`):
- **Per instrument per day** (date × instrument tables, like `mkt`): `Signal`, `Weight`, `Target` (contracts the model asks for, before rounding and the bracket), `Position`, `Lots`, `SizeOpen`, `OrderEntry`, `OrderExit`, `OrderAdjustment`, `PL`, `PLUSD`, fees, `NotionalUSD`.
- **Per day for the portfolio:** `TotalEquity`, return, `PLUSD`, trading and roll fees, `NotionalUSD`, `LongPLCum`, `ShortPLCum`, `NPosLong`, `NPosShort`, `OrdEnt`, `OrdEx`, `OrdAdj`, `Heat`.
- `bt$settings`: the settings used.
- In the portfolio table:
  - `PLUSD`, `LongPLCum` and `ShortPLCum` are before fees.
  - `Return` is after fees: the change in `TotalEquity` / yesterday's `TotalEquity`.
  - `NotionalUSD` is gross (sum of absolute values); `NetNotionalUSD` is net.
  - `N` is the number of instruments with a signal that day.

**Why a day-by-day loop:** with whole contracts and sizing on the previous day's equity, each day depends on the one before. One backtest takes about 0.4 s on the cut.

#### Decision: `size_change_bracket` = 10% (smn preset)

**What it does:**
- The model's target size changes a little every day, even when the signal doesn't. The volatility estimate σ moves daily, and so does the price, which sets how much risk one contract carries.
- Without a bracket, the engine would trade a contract or two whenever the rounded target ticks over: on about half of all days, paying a fee each time.
- With the bracket, an open position keeps its number of contracts until the size the model asks for has moved more than 10% from the size it was last set at.
  - The size is measured in contracts per USD of equity, `Signal × 15% / σ / N / (PointValue × UnadjustedClose / FX)`.
  - The size at the last sizing is stored as `SizeOpen`.
- Entries, exits and reversals always trade immediately.

This is the Word doc's `size_change_bracket` with its `ATRFactor / ATRFactorOpen` rule. The Word doc's ATR is the risk of one contract in **price points**, so it reacts both to the market getting more volatile and to the price moving. Our equivalent of that risk is σ × `UnadjustedClose`, together with the signal and N. Equity changes alone don't trigger an adjustment, as in the Word doc. The Word doc gives no value for the bracket.

**Example: gold under TSMOM, June 2016.**
- With no bracket, the target drifts 14.32 → 14.60 contracts and the engine buys a 15th contract.
- With the bracket, it waits.
- On 27 June, after the Brexit vote, volatility jumps from 14.9% to 19.8% and the gold price rises 4.7%. One contract now carries 27% more risk, so both versions cut to 11 contracts on the same day.
- Two days later, without the bracket the engine buys one back; with it, the engine doesn't.

**Measured** with the engine (smn preset, 2013–2022, scored from 15 Apr 2014), changing only the bracket. Fees are trading plus roll fees. Annualised with 252 days, before D = 260 was decided; with 260, Sharpe ratios are 1.6% higher and fees 3% higher.

| Bracket | TSMOM trades on | Position off target, on average | TSMOM Sharpe before fees | TSMOM Sharpe after fees | TSMOM fees per year | MACD trades on | MACD Sharpe after fees |
|---|---|---|---|---|---|---|---|
| 0% | 51% of days | 1.2% | 1.04 | 0.34 | 2.8% | 59% | 0.54 |
| 5% | 16% | 2.4% | 1.04 | 0.40 | 2.6% | 41% | 0.58 |
| **10%** | **8%** | **3.9%** | **1.04** | **0.42** | **2.4%** | **31%** | **0.59** |
| 20% | 4% | 7.0% | 1.05 | 0.47 | 2.3% | 21% | 0.62 |
| 30% | 3% | 10.2% | 1.04 | 0.47 | 2.3% | 16% | 0.63 |

**Why 10%:**
1. **It doesn't distort the strategy.** Before fees the Sharpe ratio doesn't move (1.04 for TSMOM at 0% and at 10%). It only stops paying fees for tiny adjustments.
2. **It cuts trading sharply.** TSMOM trades on 8% of days instead of 51%, and its fees fall from 2.8% to 2.4% of equity a year. They don't fall further, because most fees come from reversals and rolls, which the bracket doesn't touch.
3. **Positions stay close to the model.** On average they are within 4% of the model's target, close enough to say we are trading the model. A check in the tests makes sure 95% of positions stay within 12%.
4. **It was fixed in advance, not tuned.** Larger brackets look better on this data. Picking the value that gives the best result here would mean fitting the engine to this period, the same kind of mistake as fitting a model on its test data.
5. **Open with smn:** which value they use in practice. It's one setting to change.

#### How it's checked (`tests/test_engine.R`, 39 checks, all pass)

1. **Toy example worked out by hand:**
   - 2 instruments, 5 days;
   - two rolls (one carried, one on the day the position closes, which pays no roll fee), one holiday, an entry, an adjustment beyond the bracket, a change inside the bracket, an exit and a reversal;
   - a second currency, fees and whole-contract rounding.
   The hand calculation is written out in the test file. Contracts, equity, fees, orders, long and short P&L, and notional all match.
2. **Paper preset vs. an independent one-line calculation:** equal to 10⁻¹² on every day, for all three benchmarks.
3. **Look-ahead:**
   - A signal that knows the next day's move scores Sharpe 51, so the test can catch cheating.
   - The honest version (yesterday's move) scores 1.16. That is not a leak: it comes from stale prices in thin markets (see "Facts about the data").
4. **Bookkeeping (smn preset, all three benchmarks):**
   - every day, equity = yesterday + P&L − fees;
   - long + short P&L = total P&L;
   - only whole contracts;
   - nothing happens on days an instrument doesn't trade;
   - every adjustment had a size change above 10%;
   - 95% of positions are within 12% of the model's target. This check would have failed for TSMOM before the review fix below (13.1%);
   - all-zero signals give no trades and no fees;
   - `ddir` 2 and 3 hold only longs or only shorts.
5. **Bad input is refused:**
   - a signal above 1;
   - an unknown symbol;
   - duplicate rows;
   - a signal on a non-trading day;
   - a volatility of zero;
   - an unknown setting.

#### Review of the logic (2026-12-04)

After building it, we went through the engine line by line and tested every doubt on the data.

**Fixed:**
1. **The adjustment trigger ignored price moves.** The first version compared only the weight (Signal × 15% / σ / N), and I had wrongly described that as the Word doc's rule. The Word doc's ATR is in price points, so it also reacts when the price moves: if gold rises 30% at the same % volatility, each contract carries 30% more dollar risk. The trigger now compares the size in contracts per USD of equity, which includes the price.
   - Effect on TSMOM: the 95th percentile of the distance from target falls from 13.5% to 9.4%, and days more than 20% off fall from 1.3% to 0.1%.
   - Orders rise about 11%. The Sharpe ratio before fees is unchanged; after fees it falls from 0.437 to 0.418, which is within noise.
2. **Roll fee on contracts closed or reversed on the roll day.** These were charged a roll fee, but a trader who knows at the close that the position will be closed wouldn't roll it. Only carried contracts pay now. Effect: about 0.01–0.02% a year.
3. **No guard for zero volatility.** A position would have been infinite. The engine now stops with a message. The smallest volatility in the data is 0.42% (YTC), so this doesn't change any result.

**Checked and fine:**
- **Timing across time zones.** Sizes use yesterday's equity, which includes the US close (about 21:00 UTC). The next trades are at Sydney's open (about 21:30–22:30 UTC) and Tokyo's open (00:00 UTC), both after it. Each instrument's own signal, volatility and price come from its own previous close.
- **Exposure.** Gross notional is 1.7× equity at the median, 2.4× at most. YTC and the JGB make up a third of the notional because of their very low % volatility, but not of the risk, which is sized to the same 15%/N as every other instrument.
- **P&L, currencies, holidays, fees and order counts:** confirmed by the toy example and the bookkeeping checks.

**Known limitations, not bugs:**
- On a roll day, the size uses the old contract's price; the new contract's price isn't in the data before the open. The two prices differ by about 0.1% at the median and by −1.4% to +2.1% for the middle 80%.
- Fills at the open on thin contracts, how the fees are meant to be read, and `RoRLog` vs. price changes are open questions for smn.
- An instrument whose data ended before the others' would keep its last position and stay in N, because a signal stays in force until a new one arrives and nothing trades without a price. It doesn't arise here: every instrument in `data_2.csv` trades until the end (checked in the review). New data with an instrument that ends early would need an exit rule.

#### Results on 2013–2022 (scored from 15 Apr 2014, when all instruments are active)

Annualised with √252, as `tests/test_engine.R` prints them (before D = 260 was decided). Each "Paper + …" row changes one setting of the paper preset. The D = 260 numbers, and the ladder that adds the settings one after another, are under `run.R` below.

| Run | Long-only | TSMOM | MACD |
|---|---|---|---|
| Paper preset | 0.359 | 1.075 | 1.044 |
| Paper + whole contracts | 0.356 | 1.079 | 1.039 |
| Paper + 10% bracket | 0.360 | 1.066 | 1.038 |
| Paper + trade at the open | 0.361 | 1.037 | 1.069 |
| Paper + fees | 0.023 | 0.366 | 0.514 |
| smn preset without fees | 0.364 | 1.039 | 1.058 |
| **smn preset** | **0.111** | **0.418** | **0.594** |

**Reading:** whole contracts, the bracket and trading at the open each change the Sharpe ratio by at most 0.04. **The fees are what matter.**
- In the smn preset, TSMOM earns about 4.1% a year before costs.
- It pays 1.6% a year in trading fees and 0.9% a year in roll fees.
- Its volatility is 4.0% a year.

How smn's fee columns are meant to be read (open question) therefore decides how the strategies look after costs.

#### How the engine relates to the docs (mapping agreed by the team, 2026-12-04)

**1. Not deviations: the supervisor's notes replace these parts of the Word doc**

| Word doc | Engine | Supervisor's note |
|---|---|---|
| `ATRFactor = max(ATR10, ATR20, ATR200, MinATR)` as the size driver | The model's weight w (σ = 60-day exponentially weighted volatility) | "you do not need ... the ATR as the volatility measure ... as you will receive the weights from the model" |
| `StopLong`, `StopShort`, `dstopws = [4,6,8]`, "exit signals based on stop loss limit" | Left out | "you will not need to calculate the stop-loss logic" |
| `LongCond` / `ShortCond` (enter or exit) | `Signal` ∈ [−1, 1]; size ∝ \|Signal\| | The weights come from the model, and the paper's models output a size (tanh), not only a direction |
| — | Built in R by us; PMwR not used | "build the backtester by yourself in R". PMwR's documentation was offered as optional guidance ("you could look at"). |

**2. Real deviations: we do something different from what the docs say**

| Word doc | Engine | Why |
|---|---|---|
| Adjustment orders when "ATR increases as ATRFactor / ATRFactorOpen" moves outside `size_change_bracket` | Adjustment when the size the model asks for (contracts per USD of equity) has moved more than `size_change_bracket` since the last sizing (`SizeOpen`), in both directions | ATR is the risk of one contract in price points. Our equivalent is σ × `UnadjustedClose`, so the trigger reacts to volatility *and* price moves, as the doc's does. It also reacts to signal changes, which the doc doesn't have. It is two-sided because a continuous signal (MACD, LSTM) must be able to grow as well as shrink. As in the doc, equity changes alone don't trigger an adjustment. For long-only and TSMOM (Signal ±1, N constant), it is the doc's rule with σ × price in place of ATR. *(Corrected in the review: the first version ignored price moves.)* |
| `ddir = [2,3]`: separate long-only and short-only runs | Default `ddir = 1`: one long-short book | The paper's strategies and the models are one long-short book with shared equity. The long/short split stays visible through `LongPLCum` and `ShortPLCum`. `ddir = 2` or `3` remain available if smn wants separate books. |
| `Heat` (most likely the risk to the stops) | Σ \|NotionalUSD\| × σ / TotalEquity: the portfolio's volatility if all instruments moved together | Without stops the doc's meaning doesn't apply. Marked as our definition; ask smn. |
| Trades at the open (the doc's P&L cases use the open) | Paper preset trades at the previous close, with fractions and no fees | Only to check the engine against the paper's theoretical returns. The reported results use the smn preset, which trades at the open as the doc does. |

**3. Gray zone: follows from the supervisor's reasoning but isn't named in the notes (to confirm with the supervisor)**

| Word doc | Engine | Why |
|---|---|---|
| `MarketWeight = 0.1/max(3, # correlations > 0.66)` | The paper's 1/N inside w | "You will receive the weights from the model": the paper's weights are equal. The doc also leaves open the window, the frequency and whether an instrument's correlation with itself counts. Measured on 2013–2022 (self not counted): with daily returns no instrument is reduced; with weekly returns 5 bond futures are (EBL, CGB, FOA, FLG, TY). A possible later extension. |
| `MinATR` (part of `ATRFactor`), which acts as a floor for currencies and bonds | No floor by default; `vol_floor` setting for a sensitivity check | It belongs to the ATR measure the supervisor dropped. Used as a floor on σ, it would override the model's size for MXN on 86% of days. The protection it gives for near-zero volatility (JGB under yield-curve control) is lost, so this stays a question for smn. |
| `CountLong/Short`, `CountLong/ShortEntry`, `CountLong/ShortTrade`, `count_lim`, the "days after exit order" resets, the `OrderExit` fix for days followed by a holiday | Left out | They manage stops and rule-based re-entry. With stops gone and entries coming from the model, they have nothing to do. They would be the most error-prone part of the code. |

**4. Gaps: the docs don't say, so we chose**

| Topic | Choice |
|---|---|
| Fees and rolls (not in the Word doc; data_1 has `Fees_Trade`, `Fees_Roll`) | Trading fee per contract traded; roll fee per contract carried into the new contract on a roll day (a change of `DeliveryMonth`). Questions for smn are open. |
| Rounding of `Lots` | Whole contracts in the smn preset |
| Value of `size_change_bracket` | 10% (decided; see "Decision" above) |
| Value of `InitialEquity` | $100m (decided by the team) |
| Equity at or below zero | Stop and report |
| When an instrument starts | Option B, same day for all strategies (see `R/benchmarks.R`) |

**5. Following the doc, with a consequence:** P&L comes from price changes (Open, Close), as in the Word doc's P&L cases, not from smn's `RoRLog`. On roll days the two differ slightly. On 2013–2022 this moves benchmark Sharpe ratios by up to 0.03.

### `R/metrics.R`: performance numbers for one backtest

**Purpose:** turn one backtest (`bt`) into the numbers we report:
- the paper's tables, so we can compare with the paper;
- the real-life view smn cares about: costs, trading, exposure, and where the P&L comes from;
- how uncertain each number is.

Comparing strategies, tables and plots are done in `R/report.R`, called by `run.R` (next section).

**Status:** built and tested. 39 checks pass (`tests/test_metrics.R`). It takes 0.05 s per backtest.

```r
perf <- performance(bt, mkt)                 # default scoring period, D = 260
perf <- performance(bt, mkt, from = "2019-01-01", to = "2022-12-31")   # e.g. a model's test period
sharpe_difference(r1, r2)                    # is strategy 1 really better than strategy 2?
```

**Output** (`perf`):

| Part | Contents |
|---|---|
| `paper` | The paper's metrics. One row `raw`, plus a row `rescaled` for the paper preset. |
| `real_life` | Return and Sharpe ratio before and after fees; trading and roll fees (% of equity a year); fees as a share of P&L; entries, exits and adjustments a year; turnover (traded notional ÷ equity a year); average holding period; gross and net exposure; long and short position counts; `Heat`; long and short contributions |
| `costs_bps`, `break_even_bps` | Sharpe ratio when trading costs 0–10 basis points of traded notional, instead of smn's fees, as in the paper's Section VI; and the cost at which the return falls to zero |
| `by_year` | Return (before and after fees), fees, volatility, Sharpe and MDD for each calendar year |
| `by_group`, `by_instrument` | Contribution to the annual return (before and after fees), fees, Sharpe of the contribution, share of the P&L; for instruments also the share of days long and short. Groups are data_1's 7 asset classes, 8 instruments each: Bonds, Crops, Currencies, Energy, Indices, Metals, Softs. |
| `daily` | Date, return, return before fees, rescaled return, equity, drawdown, turnover |

**The paper's metrics** (Exhibits 2 and 3):

| Metric | Definition |
|---|---|
| E[Return] | mean daily return × D |
| Vol. | standard deviation of daily returns × √D |
| Downside deviation | √(mean of min(r, 0)²) × √D |
| MDD | largest fall of the compounded equity curve from its peak |
| Sharpe / Sortino / Calmar | E[Return] ÷ Vol. / downside deviation / MDD |
| Sharpe standard error | √(D × (1 + Sharpe² / 2D) / days) (Lo 2002), about 1/√years; reported with a 95% range |
| % positive days | share of days with a return above 0 |
| Ave. P / Ave. L | average gain on up days ÷ average loss on down days |

These match the paper's tables, e.g. Long Only 0.039 / 0.052 = 0.75 ≈ its Sharpe of 0.738.

**Scoring period:** by default, from the first day on which every instrument trading in the first 5 days of the data has a signal, to the end of the data.
- On the cut that's 15 Apr 2014 (all 56 instruments). On the full file it's 12 Apr 1996 (the 41 instruments present in the first days of 1995; the other 15 join later: one later in 1995, the rest between 1997 and 2012).
- *Why:* during the ramp-up only a few instruments are active (2, 2, 5, 6, 9, … on the cut). With 1/N sizing the portfolio is then concentrated and moves about twice as much as normal. Those 19 days alone moved long-only's Sharpe ratio on the cut from 0.333 to 0.417.
- `from` / `to` override the default, e.g. for a model's test period.

**Is a difference real?** `sharpe_difference(r1, r2)` gives the difference between two Sharpe ratios and its standard error (Jobson–Korkie with Memmel's correction).
- Strategies tested on the same days share much of their luck, so the comparison is much sharper than the separate errors suggest.
- Example: TSMOM vs MACD on the cut. The difference is 0.03, the correlation 0.77, the error ±0.23 instead of ±0.48. We can't tell them apart.

#### Decision: D = 260 days a year (to discuss with smn)

**What it is:** annual numbers are made from daily ones (return × D, volatility × √D, Sharpe × √D). D should be the number of days with a return in a year.

**Measured on the full `data_2.csv`:** our calendar, the days on which any of the 56 markets trades, has 260.2 days a year on average over 1995–2023. Every year has between 259 and 262. It contains almost every weekday; on average it misses 0.7 a year, the days when no market trades at all (e.g. Christmas). On a US holiday the portfolio still makes or loses money in the markets that are open, so those days count.

**Why 260:**
- It's correct for our data: the annual return is what the portfolio actually earned in an average year.
- It follows one rule throughout: each series is annualised with its own number of days a year. An instrument trades about 252 days, so its volatility in `indicators.R` uses √252. The portfolio has about 260.
- It's fixed rather than recomputed for every period, because the count barely varies (±1 day), and a fixed number keeps every result comparable.

**What it changes:** compared with the usual 252, our Sharpe ratios and volatilities are 1.6% higher and annual returns 3% higher. The ranking of strategies doesn't change, because every strategy gets the same factor. The difference is small next to the uncertainty of a Sharpe ratio (±0.34 on the cut).

**Pro / contra:**
- Pro: correct for our calendar, and consistent.
- Contra: differs from the 252 convention, which the paper most likely used (it doesn't say) and smn's reports may use.

**Open with smn:** which number they use. Switching is one setting, `performance(..., D = 252)`.

#### Decision: raw returns are the main result; the paper's rescaled view only for the paper preset (to discuss with smn)

**The problem the rescaled view solves:** each instrument targets 15% volatility, but the portfolio averages 56 instruments that don't move together. Its volatility is much lower and differs by strategy (on the cut: long-only 4.6%, TSMOM 4.0%, MACD 2.7%). So raw returns and drawdowns aren't comparable across strategies. The paper therefore adds a second table (Exhibit 3) where every strategy is brought to 15% portfolio volatility.

**How:** the paper only says "an additional layer of volatility scaling … at the portfolio level". There are two possible readings:
- **A. One fixed multiplier, after the fact.** Return, volatility and drawdown scale; the Sharpe ratio doesn't change.
- **B. A daily rule.** Each day, leverage = 15% ÷ the portfolio's volatility measured up to yesterday (60-day exponentially weighted, as for the instruments). This is a real trading rule (more exposure after calm periods, less after turbulent ones), and it changes the Sharpe ratio.

**The paper's numbers fit B.** Tested on the full `data_2.csv` over roughly the paper's period (paper preset, 1996–2015, D = 260):

| | TSMOM Vol. | TSMOM Downside | TSMOM Sharpe | MACD Sharpe | Long-only Sharpe |
|---|---|---|---|---|---|
| Ours: raw → B | 4.2% → **15.4%** | → **10.2%** | 1.38 → 1.69 | 1.18 → 1.47 | 0.56 → 0.57 |
| Ours: A (fixed multiplier) | 15.0% | 10.2% | 1.38 (unchanged) | 1.18 (unchanged) | 0.56 (unchanged) |
| **Paper: raw → rescaled** (1995–2015) | 4.6% → **15.4%** | → **10.2%** | 1.19 → 1.39 | 0.98 → 1.11 | 0.74 → 0.76 |

B reproduces the paper's volatility and downside deviation exactly (TSMOM shown), and the same pattern: large Sharpe gains for the trend strategies, almost none for long-only. A can't change the Sharpe ratio at all.

**The decision:**
1. **Raw returns are the main result,** for every strategy and both presets: they are what the strategy actually does.
2. **The rescaled view (B) is shown only for the paper preset,** labelled "the paper's Exhibit 3 view, our interpretation". It's exact there, because the paper preset has no fees or rounding. It starts once 60 days of returns exist (11 Jun 2014 on the cut instead of 15 Apr).
3. **No rescaled view for the smn preset.**
   - B means a lot of extra leverage: median 3.6–6×, up to 11× on the cut. Applied to returns, it ignores that more leverage means more contracts, more fees and different rounding.
   - B also isn't neutral: the daily rule raises the Sharpe ratio by itself (+0.14 for TSMOM on the cut, measured on the same days). A rescaled Sharpe ratio therefore mixes the model's skill with this extra layer.
   - If smn wants results at a given risk level, the right tool is the engine's `Leverage` setting (e.g. about 3.75 runs TSMOM at about 15%), with real contracts and fees. A daily portfolio-level rule could be added to the engine later.

**Open with smn:**
- Is B how they read the paper?
- Do they use a portfolio-level volatility target in real trading, and at what level?
- Should the smn preset run at a target volatility (via `Leverage`)?

#### Trading costs in basis points: a cross-check with the paper

Independent of how smn's fee columns are meant, `costs_bps` shows the Sharpe ratio when each unit of traded notional costs 0–10 basis points, and `break_even_bps` the cost at which the return falls to zero.

On 1996–2015 (paper preset) our break-even costs are 28.5 bp for TSMOM, 32.8 bp for MACD and 40.9 bp for long-only. The paper's Exhibit 8 (10 bp) implies about 26, 28 and 58 bp: there, TSMOM's Sharpe ratio falls from 1.39 to 0.86, so it would reach zero at about 10 / (1 − 0.86/1.39) ≈ 26 bp. So our benchmarks' sensitivity to trading costs is in line with the paper's.

On the cut, in the smn preset: TSMOM turns over 24× its equity a year, and its break-even is 17.5 bp.

#### How it's checked (`tests/test_metrics.R`, 39 checks, all pass)

1. **Every paper metric on a five-day series worked out by hand.** The calculation is written in the test file. A loss on the first day counts in the drawdown.
2. **A fixed multiplier** leaves Sharpe, Sortino, % positive and Ave. P / Ave. L unchanged, and scales return and volatility.
3. **Rescaling uses only the past:**
   - changing later returns changes nothing earlier;
   - day t uses the volatility estimated up to day t − 1;
   - it starts after 60 days of returns.
4. **Paired comparison:** a strategy against itself gives 0 with no uncertainty, and A vs B = −(B vs A).
5. **Real data:**
   - scoring starts on 15 Apr 2014 on the cut;
   - with D = 252 it reproduces the engine reference numbers (0.359 / 1.075 / 1.044), and D = 260 scales them by √(260/252);
   - the rescaled volatility is 15.5–15.6%;
   - the smn preset has no rescaled view;
   - returns before fees − fees = returns;
   - long + short = total;
   - asset classes add up to the portfolio, and instruments to their class;
   - 0 bp costs give the Sharpe ratio before fees, and the break-even cost leaves a zero return;
   - `from` / `to` are respected.

#### Results on the cut (2013–2022, D = 260)

The paper's metrics, paper preset:

| Strategy | View | E[Return] | Vol. | Downside | MDD | Sharpe | Sortino | Calmar | % positive | Ave. P / Ave. L |
|---|---|---|---|---|---|---|---|---|---|---|
| Long-only | raw | 1.7% | 4.6% | 3.3% | 14.9% | 0.365 | 0.50 | 0.11 | 53.1% | 0.94 |
| Long-only | rescaled | 5.7% | 15.5% | 11.2% | 45.6% | 0.370 | 0.51 | 0.13 | 53.2% | 0.94 |
| TSMOM | raw | 4.4% | 4.0% | 2.8% | 5.8% | 1.092 | 1.57 | 0.76 | 54.6% | 1.00 |
| TSMOM | rescaled | 18.8% | 15.6% | 10.8% | 20.1% | 1.202 | 1.74 | 0.94 | 54.5% | 1.02 |
| MACD | raw | 2.9% | 2.7% | 1.9% | 5.3% | 1.060 | 1.54 | 0.54 | 54.2% | 1.01 |
| MACD | rescaled | 18.6% | 15.6% | 10.6% | 26.0% | 1.192 | 1.75 | 0.72 | 54.1% | 1.04 |

Real-life view, smn preset:

| Strategy | Return | Before fees | Sharpe | Before fees | Trading fees | Roll fees | Turnover | Holding days | Gross exposure | Break-even |
|---|---|---|---|---|---|---|---|---|---|---|
| Long-only | 0.5% | 1.7% | 0.11 | 0.37 | 0.27% | 0.90% | 3.2× | 1,890 | 1.67× | 53 bp |
| TSMOM | 1.7% | 4.2% | 0.42 | 1.05 | 1.62% | 0.88% | 24.1× | 45 | 1.67× | 17.5 bp |
| MACD | 1.6% | 2.9% | 0.60 | 1.08 | 0.76% | 0.51% | 10.1× | 68 | 0.94× | 28.6 bp |

### `run.R` and `R/report.R`: run everything and compare the strategies

**Purpose:** one command goes from smn's CSV files to every table and chart we report. Every strategy is compared on the same days. `run.R` is the recipe: settings at the top, then the steps. The functions it uses for tables, charts and the report page are in `R/report.R`.

**Status:** built and tested. 27 checks pass (`tests/test_run.R`). A run takes about 30 s on the full history.

```
Rscript run.R                            # full history (data_2.csv), scored 1996-2022
Rscript run.R from=2014-04-15            # scored on the same days as the old 2013-2022 cut
Rscript run.R from=2005-01-01 to=2015-12-31 ladder=false
Rscript run.R final=true                 # the final evaluation only: 2023-2024 included
```

In RStudio: change the settings at the top of `run.R` and source it. Then open `output/<data name>/report.html`.

| Setting | Default | What it does |
|---|---|---|
| `DATA`, `SPECS` | `data_2.csv`, `data_1.csv` | The data files |
| `FROM`, `TO` | not set | Limit the scored period. `FROM` can only move the start later (see decision 2) |
| `SIGNALS` | `signals/` | Folder with extra strategies: our models |
| `LADDER` | on | Also run the paper → smn steps |
| `FINAL` | off | On only for the final evaluation: also score 2023–2024 |
| `OUT` | `output/<data name>/` | Output folder (`_final` added for the final evaluation) |

**Steps:**
1. Load the data and compute the indicators.
2. Collect the strategies: the 3 benchmarks, plus every CSV file in `signals/`.
3. Backtest each strategy in both presets.
4. Find the common period.
5. Compute the metrics: `performance()`, the paper's metrics at 10 bp, and the ladder.
6. Write the tables, the charts and the report page.

**The output folder:**

```
output/
├── data_2/                  one folder per data file; each run replaces it
│   ├── report.html          open this first: summary, all charts and tables on one page
│   │                        (a single file, charts included, so it can be emailed)
│   ├── charts/              9 PNG charts, for slides
│   ├── tables/              11 CSV tables with full precision (open in Excel)
│   ├── run_info.txt         what was run: data, period, settings, software, run time
│   └── performance.rds      every metric, for further work in R: readRDS() (not uploaded: 6 MB)
└── data_2_final/            only after the final evaluation
```

The report page has five parts:
- **At a glance:** one row per strategy, and which differences are clear.
- **Charts.**
- **Tables.**
- **How to read this.**
- **The files:** with the run info.

| Chart | What it shows | Paper |
|---|---|---|
| `01_growth.png` | Growth of 1, raw returns, log scale; paper and smn preset side by side | — |
| `02_growth_rescaled.png` | The same at 15% volatility (paper preset) | Exhibit 4 |
| `03_drawdowns.png` | Drawdowns, one panel per strategy and preset; the deepest point labelled | — |
| `04_sharpe.png` | Sharpe ratio with its 95% range: paper, paper rescaled, smn | — |
| `05_sharpe_differences.png` | Every pair of strategies: the difference and its 95% range; dark = clear, gray = not | — |
| `06_sharpe_by_year.png` | Heatmap of the Sharpe ratio per strategy and year | — |
| `07_costs.png` | Sharpe ratio at 0–10 bp trading costs, on both presets' positions | Exhibit 7 |
| `08_asset_classes.png` | Each asset class's contribution to the annual return, after fees | — |
| `09_ladder.png` | Sharpe ratio from the paper preset to the smn preset, one trading rule at a time | — |

| Table | Contents | Paper |
|---|---|---|
| `01_summary.csv` | One row per strategy: the headline numbers | — |
| `02_paper_metrics.csv` | The paper's metrics, raw, both presets | Exhibit 2 |
| `03_paper_metrics_rescaled.csv` | The same, rescaled (paper preset) | Exhibit 3 |
| `04_paper_metrics_10bp.csv` | The same at 10 bp trading costs, raw and rescaled | Exhibit 8 |
| `05_sharpe_differences.csv` | Every pair: difference, standard error, 95% range, correlation, clear or not | — |
| `06_real_life.csv` | Fees, orders, turnover, holding period, exposure, Heat, long vs short, break-even cost | Exhibit 6 |
| `07_costs.csv` | Sharpe ratio at 0–10 bp, break-even cost | Exhibit 7 |
| `08_ladder.csv` | Each step from paper to smn: return, volatility, MDD, Sharpe, fees, turnover, orders | — |
| `09_by_year.csv`, `10_by_group.csv`, `11_by_instrument.csv` | The breakdowns from `performance()` | — |

#### Decisions and why

1. **Our models come in as signal files** (team decision). Each model writes `Date, Symbol, Signal` into `signals/`, the same format as the benchmarks; `signals/README.md` explains it.
   - It works whatever the LSTM is trained in.
   - Training (hours) stays separate from backtesting (seconds).
   - The file is exactly what gets traded.
   - The engine's checks run when the file is read; a bad file stops the run with the file's name.
   - A model must cover the same instruments as the benchmarks (methodology rule 5), with `Signal = 0` where it has no view. A file that never gives a signal for an instrument trading at the start of the data is refused, naming the instrument; so is an empty file. *(Added in the review: both used to stop with a message that suggested `FROM`, which can't help.)*
   - Not caught yet: a model that leaves out an instrument that joins later (15 on the full file, none on the cut). A possible check, to be agreed: compare each strategy's number of instruments (N) with the benchmarks' on the scored days.
2. **Every strategy is scored on the same days** (team decision).
   - The start is the latest of the strategies' own default starts; the end is the earliest last signal date.
   - A model file that covers only its test period therefore sets the period for the benchmarks too.
   - `FROM` / `TO` can only shorten the period. A `FROM` before a strategy's start would score days on which it isn't fully invested.
   - The rescaled table starts once every strategy has 60 days of returns.
3. **The ladder adds smn's trading rules one at a time, each keeping the ones before** (team decision to include it).
   - The order is whole contracts, 10% bracket, open fills, fees.
   - Fees come last, because what they cost depends on how much the other rules trade.
   - The last step is exactly the smn preset (checked).
   - *Different from the engine's table above,* which changes one setting at a time starting from the paper preset.
4. **2023–2024 stays out unless `final=true`** (methodology rule 2).
   - By default, scoring stops on 31 Dec 2022 whatever the data file contains.
   - The final evaluation writes to a separate folder (`output/data_2_final/`), so the development results stay as they are.
   - The report says which mode it is in.
5. **The comparison, charts and report page are in `R/report.R`, not in `run.R`.** *Deviation from the proposal, which named only `run.R`.*
   - `run.R` stays a short recipe (about 150 lines) that anyone can read and change.
   - The roughly 700 lines of table, chart and HTML code live with the other function files in `R/`. This follows the rule that `R/` files define functions and `run.R` runs them.
   - The test can call those functions directly.
6. **One self-contained report page, plus the separate files.**
   - `report.html` opens in any browser and carries its charts inside, so a single file can be sent to the supervisor.
   - The PNGs are for slides; the CSVs are for checking numbers or for Excel.
   - No Excel workbook: the CSVs open in Excel, and a workbook would be a second copy to keep in step.
7. **One fixed colour per strategy in every chart.**
   - The colours come from a colour-blind-checked palette, used in its fixed order. The benchmarks are always blue, orange and green; signal files get the next colours, in alphabetical order.
   - At most 8 strategies per run, because a ninth colour couldn't be told apart.
   - Labels are in black next to a coloured dot, never in the series colour.
   - Uncertainty is shown wherever a Sharpe ratio is (ranges, the "clear?" column).
8. **The output folder is replaced on each run, with safeguards.**
   - Replacing it means no old chart or table survives from an earlier run.
   - `run.R` refuses to clear a folder it didn't make (no `run_info.txt`), the project folder, or anything above it.

#### How it's checked (`tests/test_run.R`, 27 checks, all pass)

The test runs `run.R` with its defaults (all of `data_2.csv`) into a temporary folder, with a signal file that is an exact copy of TSMOM. The checks of single functions use the 2013–2022 window. It takes about a minute.
1. **The run:**
   - it finishes;
   - all 23 files are written and not empty;
   - `report.html` contains all 9 charts.
2. **The numbers:**
   - the benchmarks reproduce the reference numbers on 1996–2022 (paper preset 0.620 / 1.221 / 1.084, smn preset 0.265 / 0.415 / 0.500);
   - every row of a table covers the same days, and scoring ends on 30 Dec 2022 although the data runs to 2024 (2023–2024 held out);
   - the copy of TSMOM gives exactly TSMOM's numbers, a difference of 0 and no uncertainty;
   - 6 pairs × 2 presets are compared;
   - the ladder starts at the paper preset and ends at the smn preset;
   - the 10 bp table agrees with the cost table;
   - the summary agrees with the detailed tables;
   - `run_info.txt` names the signal file.
3. **Refusals:**
   - a bad signal file stops the run, names the file and writes nothing;
   - a model that leaves out an instrument is refused, naming the model and the instrument; an empty file is refused with its name;
   - a foreign folder, the project folder and the folder above it are not cleared;
   - unknown command-line settings are refused.
4. **The common period:**
   - one strategy alone is scored from its default start to the end of the data;
   - a later-starting strategy moves the start, and an earlier-ending one moves the end;
   - an early `FROM` can't move the start back; a later `FROM` and `TO` are used;
   - 2023–2024 stays out unless `final`.
5. **Names and colours:**
   - a file named like a benchmark is refused;
   - more than 8 strategies are refused;
   - the benchmarks keep their colours when a model is added.

#### Results (D = 260)

| Benchmark | Sharpe, paper preset | Sharpe, paper rescaled | Sharpe, smn before fees | Sharpe, smn preset | Turnover, smn | Break-even cost, smn |
|---|---|---|---|---|---|---|
| **Full history, 1996–2022** (6,953 days) | | | | | | |
| Long only | 0.62 | 0.64 | 0.61 | 0.26 | 2.7× | 108 bp |
| TSMOM | 1.22 | 1.47 | 1.19 | 0.41 | 18.8× | 26 bp |
| MACD | 1.08 | 1.31 | 1.10 | 0.50 | 8.9× | 35 bp |
| **2014–2022, the cut's days** (2,271 days; `from=2014-04-15`) | | | | | | |
| Long only | 0.36 | 0.37 | 0.37 | 0.12 | 3.2× | 53 bp |
| TSMOM | 1.09 | 1.25 | 1.05 | 0.42 | 24.1× | 17.4 bp |
| MACD | 1.06 | 1.22 | 1.08 | 0.61 | 10.1× | 28.8 bp |

What the comparison shows:
- **Only one difference is clear,** on the full history: TSMOM beats long-only in the paper preset, by +0.60 (95% range 0.08 to 1.12).
  - After smn's fees, the three benchmarks can't be told apart even over 27 years.
  - On 2014–2022 (8.7 years) no difference is clear.
  - TSMOM and MACD move together (correlation 0.73–0.77), which makes their comparison sharper (standard error 0.14 on the full history, against about 0.27 for the pairs with long-only) but still not clear.
- **Fees cause almost all of the gap between the paper's numbers and smn's** (the ladder, full history):
  - whole contracts, the 10% bracket and open fills change Sharpe ratios by at most ±0.04;
  - smn's fees take TSMOM from 1.19 to 0.41, MACD from 1.10 to 0.50 and long-only from 0.61 to 0.26.
  - This makes the fee question for smn the most important open item.

---

## Planned files (not built yet)

Each new file is proposed first (what it calculates and why) and built only after the team agrees.

### `tests/`

`tests/` uses a small runner of its own (testthat isn't installed); run each file with `Rscript tests/<file>.R`. Done: `test_engine.R`, `test_metrics.R` and `test_run.R`. Still to do: the indicators against the pandas reference (now `validation/reference_indicators.py`).

### The models

The linear model and the LSTM. Whatever they are written in, each writes its positions as a signal file into `signals/` (see `signals/README.md`), and `run.R` compares them with the benchmarks.

---

## Methodology rules

1. **No look-ahead.**
   - Trade one day after the signal, with the shift done only in the engine.
   - Never use `Close` levels.
   - Anything fitted (model weights, hyperparameters, caps, input scaling) uses training data only.
   - The validation set is the last 10% of each training block, by time, never shuffled.
2. **Keep 2023–2024 untouched** until the final evaluation, and run it once.
3. **Extreme days stay in the P&L.** Cap model inputs only.
4. **Holidays:** indicators use each instrument's own trading days, positions are held through holidays, and N counts all active instruments.
5. **Same conditions for every strategy:** same engine, sizing and costs, over the same dates.
6. **Small differences aren't real.** A 5-year Sharpe ratio is uncertain by about ±0.45. Train the LSTM with several random seeds and report the average and spread.
7. **Annualising:** each series uses its own number of days a year. Each instrument's volatility uses √252; portfolio results use D = 260, our calendar's days a year (see `R/metrics.R`).

## Open decisions and questions for smn

| Topic | Options / question | Current lean |
|---|---|---|
| Days per year for annual numbers | We use D = 260: our calendar has 259–262 days every year (260.2 on average over 1995–2023). The convention, and probably the paper, uses 252. Compared with 252, Sharpe ratios are 1.6% higher and returns 3% higher; rankings don't change. | **Decided: 260** (reasons under `R/metrics.R`). Ask smn which number they use; switching is one setting. |
| The paper's "rescaled" results and a portfolio volatility target | The paper doesn't say how it rescales. Our reading (B: daily leverage = 15% ÷ yesterday's portfolio volatility) reproduces its volatility and downside deviation exactly on 1996–2015. B is extra leverage (median 3.6–6×) and raises the Sharpe ratio by itself. | **Decided: raw is the main result; B only for the paper preset.** Ask smn: is B how they read the paper? Do they use a portfolio volatility target in real trading, and at what level? Should the smn preset run at a target volatility via `Leverage`? |
| Minimum volatility (floor) | None (pure paper), a flat %, or per instrument from `MinATR` | **None by default**: the supervisor dropped ATR and the weights come from the model. `vol_floor` exists for a sensitivity check. Ask smn whether they want the `MinATR` protection (e.g. for the JGB under yield-curve control). |
| Engine items in the gray zone | `MarketWeight` replaced by 1/N; stop and re-entry counters left out (see `R/engine.R`) | Confirm with the supervisor |
| `Heat` | Without stops, we define it as Σ \|NotionalUSD\| × σ / TotalEquity | Ask smn what they mean by it |
| `size_change_bracket` | The Word doc gives no value | **Decided: 10%** (reasons under `R/engine.R`). Ask smn which value they use. |
| `ddir` | The Word doc lists 2 and 3 (separate long-only and short-only runs) | 1 (one long-short book); ask smn if they want the separate books |
| Starting equity | At $10m, 16 instruments hold fewer than 2 contracts (DAX about 0.55); at $100m the smallest is about 5.5 | **Decided: $100m.** Ask smn for their real fund size if it matters. |
| `Fees_Trade` / `Fees_Roll` | Per contract, per side, in the contract's currency? Does the roll fee cover both legs? Do they include slippage? **This changes the conclusions.** The engine charges them as "per contract traded" and "per contract held at a roll". In the smn preset on the cut, TSMOM then earns 4.2% a year before costs and pays 1.6% in trading fees and 0.9% in roll fees. Its Sharpe ratio falls from 1.05 to 0.42 (D = 260). Over 1996–2022, fees explain almost all of the gap between the paper preset and the smn preset (the ladder under `run.R`). The biggest payers are rubber, MXN, GBP ($233 per contract), cheese and emissions. | Ask smn urgently (slide 8, Q1) |
| Returns on roll days | `RoRLog` and the back-adjusted price change disagree on roll days (see "Facts about the data"). The engine needs prices (it trades at the open), so it uses price changes. | Ask smn which one matches the P&L they would book |
| `CrossRate` | Rough constants: 1 for EUR, GBP, CHF, CAD, AUD and PLN; 200 for JPY | Fine for P&L if used consistently; affects fees and rounding |
| NDF fees and point values | USD/IDR, USD/KRW and USD/TWD look like different units (fees 6.356, 0.00976; point value 1) | Ask smn |
| Fills on illiquid contracts | CS1, FBQ, ST2 and TT1 often have no real open | Ask smn: open or close? |
| Capping extreme returns | Model inputs only? | Off for engine and benchmarks; model team decides |
| "smn benchmark" (slide 6) | Which strategy is it? If it's ATR-based, `mkt$atr*` is ready | Ask smn |
| When an instrument joins each strategy | A: each strategy as soon as its own inputs exist (long-only after 60 days, MACD after ~315). B: the same day for all strategies, once all indicators exist. Identical on the cut. On the full file, late-starting instruments join long-only about a year earlier under A (long-only Sharpe 0.613 under A vs 0.586 under B). | **Chosen: B (provisional).** Discuss with smn whether they'd also like the benchmarks as standalone strategies (A). Full reasoning under `R/benchmarks.R`. |

## Reference numbers (for checking the code)

**The engine** on 2013–2022, scored from 15 Apr 2014. The paper preset uses no volatility floor and P&L from price changes. These Sharpe ratios are annualised with √252, as printed by `tests/test_engine.R`. With D = 260 (`R/metrics.R`) they are 1.6% higher: paper preset 0.365 / 1.092 / 1.060, smn preset 0.113 / 0.424 / 0.603.

| Engine run | Long-only | TSMOM | MACD |
|---|---|---|---|
| **Paper preset** | **0.359** | **1.075** | **1.044** |
| **smn preset** (open fills, whole contracts, 10% bracket, fees) | **0.111** | **0.418** | **0.594** |

The paper preset differs from the older targets below for two reasons:
- It has no 1% floor.
- It uses price changes instead of `RoRLog`; the two differ on roll days.

With the 1% floor and `RoRLog`, the same calculation gives 0.333 / 1.091 / 1.069.

**`run.R`** (D = 260): the results tables under `run.R` above. Full history 1996–2022, paper preset: 0.62 / 1.22 / 1.08; smn preset: 0.26 / 0.41 / 0.50.

**The full `data_2.csv` against the paper** (paper preset, D = 260, from 12 Apr 1996). The paper used 88 contracts over 1995–2015, so close agreement isn't expected.

| | Long-only | TSMOM | MACD |
|---|---|---|---|
| Ours, raw, 1996–2015 | 0.561 | 1.376 | 1.175 |
| Ours, rescaled (B), 1996–2015 | 0.566 | 1.693 | 1.470 |
| Ours, raw, 1996–2024 | 0.606 | 1.158 | 0.982 |
| Paper, raw (Exhibit 2) | 0.738 | 1.192 | 0.976 |
| Paper, rescaled (Exhibit 3) | 0.759 | 1.392 | 1.111 |

Older reference calculations (long-only / TSMOM / MACD), with 15% volatility scaling and no costs:

| Setting | Data | Long-only | TSMOM | MACD |
|---|---|---|---|---|
| **Engine-style, 1% floor, scored once all starting instruments are active (engine paper-mode target)** | 2013–2022 | **0.333** | **1.091** | **1.069** |
| Same, instruments join all strategies on the same day (option B) | Full 1995–2024 | 0.586 | 1.156 | 0.990 |
| Same, each strategy starts each instrument as early as it can (option A) | Full 1995–2024 | 0.613 | 1.170 | 0.990 |
| *Superseded:* engine-style, 1% floor, including ramp-up days | 2013–2022 | 0.417 | 1.095 | 1.078 |
| *Superseded:* engine-style, no floor, including ramp-up days | 2013–2022 | 0.424 | 1.093 | 1.083 |
| *Superseded:* paper-style average (instruments trading that day), including ramp-up days | 2013–2022 | 0.395 | 1.136 | 1.184 |
| *Superseded:* paper-style average, including ramp-up days | Full 1995–2024 | 0.630 | 1.259 | 1.110 |

"Engine-style" means N = all active instruments and positions held over holidays. The superseded rows include the ramp-up days at the start (see `R/metrics.R`), when only a few instruments are active and the portfolio is concentrated.

The period selection for the cut (`validation/select_window.py`) used the paper-style average including ramp-up days. Every candidate window was affected the same way, but its exact numbers carry this distortion.

The paper itself (88 contracts, 1995–2015, raw signals) reports 0.738 / 1.192 / 0.976. Our numbers aren't expected to match: the data and the period are different.

---

## Log

**2026-12-04**
- Reviewed all project documents: the paper, the explainer, the engine outline, the backtesting hints, the presentation and the supervisor's notes.
- Profiled `data_2.csv`: 56 instruments, 1995–2024, `RoRLog` definition, additive back-adjustment, negative `Close` values.
- Chose the development period. First proposed 2005–2014; the team preferred a recent period, so 2013–2022 was chosen, at first as a separate file (since replaced by the 2013–2022 rows of `data_2.csv`).
- Agreed on the engine design:
  - signal files as the interface,
  - the engine does all sizing,
  - paper and realistic modes,
  - shared indicators,
  - N = all active instruments.
- Built `R/data.R`:
  - Measured efficiency: 0.04 s for a full loop over the cut. Growing results with `rbind` scales badly: 0.96 s for 1,000 days, 3.6 s for 2,000, 5.9 s for 2,604.
  - Switched to building every table from one index.
  - Added all remaining columns (ATR, CC, `delivery`, all of `data_1`) after checking how ATR and CC are defined.
- Checked the data's integrity, extreme days, roll-day consistency, holidays and contract sizes.
- Built `R/indicators.R`, verified it against pandas, and reproduced the benchmark reference numbers. Found the low-volatility issue (YTC, JGB) and opened the floor decision.
- Agreed working rule: each new file is proposed first and built after the team agrees.
- Created this README and the `validation/` folder.
- Proposed `R/benchmarks.R`. While checking when instruments should join each strategy:
  - Found the ramp-up distortion: in the first days only a few instruments are active, so the portfolio is concentrated.
  - Corrected the reference numbers to 0.333 / 1.091 / 1.069 (cut).
  - Opened the "when an instrument joins" decision (A vs B).
- Team chose B (same start for all strategies), provisionally, to be discussed with smn.
- Built `R/benchmarks.R` with the paper's three benchmarks only (long-only, TSMOM, MACD). All checks pass, and it reproduces the reference Sharpe ratios 0.333 / 1.091 / 1.069 end to end.
- Measurements for the engine proposal:
  - **Volatility floor:** a flat 1% binds mostly on YTC and JGB; smn's `MinATR` rule binds on MXN 86%, JGB 57%, YTC 35% and S&P 14% of days.
  - **Trading frequency:** whole contracts plus a 10% size threshold cut trading days from ~49% to ~8% (TSMOM).
  - **Fees:** at face value they are large (above).
  - **Correction:** `RoRLog` on roll days doesn't follow the new-contract formula, as stated earlier; the README is fixed.
- Re-read the Word doc and the supervisor's notes on it. Revised the engine design to follow the Word doc as closely as possible: its timing, order types, P&L cases and variable names. Position sizes come from the model's weights, and the stops are left out, as the supervisor said.
  - **The team agreed on the mapping.** All deviations are listed under `R/engine.R`.
  - Floor lean changed from `MinATR` to none by default.
  - Measured `MarketWeight` on 2013–2022: no instrument is reduced with daily returns; 5 bond futures are reduced with weekly returns.
- Decided: starting equity $100m; PMwR is not used. The engine is cross-checked against an independent one-line calculation instead.
- Measured the size-change bracket at 0/5/10/20/30% (see open decisions). It reduces trading without hurting the Sharpe ratio before fees.
- Team decided `size_change_bracket` = 10%. The reasons are recorded under `R/engine.R`.
- Built `R/engine.R` on the Word doc mapping, and `tests/test_engine.R` (35 checks, all pass).
  - The paper preset equals an independent one-line calculation to 10⁻¹².
  - Rule added while building: a signal stays in force until a new one arrives; 0 closes the position. This avoids trading on data gaps.
  - First results on the cut: paper preset 0.359 / 1.075 / 1.044; smn preset 0.118 / 0.437 / 0.613. The difference is almost entirely fees.
  - Found stale-price autocorrelation in thin markets (cheese, dairy, oats and others) while checking the look-ahead test.
- Reviewed the engine's logic line by line and tested every doubt on the data. Fixed three things:
  1. The adjustment trigger now includes price moves, as the Word doc's ATR does. The first version had mistranslated the doc.
  2. Roll fees are charged only on contracts carried into the new contract.
  3. Zero volatility is refused.
  - Confirmed: timing across time zones, exposure, and the bookkeeping.
  - Now 39 checks, all pass. smn preset: 0.111 / 0.418 / 0.594. The bracket table and the gold example were recomputed with the corrected engine.
- Proposed `R/metrics.R`. The team decided:
  - D = 260 days a year, after measuring the calendar on the full `data_2.csv`: 259–262 days every year.
  - Raw returns as the main result; the paper's rescaled view only for the paper preset.
  - Comparing strategies and plots go into `run.R` (briefly called `results.R`; the team kept the name `run.R`).
  - Both decisions are listed as questions for smn.
- Found how the paper must rescale, from its own numbers: daily leverage = 15% ÷ yesterday's portfolio volatility (B). On the full file over 1996–2015, B reproduces the paper's rescaled volatility (15.4%) and downside deviation (10.2%) exactly.
- Built `R/metrics.R` and `tests/test_metrics.R` (39 checks, all pass).
  - Cross-check with the paper: our break-even trading costs (TSMOM 28.5 bp, MACD 32.8 bp, 1996–2015) match what the paper's Exhibit 8 implies (about 26 and 28 bp).
- Proposed and built `run.R` (the team kept the name). The comparison, charts and report page are in `R/report.R`, so `run.R` stays a short recipe.
  - Models come in as signal files in `signals/`.
  - Every strategy is scored on the same days.
  - The ladder goes from the paper preset to the smn preset one rule at a time.
  - One output folder per data file: `report.html` (one file, charts inside), 9 charts, 11 tables, `run_info.txt`, `performance.rds`.
  - `tests/test_run.R`: 25 checks, all pass.
- Added `final=true` to `run.R`: by default, scoring stops on 31 Dec 2022 (methodology rule 2). The first full run had scored the benchmarks through Oct 2024; its output was deleted and rerun.
- Results:
  - Over 1996–2022, only TSMOM vs long-only (paper preset) is a clear difference.
  - After smn's fees, the benchmarks can't be told apart.
  - Fees explain almost all of the gap between the paper preset and the smn preset; the other trading rules move Sharpe ratios by at most ±0.04.
- Small change to `R/metrics.R`: `returns_before_fees()`, `daily_turnover()` and `returns_with_cost()` are now separate functions (`run.R` needs them for the 10 bp table). Same numbers; its 39 checks still pass.
- Reviewed the whole repository for bugs and inconsistencies, and the README against the code and the outputs.
  - **Fixed in the code:**
    - A model file that never gives a signal for an instrument trading at the start of the data, or an empty file, stopped `run.R` with a message suggesting `FROM`, which can't help, and without the file's name. Both are now refused with a clear message (model and instrument named).
    - The 2023 holdout date is one constant (`HOLDOUT_FROM` in `R/report.R`), used by `scoring_end()` and by `run.R`'s report line, instead of being written in two places.
    - The asset-class chart's "8 instruments per class" is now counted from the data instead of written in.
    - Comments: warm-up of `nret_n` (n + 1, but at least 60), where comparisons are done (`R/report.R`), the order of `data.R`'s header.
  - **Fixed in the README:** the engine tables computed with √252 are labelled as such; the note on who has seen 2023–2024 now lists every time the benchmarks were scored on it; the fee question uses D = 260 numbers; stale lines (a "fifth function", "`run.R` can save them", "start the engine in 2013", the expected engine size, "±0.27"); the warm-up of `nret_n`; test counts.
  - **Checked and fine:** no look-ahead in the indicators, the engine or the rescaling; the formulas (Lo, Memmel, downside deviation, break-even); every number in the README's `run.R` results against the current output; D = 260 (260.2 days a year over 1995–2023, 259–262 every year).
  - **Open, not changed:** a model that leaves out an instrument that joins later is not caught (a check is proposed under `run.R`); an instrument whose data ended early would keep its position (doesn't arise in `data_2.csv`).
  - `tests/test_run.R` now has 27 checks (two for the new refusals); all 39 + 39 + 27 pass. Both output folders were rerun.
- Made `data_2.csv` the only price file needed:
  - `run.R` runs on it by default (scored 1996–2022, 2023–2024 held out).
  - The tests take the 2013–2022 window from it with `load_market(..., start = "2013-01-01", end = "2022-12-31")`. This is exactly the data of the separate development file (checked), so every reference number stays the same. `tests/test_run.R` now runs `run.R` on the full history, which also checks end to end that scoring stops in 2022.
  - The separate development file is no longer used; the README now opens with which data files are needed.
  - All 39 + 39 + 27 checks pass.
- Put the code on GitHub: the code folders, `run.R` and this README. A `.gitignore` keeps smn's data and the project documents out.
- Added the results to the repository (`output/data_2/`, without the 6 MB `performance.rds`) and a "Results" section at the top of this README. The `run.R` results for 2014–2022 now come from `data_2.csv` (`from=2014-04-15`); the numbers barely change (e.g. smn preset 0.12 / 0.42 / 0.61) and the conclusions don't.
- Switched on GitHub Pages, so the report opens from a link: https://szaniszlo23.github.io/smn-ilab/output/data_2/report.html. It updates by itself whenever new results are pushed.
