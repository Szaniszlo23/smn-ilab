# benchmarks.R ---------------------------------------------------------------
# Signal files for the paper's three benchmark strategies (Lim, Zohren &
# Roberts 2019): Long Only, Sgn(Returns) = TSMOM, and MACD. They use exactly the
# format a model will produce, so the engine is built and validated on the same
# interface, and the models are later compared against them.
#
#   source("R/data.R"); source("R/indicators.R"); source("R/benchmarks.R")
#   mkt <- load_market("data_2.csv", "data_1.csv", end = "2022-12-31")   # 2023-2024 held out
#   ind <- compute_indicators(mkt)
#   sig <- make_benchmarks(ind)          # list: long_only, tsmom, macd
#
# Each signal table has one row per instrument per day:
#   Date    the day whose close the signal is based on
#   Symbol  instrument
#   Signal  position between -1 (full short) and +1 (full long)
# Rows exist only on days the instrument traded and is eligible (see eligible()).
#
# Timing rule: a signal dated t uses data up to day t's close. Nothing is
# shifted here; the engine trades it on the instrument's next trading day.
#
# Sizing (15% / volatility, 1/N, contracts) is NOT done here: the engine does it
# the same way for every strategy.
# ---------------------------------------------------------------------------

library(data.table)

# An instrument takes part from the first day on which ALL indicators exist
# (about 315 of its own trading days). Every strategy, benchmarks and models,
# uses this same universe, so on any day they all hold the same instruments and
# only the signal differs. (Option B in the README; to be discussed with smn.)
eligible <- function(ind) {
  Reduce(`&`, lapply(ind, function(m) !is.na(m)))
}

# date x instrument matrix -> signal table (Date, Symbol, Signal)
to_signal_table <- function(sig, ok) {
  idx <- which(ok & !is.na(sig), arr.ind = TRUE)
  idx <- idx[order(idx[, 1], idx[, 2]), , drop = FALSE]        # by date, then data_1 order
  data.table(Date   = as.IDate(rownames(sig)[idx[, 1]]),
             Symbol = colnames(sig)[idx[, 2]],
             Signal = sig[idx])
}

# Long only: always fully long (the paper's "risk premium" baseline)
signal_long_only <- function(ind, ok = eligible(ind)) {
  sig <- ind$vol
  sig[] <- 1
  to_signal_table(sig, ok)
}

# TSMOM (Moskowitz et al. 2012): long if the last 12 months' return is positive,
# short if negative. nret_252 has the same sign as the 12-month return.
signal_tsmom <- function(ind, ok = eligible(ind)) {
  to_signal_table(sign(ind$nret_252), ok)
}

# MACD (Baz et al. 2015): average of phi(trend strength) over the three
# (short, long) pairs. Values lie between about -0.96 and +0.96.
signal_macd <- function(ind, ok = eligible(ind)) {
  sig <- (phi(ind$macd_8_24) + phi(ind$macd_16_48) + phi(ind$macd_32_96)) / 3
  to_signal_table(sig, ok)
}

# All three paper benchmarks, in one call
make_benchmarks <- function(ind) {
  ok <- eligible(ind)
  list(long_only = signal_long_only(ind, ok),
       tsmom     = signal_tsmom(ind, ok),
       macd      = signal_macd(ind, ok))
}
