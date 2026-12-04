# metrics.R --------------------------------------------------------------------
# Performance numbers for ONE backtest (the `bt` from run_backtest()). Comparing
# strategies, tables and plots are done in R/report.R, called by run.R.
#
#   source("R/data.R"); source("R/indicators.R"); source("R/benchmarks.R")
#   source("R/engine.R"); source("R/metrics.R")
#   bt   <- run_backtest(mkt, ind, sig$tsmom, engine_settings("paper"))
#   perf <- performance(bt, mkt)
#   perf$paper          the paper's metrics (Exhibits 2 and 3): raw, and rescaled
#                       for the paper preset
#   perf$real_life      costs, trading, exposure, long vs short (the smn view)
#   perf$costs_bps      Sharpe ratio at 0-10 basis points of traded notional
#   perf$by_year, perf$by_group, perf$by_instrument, perf$daily
#
#   sharpe_difference(r1, r2)   is strategy 1 really better than strategy 2?
#
# Annualising: D = 260 days a year, the number of days in our calendar (days on
# which any of the 56 markets trades): 260.2 on average over 1995-2023, between
# 259 and 262 every year. Each instrument's own volatility (indicators.R) keeps
# sqrt(252), because one market trades about 252 days a year.
#
# Needs indicators.R (ewm_sd) and engine.R (fill_down, lag_rows, per_instrument).
# ---------------------------------------------------------------------------

library(data.table)

DAYS_PER_YEAR <- 260

# --- the scoring period ----------------------------------------------------------

# Default: from the first day on which every instrument that trades in the first
# 5 days of the data has a signal (before that, only a few instruments are
# active and the portfolio is concentrated), to the last day.
# `from` / `to` (dates) override it, e.g. for a model's test period.
# Returns row numbers of the calendar.
scoring_window <- function(bt, mkt, from = NULL, to = NULL) {
  dates <- mkt$dates
  if (is.null(from)) {
    first_day <- apply(mkt$traded, 2, function(x) which(x)[1])
    present   <- which(first_day <= 5)
    all_in    <- rowSums(!is.na(bt$instruments$Signal[, present, drop = FALSE])) == length(present)
    i0 <- which(all_in)[1]
    if (is.na(i0)) stop("The instruments present at the start never all have a signal; give `from`")
  } else {
    i0 <- which(dates >= as.IDate(from))[1]
  }
  i1 <- if (is.null(to)) length(dates) else max(which(dates <= as.IDate(to)))
  if (is.na(i0) || !is.finite(i1) || i1 < i0) stop("Empty scoring window")
  i0:i1
}

# --- the paper's metrics ----------------------------------------------------------

# The paper's Exhibit 2/3 metrics for a series of daily returns.
# Sharpe_SE: standard error of the Sharpe ratio (Lo 2002, independent days),
# about 1 / sqrt(years); Sharpe_low/high is the 95% range.
paper_metrics <- function(r, D = DAYS_PER_YEAR) {
  r   <- r[!is.na(r)]
  n   <- length(r)
  eq  <- cumprod(1 + r)
  mdd <- max(1 - eq / cummax(c(1, eq))[-1])           # from the peak, starting value included
  er  <- mean(r) * D
  vol <- sd(r) * sqrt(D)
  dd  <- sqrt(mean(pmin(r, 0)^2)) * sqrt(D)           # downside deviation
  sr  <- er / vol
  se  <- sqrt(D * (1 + sr^2 / (2 * D)) / n)
  data.table(Days = n, E_Return = er, Vol = vol, Downside = dd, MDD = mdd,
             Sharpe = sr, Sharpe_SE = se, Sharpe_low = sr - 1.96 * se, Sharpe_high = sr + 1.96 * se,
             Sortino = er / dd, Calmar = er / mdd,
             Pct_Positive = mean(r > 0), AvgP_AvgL = mean(r[r > 0]) / -mean(r[r < 0]))
}

# The paper's "rescaled to target volatility" view (Exhibit 3), as we read it
# (the paper doesn't spell it out; see the README): each day the portfolio
# return is multiplied by target / (the portfolio's own volatility estimated up
# to the day before: exponentially weighted, 60-day span, like the instruments').
# NA until `span` days of returns exist, counted from the strategy's first
# non-zero return.
rescale_returns <- function(r, target = 0.15, span = 60, D = DAYS_PER_YEAR) {
  out <- rep(NA_real_, length(r))
  f <- which(!is.na(r) & r != 0)[1]
  if (is.na(f)) return(out)
  x <- r[f:length(r)]
  x[is.na(x)] <- 0
  vol <- ewm_sd(x, alpha_span(span), min_obs = span) * sqrt(D)
  out[f:length(r)] <- x * c(NA, target / vol[-length(vol)])     # yesterday's estimate
  out
}

# Is strategy 1's Sharpe ratio really higher than strategy 2's? Both are tested
# on the same days, so much of their luck is shared; the paired standard error
# (Jobson-Korkie with Memmel's correction) takes that into account.
sharpe_difference <- function(r1, r2, D = DAYS_PER_YEAR) {
  ok <- !is.na(r1) & !is.na(r2)
  r1 <- r1[ok]; r2 <- r2[ok]; n <- length(r1)
  s1 <- mean(r1) / sd(r1); s2 <- mean(r2) / sd(r2); rho <- cor(r1, r2)
  se <- sqrt(max(0, 2 - 2 * rho + 0.5 * (s1^2 + s2^2 - 2 * s1 * s2 * rho^2)) / n * D)
  d  <- (s1 - s2) * sqrt(D)
  data.table(Difference = d, SE = se, Low = d - 1.96 * se, High = d + 1.96 * se,
             Correlation = rho, Days = n)
}

# --- helpers --------------------------------------------------------------------

# daily returns with the fees added back (the same positions, before fees)
returns_before_fees <- function(bt) {
  p <- bt$portfolio
  p$PLUSD / c(bt$settings$InitialEquity, p$TotalEquity[-nrow(p)])
}

# daily turnover: notional traded that day (at the price the size was set at)
# divided by the previous day's equity
daily_turnover <- function(bt, mkt) {
  nT     <- nrow(bt$portfolio)
  held   <- bt$instruments$Lots * bt$instruments$Position
  traded <- abs(held - rbind(0, held[-nT, , drop = FALSE]))
  price  <- lag_rows(fill_down(mkt$unadj))
  usd    <- traded * per_instrument(mkt$specs$BigPointV, nT) * price / per_instrument(mkt$specs$CrossRate, nT)
  usd[is.na(usd)] <- 0
  rowSums(usd) / c(bt$settings$InitialEquity, bt$portfolio$TotalEquity[-nT])
}

# returns before fees minus a trading cost of `bps` basis points of traded notional
# (the paper's Section VI view; rolls not included)
returns_with_cost <- function(bt, mkt, bps) returns_before_fees(bt) - bps / 1e4 * daily_turnover(bt, mkt)

# average length of a position, in the instrument's own trading days
# (a reversal ends one position and starts another)
holding_days <- function(Position, traded, w) {
  lens <- unlist(lapply(seq_len(ncol(Position)), function(j) {
    x <- Position[w, j][traded[w, j]]
    if (!length(x)) return(NULL)
    runs <- rle(as.integer(x))
    runs$lengths[runs$values != 0]
  }))
  if (length(lens)) mean(lens) else NA_real_
}

# contribution of a set of instruments to the portfolio return (per year)
contribution <- function(pl, fee, w, cols, D, total_pl) {
  g <- rowSums(pl[w, cols, drop = FALSE])
  f <- rowSums(fee[w, cols, drop = FALSE])
  n <- g - f
  data.table(Return_before_fees = mean(g) * D, Fees = mean(f) * D, Return = mean(n) * D,
             Sharpe_before_fees = mean(g) / sd(g) * sqrt(D), Sharpe = mean(n) / sd(n) * sqrt(D),
             Share_of_PL = sum(g) / total_pl)
}

# --- everything for one backtest ------------------------------------------------

# rescaled: add the paper's rescaled view (default: paper preset only, where it
#           is exact; on the smn preset fees and whole contracts wouldn't scale)
# bps:      trading costs (basis points of traded notional) for the cost table
performance <- function(bt, mkt, from = NULL, to = NULL, D = DAYS_PER_YEAR,
                        rescaled = identical(bt$settings$preset, "paper"), bps = 0:10) {
  w  <- scoring_window(bt, mkt, from, to)
  p  <- bt$portfolio
  m  <- bt$instruments
  nT <- nrow(p)
  eq_prev <- c(bt$settings$InitialEquity, p$TotalEquity[-nT])
  r       <- p$Return                                  # after fees
  r_gross <- returns_before_fees(bt)                   # same positions, fees added back
  years   <- length(w) / D
  span    <- function(ix) data.table(From = mkt$dates[ix[1]], To = mkt$dates[ix[length(ix)]])

  # 1. the paper's metrics
  paper <- cbind(data.table(View = "raw"), span(w), paper_metrics(r[w], D))
  r_rescaled <- rep(NA_real_, nT)
  if (rescaled) {
    r_rescaled <- rescale_returns(r, D = D)
    ws <- w[!is.na(r_rescaled[w])]
    if (length(ws) > 1)
      paper <- rbind(paper, cbind(data.table(View = "rescaled"), span(ws), paper_metrics(r_rescaled[ws], D)))
  }

  # 2. the real-life view
  turnover  <- daily_turnover(bt, mkt)                                   # traded notional / equity, per day
  fee_trade <- p$TradeFeesUSD / eq_prev
  fee_roll  <- p$RollFeesUSD / eq_prev
  long_pl   <- diff(c(0, p$LongPLCum)) / eq_prev
  short_pl  <- diff(c(0, p$ShortPLCum)) / eq_prev
  sharpe <- function(x) mean(x) / sd(x) * sqrt(D)
  real_life <- cbind(span(w), data.table(
    Return               = mean(r[w]) * D,
    Return_before_fees   = mean(r_gross[w]) * D,
    Sharpe               = sharpe(r[w]),
    Sharpe_before_fees   = sharpe(r_gross[w]),
    Trading_fees         = mean(fee_trade[w]) * D,
    Roll_fees            = mean(fee_roll[w]) * D,
    Fees_share_of_PL     = sum(p$TradeFeesUSD[w] + p$RollFeesUSD[w]) / sum(p$PLUSD[w]),
    Entries_per_year     = sum(p$OrdEnt[w]) / years,
    Exits_per_year       = sum(p$OrdEx[w]) / years,
    Adjustments_per_year = sum(p$OrdAdj[w]) / years,
    Turnover             = mean(turnover[w]) * D,
    Holding_days         = holding_days(m$Position, mkt$traded, w),
    Gross_exposure       = mean(p$NotionalUSD[w] / p$TotalEquity[w]),
    Net_exposure         = mean(p$NetNotionalUSD[w] / p$TotalEquity[w]),
    Long_positions       = mean(p$NPosLong[w]),
    Short_positions      = mean(p$NPosShort[w]),
    Heat                 = mean(p$Heat[w]),
    Long_return          = mean(long_pl[w]) * D,
    Short_return         = mean(short_pl[w]) * D))

  # 3. trading costs in basis points of traded notional, instead of smn's fees
  #    (as in the paper's Section VI; rolls not included)
  costs_bps <- data.table(bps = bps, Sharpe = sapply(bps, function(c) sharpe(r_gross[w] - c / 1e4 * turnover[w])))
  break_even_bps <- mean(r_gross[w]) / mean(turnover[w]) * 1e4

  # 4. breakdowns
  yr <- year(mkt$dates[w])
  by_year <- rbindlist(lapply(split(w, yr), function(ix) {
    x <- r[ix]; eq <- cumprod(1 + x)
    data.table(Year = year(mkt$dates[ix[1]]), Days = length(ix),
               Return = prod(1 + x) - 1, Return_before_fees = prod(1 + r_gross[ix]) - 1,
               Fees = sum(fee_trade[ix] + fee_roll[ix]), Vol = sd(x) * sqrt(D), Sharpe = sharpe(x),
               MDD = max(1 - eq / cummax(c(1, eq))[-1]))
  }))
  pl  <- m$PLUSD / eq_prev                              # each instrument's contribution, before fees
  fee <- (m$TradeFeesUSD + m$RollFeesUSD) / eq_prev
  total_pl <- sum(pl[w, ])
  groups <- mkt$specs$Group
  by_group <- rbindlist(lapply(unique(groups), function(g)
    cbind(data.table(Group = g), contribution(pl, fee, w, which(groups == g), D, total_pl))))
  on_days <- mkt$traded[w, , drop = FALSE]
  by_instrument <- rbindlist(lapply(seq_along(mkt$symbols), function(j)
    cbind(data.table(Symbol = mkt$symbols[j], Group = groups[j]),
          contribution(pl, fee, w, j, D, total_pl),
          data.table(Days_long  = mean(m$Position[w, j][on_days[, j]] > 0),
                     Days_short = mean(m$Position[w, j][on_days[, j]] < 0)))))

  eq <- cumprod(1 + r[w])
  daily <- data.table(Date = mkt$dates[w], Return = r[w], Return_before_fees = r_gross[w],
                      Return_rescaled = r_rescaled[w], Equity = eq,
                      Drawdown = 1 - eq / cummax(c(1, eq))[-1], Turnover = turnover[w])

  list(paper = paper, real_life = real_life, costs_bps = costs_bps, break_even_bps = break_even_bps,
       by_year = by_year, by_group = by_group, by_instrument = by_instrument, daily = daily,
       days_per_year = D, settings = bt$settings)
}
