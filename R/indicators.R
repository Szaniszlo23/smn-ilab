# indicators.R ---------------------------------------------------------------
# The calculations both teams share: volatility, normalised returns and MACD
# trend signals, as defined in Lim, Zohren & Roberts (2019). Written once, used
# by the benchmarks, the engine (volatility for sizing) and the models (inputs).
#
#   source("R/data.R"); source("R/indicators.R")
#   mkt <- load_market("data_2.csv", "data_1.csv", end = "2022-12-31")   # 2023-2024 held out
#   ind <- compute_indicators(mkt)
#
# `ind` is a list of tables with the same shape as mkt's (dates x instruments):
#   vol                     ex-ante volatility, annualised: exponentially weighted
#                           standard deviation of daily returns, 60-day span
#   nret_1 ... nret_252     return over the last 1, 21, 63, 126, 252 trading days,
#                           divided by daily volatility * sqrt(days)   (model inputs)
#   macd_8_24, macd_16_48, macd_32_96
#                           Baz et al. trend strength Y for each (short, long) pair
#                           (model inputs; the MACD benchmark uses phi() of these)
#
# Timing rule: the value in row t uses data up to and including day t's close.
# It is known after the close of day t; the engine trades on it on day t+1.
#
# Everything is computed on each instrument's OWN trading days, so holidays of
# one market never count as 0% days. Days without a return are NA.
#
# Warm-up (rows of an instrument's own history before a value exists):
#   vol: 60   nret_n: n + 1, but at least 60 (it divides by vol)
#   macd: about 315 (63-day and then 252-day window)
# ---------------------------------------------------------------------------

library(data.table)

# --- building blocks (each takes one instrument's series, no NAs) ------------

# weight factor per day for an exponentially weighted average
alpha_span     <- function(span) 2 / (span + 1)
alpha_halflife <- function(hl) 1 - 0.5^(1 / hl)

# running sum with decay: out[i] = x[i] + decay * out[i-1]
decayed_sum <- function(x, decay) as.numeric(stats::filter(x, decay, method = "recursive"))

# exponentially weighted average (same as pandas ewm(adjust = TRUE).mean())
ewm_mean <- function(x, alpha) {
  decayed_sum(x, 1 - alpha) / decayed_sum(rep(1, length(x)), 1 - alpha)
}

# exponentially weighted standard deviation, bias-corrected
# (same as pandas ewm(adjust = TRUE).std()); NA until min_obs observations
ewm_sd <- function(x, alpha, min_obs) {
  n  <- length(x); b <- 1 - alpha
  w  <- decayed_sum(rep(1, n), b)          # sum of weights
  w2 <- decayed_sum(rep(1, n), b^2)        # sum of squared weights
  m  <- decayed_sum(x, b) / w
  v  <- (decayed_sum(x^2, b) / w - m^2) * w^2 / (w^2 - w2)
  v[seq_len(min(n, min_obs - 1))] <- NA
  sqrt(pmax(v, 0))
}

# standard deviation over the last n observations (sample sd); NA until n exist
roll_sd <- function(x, n) {
  m  <- frollmean(x, n, algo = "exact")
  m2 <- frollmean(x^2, n, algo = "exact")
  sqrt(pmax(m2 - m^2, 0) * n / (n - 1))
}

# return over the last n days, compounded, from a price (or return) index
trailing_return <- function(price_index, n) {
  price_index / shift(price_index, n) - 1
}

# Baz et al. (2015) trend strength for one (short S, long L) pair
#   1. fast minus slow exponentially weighted average of the price
#   2. divided by the price's standard deviation over the last 63 days
#   3. divided by that signal's own standard deviation over the last 252 days
# A time-scale S means a half-life of log(0.5) / log(1 - 1/S), i.e. alpha = 1/S.
macd_strength <- function(price_index, S, L) {
  q <- (ewm_mean(price_index, 1 / S) - ewm_mean(price_index, 1 / L)) / roll_sd(price_index, 63)
  q / roll_sd(q, 252)
}

# Baz et al. position curve: biggest position at |y| = 1.41, smaller beyond it
phi <- function(y) y * exp(-y^2 / 4) / 0.89

# Cap returns at their exponentially weighted mean +/- k standard deviations
# (paper: k = 5, half-life 252 days). Only for MODEL INPUTS, never for P&L.
# No capping during the first min_obs days, where the standard deviation is unreliable.
winsorise <- function(r, halflife = 252, k = 5, min_obs = 252) {
  a  <- alpha_halflife(halflife)
  m  <- ewm_mean(r, a)
  s  <- ewm_sd(r, a, min_obs)
  ok <- !is.na(s)
  r[ok] <- pmin(pmax(r[ok], m[ok] - k * s[ok]), m[ok] + k * s[ok])
  r
}

# --- all indicators for all instruments --------------------------------------

compute_indicators <- function(mkt,
                               vol_span    = 60,
                               horizons    = c(1, 21, 63, 126, 252),
                               macd_pairs  = list(c(8, 24), c(16, 48), c(32, 96)),
                               winsorise_returns = FALSE) {
  empty <- function() matrix(NA_real_, length(mkt$dates), length(mkt$symbols),
                             dimnames = dimnames(mkt$close))
  names_nret <- paste0("nret_", horizons)
  names_macd <- sapply(macd_pairs, function(p) paste0("macd_", p[1], "_", p[2]))
  ind <- setNames(replicate(1 + length(horizons) + length(macd_pairs), empty(), simplify = FALSE),
                  c("vol", names_nret, names_macd))

  for (j in seq_along(mkt$symbols)) {
    rows <- which(!is.na(mkt$ret[, j]))          # this instrument's own days with a return
    if (length(rows) < 2) next
    r <- mkt$ret[rows, j]
    if (winsorise_returns) r <- winsorise(r)

    vol_daily  <- ewm_sd(r, alpha_span(vol_span), min_obs = vol_span)
    ind$vol[rows, j] <- vol_daily * sqrt(252)

    price_index <- cumprod(1 + r)                 # like the paper's ratio-adjusted price
    for (k in seq_along(horizons)) {
      n <- horizons[k]
      ind[[names_nret[k]]][rows, j] <- trailing_return(price_index, n) / (vol_daily * sqrt(n))
    }
    for (k in seq_along(macd_pairs)) {
      p <- macd_pairs[[k]]
      ind[[names_macd[k]]][rows, j] <- macd_strength(price_index, p[1], p[2])
    }
  }
  ind
}
