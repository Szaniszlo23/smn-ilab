# data.R ---------------------------------------------------------------------
# Loads smn's two data files and returns ONE object, `mkt`, that every other
# file (indicators, benchmarks, engine, metrics) starts from.
#
#   mkt <- load_market("data_2.csv", "data_1.csv")                        # everything
#   mkt <- load_market("data_2.csv", "data_1.csv", end = "2022-12-31")    # 2023-2024 held out
#   mkt <- load_market("data_2.csv", "data_1.csv", start = "2013-01-01", end = "2022-12-31")
#                                                   # the 2013-2022 window (= the old cut file)
#
# What `mkt` contains:
#   dates, symbols   the two axes: the calendar (every day on which at least one
#                    instrument traded) and the instruments in data_1 order
#   open, high, low, close, unadj, ret, atr10 ... cc200, delivery, traded, roll
#                    tables with one row per date and one column per instrument,
#                    all exactly the same shape. NA = the instrument did not trade.
#                    close    = back-adjusted Close (use for price DIFFERENCES only)
#                    unadj    = UnadjustedClose (the real price)
#                    ret      = daily simple return, from RoRLog (log return = log1p(ret))
#                    atr10/20/200 = average true range over the last n days, incl. today
#                    cc10/20/200  = average |Close - previous Close| over the last n days, incl. today
#                    delivery = contract held, as YYYYMM (e.g. 201303)
#                    traded   = TRUE if the instrument traded that day
#                    roll     = TRUE if it switched to a new contract that day
#   specs            every column of data_1, one row per instrument,
#                    in the same order as the table columns
#   info             source file, first/last date, data quirks found
#
# Left out on purpose: data_2's row number (no meaning) and data_2's Name
# (already in specs).
#
# Rules for using it efficiently (see the engine):
#   - inside loops, address days by row number: mkt$close[t, ], not by date text
#   - never grow results inside a loop; create full-size tables first, fill row t
# ---------------------------------------------------------------------------

library(data.table)

load_market <- function(prices_file, specs_file, start = NULL, end = NULL) {
  px    <- fread(prices_file)
  specs <- fread(specs_file)
  px[, `:=`(Date = as.IDate(Date), DeliveryMonth = as.IDate(DeliveryMonth))]
  if (!is.null(start)) px <- px[Date >= as.IDate(start)]
  if (!is.null(end))   px <- px[Date <= as.IDate(end)]

  # --- hard checks: stop if the data cannot be right --------------------------
  if (anyDuplicated(px[, .(Date, Symbol)]))
    stop("Some date + instrument combinations appear twice.")
  missing <- setdiff(unique(px$Symbol), specs$Symbol)
  if (length(missing))
    stop("Instruments in the price file but not in data_1: ", paste(missing, collapse = ", "))
  if (any(px$UnadjustedClose <= 0))
    stop("UnadjustedClose is zero or negative in some rows.")
  if (any(px$High < px$Low))
    stop("High is below Low in some rows.")

  # --- anything that compares with "the previous day" is done per instrument,
  #     BEFORE reshaping, so it uses the instrument's own last trading day ------
  setorder(px, Symbol, Date)
  px[, roll := DeliveryMonth != shift(DeliveryMonth), by = Symbol]
  px[is.na(roll), roll := FALSE]
  px[, ret := expm1(RoRLog)]

  # --- known quirks: report, don't stop ---------------------------------------
  px[, first_day := seq_len(.N) == 1L, by = Symbol]
  no_return <- px[is.na(RoRLog) & !first_day, .(Symbol, Date)]
  flat_bars <- px[, .(share = mean(High == Low)), by = Symbol][share > 0.05]
  if (nrow(no_return))
    message(nrow(no_return), " trading days have no return (RoRLog missing), in: ",
            paste(unique(no_return$Symbol), collapse = ", "))
  if (nrow(flat_bars))
    message("Instruments with no price movement (High = Low) on more than 5% of days ",
            "(open prices there may not be real fills): ",
            paste(sprintf("%s %.0f%%", flat_bars$Symbol, 100 * flat_bars$share), collapse = ", "))

  # --- reshape: one table per column, all with the same rows and columns ------
  symbols <- specs$Symbol                       # fixed column order = data_1 order
  symbols <- symbols[symbols %in% px$Symbol]    # (in case a date range drops one)
  specs   <- specs[match(symbols, Symbol)]
  dates   <- sort(unique(px$Date))
  idx     <- cbind(match(px$Date, dates), match(px$Symbol, symbols))

  to_table <- function(values, empty) {
    m <- matrix(empty, length(dates), length(symbols),
                dimnames = list(as.character(dates), symbols))
    m[idx] <- values
    m
  }

  list(
    dates   = dates,
    symbols = symbols,
    open    = to_table(px$Open, NA_real_),
    high    = to_table(px$High, NA_real_),
    low     = to_table(px$Low, NA_real_),
    close   = to_table(px$Close, NA_real_),
    unadj   = to_table(px$UnadjustedClose, NA_real_),
    ret     = to_table(px$ret, NA_real_),
    atr10   = to_table(px$ATR10, NA_real_),
    atr20   = to_table(px$ATR20, NA_real_),
    atr200  = to_table(px$ATR200, NA_real_),
    cc10    = to_table(px$CC10, NA_real_),
    cc20    = to_table(px$CC20, NA_real_),
    cc200   = to_table(px$CC200, NA_real_),
    delivery = to_table(year(px$DeliveryMonth) * 100L + month(px$DeliveryMonth), NA_integer_),
    traded  = to_table(TRUE, FALSE),
    roll    = to_table(px$roll, FALSE),
    specs   = specs,
    info    = list(file = prices_file, start = min(dates), end = max(dates),
                   no_return = no_return, flat_bars = flat_bars)
  )
}
