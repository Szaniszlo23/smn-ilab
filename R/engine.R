# engine.R -------------------------------------------------------------------
# The backtest engine. Turns a signal table into what a real fund would
# experience: contracts held, trades, fees, rolls and P&L in USD, day by day.
#
# Built on smn's Word doc (wu_backtesting.docx) and the supervisor's notes on
# it: the Word doc's timing, order types, P&L cases and variable names, with the
# position sizes taken from the model's weights (no ATR sizing, no stop-loss).
# Every difference from the docs, and why, is listed in the README (R/engine.R).
#
#   source("R/data.R"); source("R/indicators.R"); source("R/benchmarks.R"); source("R/engine.R")
#   mkt <- load_market("data_2.csv", "data_1.csv", end = "2022-12-31")   # 2023-2024 held out
#   ind <- compute_indicators(mkt)
#   sig <- make_benchmarks(ind)
#   bt  <- run_backtest(mkt, ind, sig$tsmom)                                   # smn preset
#   bt  <- run_backtest(mkt, ind, sig$tsmom, engine_settings("paper"))         # paper preset
#   bt  <- run_backtest(mkt, ind, sig$tsmom, engine_settings("smn", ddir = 2)) # one setting changed
#
# Timing (Word doc: "entry & exit signals based on previous-day data"):
#   - a signal dated t uses data up to t's close; it is traded on the
#     instrument's next trading day. This is the only place timing is handled.
#   - sizes use previous-day values: yesterday's TotalEquity, and the volatility
#     and UnadjustedClose of the instrument's last trading day.
#   - a signal stays in force until a new one arrives (over holidays and days
#     without a signal); Signal = 0 closes the position.
#
# Sizing (Word doc's Lots formula, with the model's weight w in place of
# 1/ATRFactor x MarketWeight, as the supervisor said):
#   w    = Leverage * Signal * vol_target / volatility / N   (N = instruments with a signal)
#   Lots = TotalEquity[i-1] * |w| * FX / (PointValue * UnadjClose[i-1]),  Position = sign(w)
#
# Each day, for the instruments that trade that day (others keep their position):
#   1. orders: entry, exit, reversal (exit + entry) when the direction changes;
#      adjustment when the size the model asks for (contracts per USD of equity)
#      moved more than size_change_bracket since the last sizing (SizeOpen).
#      This is the Word doc's ATRFactor / ATRFactorOpen rule: ATR is the risk of
#      one contract in price points; our equivalent is volatility x price.
#   2. roll fee on roll days, for the contracts carried into the new contract
#   3. P&L (the Word doc's four cases in one formula, signed contracts):
#      PL = PointValue * [old * (Fill - previous Close) + new * (Close - Fill)]
#      Fill = Open (smn preset) or the previous Close (paper preset)
#   4. end of day: PLUSD = PL / FX, fees, TotalEquity, NotionalUSD, statistics
# ---------------------------------------------------------------------------

library(data.table)

# --- settings ----------------------------------------------------------------

# smn preset = the real-life backtest (reported results).
# paper preset = the paper's theoretical returns (used to check the engine).
engine_settings <- function(preset = c("smn", "paper"), ...) {
  preset <- match.arg(preset)
  s <- list(
    InitialEquity       = 1e8,   # USD (team decision)
    Leverage            = 1,     # multiplies the model's weights; 1 = exactly the model
    ddir                = 1,     # 1 long & short, 2 long only, 3 short only (Word doc)
    vol_target          = 0.15,  # annual volatility target per instrument (paper)
    vol_floor           = 0,     # minimum volatility used for sizing; 0 = none (paper)
    trade_at_open       = TRUE,  # FALSE = trade at the previous close
    whole_lots          = TRUE,  # FALSE = fractions of contracts allowed
    size_change_bracket = 0.10,  # resize an open position only if its size moved more than this
    fees                = TRUE)  # Fees_Trade and Fees_Roll from data_1
  if (preset == "paper") {
    s[c("trade_at_open", "whole_lots", "size_change_bracket", "fees")] <- list(FALSE, FALSE, 0, FALSE)
  }
  changes <- list(...)
  unknown <- setdiff(names(changes), names(s))
  if (length(unknown)) stop("Unknown setting(s): ", paste(unknown, collapse = ", "))
  s[names(changes)] <- changes
  s$preset <- preset
  check_settings(s)
  s
}

check_settings <- function(s) {
  num <- function(x) is.numeric(x) && length(x) == 1 && is.finite(x)
  flag <- function(x) is.logical(x) && length(x) == 1 && !is.na(x)
  ok <- c(InitialEquity       = num(s$InitialEquity) && s$InitialEquity > 0,
          Leverage            = num(s$Leverage) && s$Leverage >= 0,
          ddir                = num(s$ddir) && s$ddir %in% 1:3,
          vol_target          = num(s$vol_target) && s$vol_target > 0,
          vol_floor           = num(s$vol_floor) && s$vol_floor >= 0,
          trade_at_open       = flag(s$trade_at_open),
          whole_lots          = flag(s$whole_lots),
          size_change_bracket = num(s$size_change_bracket) && s$size_change_bracket >= 0,
          fees                = flag(s$fees))
  if (!all(ok)) stop("Invalid setting(s): ", paste(names(ok)[!ok], collapse = ", "))
  invisible(TRUE)
}

# --- helpers -------------------------------------------------------------------

# carry the last value forward over NAs, column by column
fill_down <- function(m) {
  for (j in seq_len(ncol(m))) m[, j] <- nafill(m[, j], type = "locf")
  m
}

# value of the previous row (row 1 becomes NA)
lag_rows <- function(m) {
  out <- m
  out[] <- NA
  if (nrow(m) > 1) out[-1, ] <- m[-nrow(m), ]
  out
}

# one value per instrument -> full dates x instruments table
per_instrument <- function(v, n_rows) matrix(v, n_rows, length(v), byrow = TRUE)

# round to whole contracts, halves away from zero
round_lots <- function(x) sign(x) * floor(abs(x) + 0.5)

# check the signal table and turn it into a dates x instruments table
signal_matrix <- function(mkt, ind, signals) {
  if (!is.data.frame(signals) || !all(c("Date", "Symbol", "Signal") %in% names(signals)))
    stop("signals must be a table with columns Date, Symbol, Signal")
  i <- match(as.character(signals$Date), as.character(mkt$dates))
  j <- match(signals$Symbol, mkt$symbols)
  show <- function(x) paste(head(unique(x), 5), collapse = ", ")
  if (anyNA(j)) stop("Unknown symbols in signals: ", show(signals$Symbol[is.na(j)]))
  if (anyNA(i)) stop("Signal dates outside the calendar: ", show(signals$Date[is.na(i)]))
  ij <- cbind(i, j)
  if (anyDuplicated(ij)) stop("Duplicate (Date, Symbol) rows in signals")
  bad <- !is.finite(signals$Signal) | abs(signals$Signal) > 1 + 1e-9
  if (any(bad)) stop("Signals must be numbers between -1 and 1; first bad row: ", which(bad)[1])
  not_traded <- !mkt$traded[ij]
  if (any(not_traded)) stop("Signals on days the instrument did not trade: ",
                            sum(not_traded), " rows, e.g. ", signals$Symbol[not_traded][1],
                            " on ", signals$Date[not_traded][1])
  no_vol <- is.na(ind$vol[ij])
  if (any(no_vol)) stop("Signals on days without a volatility estimate: ",
                        sum(no_vol), " rows, e.g. ", signals$Symbol[no_vol][1],
                        " on ", signals$Date[no_vol][1])
  S <- matrix(NA_real_, length(mkt$dates), length(mkt$symbols), dimnames = dimnames(mkt$close))
  S[ij] <- pmin(pmax(signals$Signal, -1), 1)
  S
}

# --- the engine ----------------------------------------------------------------

run_backtest <- function(mkt, ind, signals, settings = engine_settings("smn")) {
  check_settings(settings)
  s  <- settings
  nT <- length(mkt$dates)
  nS <- length(mkt$symbols)
  pv <- mkt$specs$BigPointV                    # Word doc: PointValue
  fx <- mkt$specs$CrossRate                    # Word doc: FX (contract currency per USD)
  fee_trade <- if (s$fees) mkt$specs$Fees_Trade / fx else rep(0, nS)   # USD per contract traded
  fee_roll  <- if (s$fees) mkt$specs$Fees_Roll  / fx else rep(0, nS)   # USD per contract rolled

  # 1. Preparation, all days at once ------------------------------------------
  S <- signal_matrix(mkt, ind, signals)
  if (s$ddir == 2) S <- pmax(S, 0)             # long only
  if (s$ddir == 3) S <- pmin(S, 0)             # short only

  # values known before today's open (instrument's last trading day)
  signal_used <- lag_rows(fill_down(S))
  vol_used    <- pmax(lag_rows(fill_down(ind$vol)), s$vol_floor)
  price_used  <- lag_rows(fill_down(mkt$unadj))          # UnadjClose[i-1]
  prev_close  <- lag_rows(fill_down(mkt$close))          # back-adjusted, for P&L
  N <- rowSums(!is.na(signal_used))                      # instruments with a signal

  W <- s$Leverage * signal_used * s$vol_target / vol_used / N           # model weight
  if (any(!is.finite(W[!is.na(W)])))
    stop("Volatility of zero for an instrument with a signal; set vol_floor")
  lots_per_usd <- W * per_instrument(fx, nT) / (per_instrument(pv, nT) * price_used)

  fill <- if (s$trade_at_open) mkt$open else prev_close
  # end-of-day values for NotionalUSD and Heat
  unadj_now <- fill_down(mkt$unadj)
  vol_now   <- pmax(fill_down(ind$vol), s$vol_floor)

  # results, preallocated
  m0 <- function(value) matrix(value, nT, nS, dimnames = dimnames(mkt$close))
  Lots <- m0(0); Position <- m0(0L); Target <- m0(0); SizeOpen <- m0(NA_real_)
  OrderEntry <- m0(FALSE); OrderExit <- m0(FALSE); OrderAdjustment <- m0(FALSE)
  PL <- m0(0); PLUSD <- m0(0); TradeFeesUSD <- m0(0); RollFeesUSD <- m0(0); NotionalUSD <- m0(0)
  TotalEquity <- numeric(nT); LongPL <- numeric(nT); ShortPL <- numeric(nT)
  Heat <- numeric(nT)

  # 2. The daily loop -------------------------------------------------------------
  held   <- numeric(nS)          # signed contracts held (Lots x Position)
  so     <- rep(NA_real_, nS)    # SizeOpen: contracts per USD at the last sizing (Word doc: ATRFactorOpen)
  equity <- s$InitialEquity

  for (i in seq_len(nT)) {
    eq_prev <- equity
    tr <- mkt$traded[i, ]

    # orders, from previous-day values
    size <- lots_per_usd[i, ];  size[is.na(size)] <- 0   # contracts per USD of equity; no signal yet = flat
    target <- eq_prev * size                             # contracts the model asks for
    traded_target <- if (s$whole_lots) round_lots(target) else target
    turn   <- tr & sign(size) != sign(held)              # entry, exit or reversal
    resize <- tr & !turn & held != 0 &
              (s$size_change_bracket <= 0 | abs(size / so - 1) > s$size_change_bracket)
    change <- turn | resize
    new <- held
    new[change] <- traded_target[change]
    so[change]  <- size[change]

    # roll fee, only for contracts carried into the new contract; contracts closed
    # or reversed that day are traded out of the old contract instead
    carried <- ifelse(sign(new) == sign(held), pmin(abs(new), abs(held)), 0)
    rfee <- ifelse(tr & mkt$roll[i, ], carried * fee_roll, 0)

    # P&L in contract currency: the old position up to the fill, the new one after it
    pl_old <- ifelse(tr & held != 0, held * (fill[i, ] - prev_close[i, ]) * pv, 0)
    pl_new <- ifelse(tr & new  != 0, new  * (mkt$close[i, ] - fill[i, ]) * pv, 0)
    if (anyNA(pl_old) || anyNA(pl_new))
      stop("Missing price for an open position on ", mkt$dates[i])
    tfee <- abs(new - held) * fee_trade

    # end of day
    equity <- eq_prev + sum((pl_old + pl_new) / fx) - sum(tfee) - sum(rfee)
    if (equity <= 0) stop("TotalEquity fell to ", round(equity), " on ", mkt$dates[i], "; backtest stopped")
    notional <- ifelse(new != 0, new * pv * unadj_now[i, ] / fx, 0)

    Lots[i, ]            <- abs(new)
    Position[i, ]        <- as.integer(sign(new))
    Target[i, ]          <- target
    SizeOpen[i, ]        <- ifelse(new != 0, so, NA_real_)
    OrderEntry[i, ]      <- new != 0  & sign(new) != sign(held)
    OrderExit[i, ]       <- held != 0 & sign(new) != sign(held)
    OrderAdjustment[i, ] <- held != 0 & new != 0 & sign(new) == sign(held) & new != held
    PL[i, ]              <- pl_old + pl_new
    PLUSD[i, ]           <- (pl_old + pl_new) / fx
    TradeFeesUSD[i, ]    <- tfee
    RollFeesUSD[i, ]     <- rfee
    NotionalUSD[i, ]     <- notional
    TotalEquity[i]       <- equity
    LongPL[i]  <- sum(pl_old[held > 0] / fx[held > 0]) + sum(pl_new[new > 0] / fx[new > 0])
    ShortPL[i] <- sum(pl_old[held < 0] / fx[held < 0]) + sum(pl_new[new < 0] / fx[new < 0])
    Heat[i]    <- sum(abs(notional) * vol_now[i, ], na.rm = TRUE) / equity

    held <- new
  }

  # 3. Outputs ---------------------------------------------------------------
  equity_before <- c(s$InitialEquity, TotalEquity[-nT])
  portfolio <- data.table(
    Date           = mkt$dates,
    TotalEquity    = TotalEquity,
    Return         = (TotalEquity - equity_before) / equity_before,
    PLUSD          = rowSums(PLUSD),               # before fees
    TradeFeesUSD   = rowSums(TradeFeesUSD),
    RollFeesUSD    = rowSums(RollFeesUSD),
    LongPLCum      = cumsum(LongPL),               # before fees
    ShortPLCum     = cumsum(ShortPL),              # before fees
    NotionalUSD    = rowSums(abs(NotionalUSD)),    # gross
    NetNotionalUSD = rowSums(NotionalUSD),
    NPosLong       = rowSums(Position > 0),
    NPosShort      = rowSums(Position < 0),
    OrdEnt         = rowSums(OrderEntry),
    OrdEx          = rowSums(OrderExit),
    OrdAdj         = rowSums(OrderAdjustment),
    Heat           = Heat,
    N              = N)
  list(portfolio   = portfolio,
       instruments = list(Signal = signal_used, Weight = W, Target = Target, Position = Position,
                          Lots = Lots, SizeOpen = SizeOpen, OrderEntry = OrderEntry, OrderExit = OrderExit,
                          OrderAdjustment = OrderAdjustment, PL = PL, PLUSD = PLUSD,
                          TradeFeesUSD = TradeFeesUSD, RollFeesUSD = RollFeesUSD,
                          NotionalUSD = NotionalUSD),
       settings    = s)
}

# One row per instrument per day (days with a signal, a position or an order),
# for analysis and plots.
instrument_table <- function(bt) {
  m <- bt$instruments
  keep <- !is.na(m$Signal) | m$Lots != 0 | m$OrderExit
  idx <- which(keep, arr.ind = TRUE)
  idx <- idx[order(idx[, 1], idx[, 2]), , drop = FALSE]
  out <- data.table(Date   = as.IDate(rownames(m$Signal)[idx[, 1]]),
                    Symbol = colnames(m$Signal)[idx[, 2]])
  for (k in names(m)) set(out, j = k, value = m[[k]][idx])
  out
}
