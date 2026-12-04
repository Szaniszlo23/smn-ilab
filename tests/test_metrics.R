# test_metrics.R ----------------------------------------------------------------
# Checks for R/metrics.R. Run from the project folder:
#   Rscript tests/test_metrics.R
# ---------------------------------------------------------------------------

suppressWarnings({
  source("R/data.R"); source("R/indicators.R"); source("R/benchmarks.R")
  source("R/engine.R"); source("R/metrics.R")
})

results <- c()
check <- function(name, ok) {
  ok <- isTRUE(ok)
  cat(if (ok) "PASS " else "FAIL ", name, "\n", sep = "")
  results[name] <<- ok
}
near <- function(a, b, tol = 1e-9) isTRUE(all.equal(as.numeric(a), as.numeric(b), tolerance = tol, scale = 1))

# --- 1. The paper's metrics on a series worked out by hand -----------------------
# r = 2%, -1%, 3%, -2%, 1%, annualised with D = 100 (to keep the arithmetic simple)
#   E[Return] = mean 0.6% x 100 = 0.6
#   Vol       = sqrt(sum of squared deviations 0.00172 / 4) x 10 = sqrt(0.00043) x 10
#   Downside  = sqrt((0.01^2 + 0.02^2) / 5) x 10 = 0.01 x 10 = 0.1  -> Sortino 6
#   MDD       = from the peak after day 3 (1.040094) down 2% on day 4 = 0.02 -> Calmar 30
#   % positive 3/5 = 0.6;  Ave. P / Ave. L = 2% / 1.5% = 4/3
hm <- paper_metrics(c(0.02, -0.01, 0.03, -0.02, 0.01), D = 100)
check("hand example: E[Return]", near(hm$E_Return, 0.6))
check("hand example: Vol",       near(hm$Vol, sqrt(0.00043) * 10))
check("hand example: downside deviation and Sortino", near(hm$Downside, 0.1) && near(hm$Sortino, 6))
check("hand example: MDD and Calmar", near(hm$MDD, 0.02) && near(hm$Calmar, 30))
check("hand example: Sharpe", near(hm$Sharpe, 0.6 / (sqrt(0.00043) * 10)))
check("hand example: % positive and Ave. P / Ave. L", near(hm$Pct_Positive, 0.6) && near(hm$AvgP_AvgL, 4 / 3))
check("MDD counts a loss on the first day", near(paper_metrics(c(-0.05, 0.01))$MDD, 0.05))

# A fixed multiplier changes the level but not the ratios
set.seed(1)
x  <- rnorm(500, 0.0004, 0.01)
m1 <- paper_metrics(x); m3 <- paper_metrics(3 * x)
check("fixed multiplier: Sharpe, Sortino, % positive, Ave. P / Ave. L unchanged",
      near(m1$Sharpe, m3$Sharpe) && near(m1$Sortino, m3$Sortino) &&
      near(m1$Pct_Positive, m3$Pct_Positive) && near(m1$AvgP_AvgL, m3$AvgP_AvgL))
check("fixed multiplier: return and volatility scale", near(m3$E_Return, 3 * m1$E_Return) && near(m3$Vol, 3 * m1$Vol))

# --- 2. Rescaling uses only the past ---------------------------------------------
r  <- c(rep(0, 10), rnorm(290, 0.0003, 0.008))
rs <- rescale_returns(r)
check("rescaled: starts once 60 days of returns exist (day 71 here)", which(!is.na(rs))[1] == 71)
r2 <- r; r2[200:300] <- r2[200:300] * 5
rs2 <- rescale_returns(r2)
check("rescaled: changing returns from day 200 changes nothing before it, nor day 200's leverage",
      identical(rs[1:199], rs2[1:199]) && near(rs2[200] / r2[200], rs[200] / r[200]))
v <- ewm_sd(r[11:300], alpha_span(60), 60) * sqrt(260)
check("rescaled: day t uses the volatility estimated up to day t-1", near(rs[150], r[150] * 0.15 / v[149 - 10]))

# --- 3. Paired comparison ----------------------------------------------------------
y <- 0.5 * x + rnorm(500, 0, 0.008)
d1 <- sharpe_difference(x, y); d2 <- sharpe_difference(y, x)
check("paired comparison: a strategy against itself = 0 with no uncertainty",
      near(sharpe_difference(x, x)$Difference, 0) && near(sharpe_difference(x, x)$SE, 0))
check("paired comparison: A vs B = -(B vs A), same uncertainty", near(d1$Difference, -d2$Difference) && near(d1$SE, d2$SE))

# --- 4. Real data --------------------------------------------------------------------
mkt <- load_market("data_2.csv", "data_1.csv", start = "2013-01-01", end = "2022-12-31")   # the 2013-2022 window
ind <- compute_indicators(mkt)
sig <- make_benchmarks(ind)
paper <- lapply(sig, function(s) run_backtest(mkt, ind, s, engine_settings("paper")))
smn   <- lapply(sig, function(s) run_backtest(mkt, ind, s))

check("scoring starts on 15 Apr 2014 on the cut", mkt$dates[scoring_window(paper$tsmom, mkt)[1]] == as.IDate("2014-04-15"))
s252 <- sapply(paper, function(b) performance(b, mkt, D = 252)$paper[View == "raw", Sharpe])
check(sprintf("reproduces the engine reference numbers with D = 252 (%.3f / %.3f / %.3f)", s252[1], s252[2], s252[3]),
      all(round(s252, 3) == c(0.359, 1.075, 1.044)))

t0 <- Sys.time()
perf <- lapply(paper, performance, mkt = mkt)
perf_smn <- lapply(smn, performance, mkt = mkt)
secs <- as.numeric(Sys.time() - t0, units = "secs") / 6
check("D = 260 is the default and scales Sharpe by sqrt(260/252)",
      near(sapply(perf, function(p) p$paper[View == "raw", Sharpe]), s252 * sqrt(260 / 252), 1e-9))
rv <- sapply(perf, function(p) p$paper[View == "rescaled", Vol])
check(sprintf("paper preset: rescaled volatility close to 15%% (%.1f%%, %.1f%%, %.1f%%)", 100 * rv[1], 100 * rv[2], 100 * rv[3]),
      all(rv > 0.14 & rv < 0.17))
check("smn preset: no rescaled view (it wouldn't be exact)", all(sapply(perf_smn, function(p) !"rescaled" %in% p$paper$View)))

for (k in names(perf_smn)) {
  p <- perf_smn[[k]]; rl <- p$real_life
  w <- scoring_window(smn[[k]], mkt)
  check(paste0("smn ", k, ": daily returns are the engine's"), identical(p$daily$Return, smn[[k]]$portfolio$Return[w]))
  check(paste0("smn ", k, ": return = return before fees - trading fees - roll fees"),
        near(rl$Return, rl$Return_before_fees - rl$Trading_fees - rl$Roll_fees))
  check(paste0("smn ", k, ": long + short contributions = return before fees"), near(rl$Long_return + rl$Short_return, rl$Return_before_fees))
  check(paste0("smn ", k, ": asset classes add up to the portfolio"),
        near(sum(p$by_group$Return_before_fees), rl$Return_before_fees) && near(sum(p$by_group$Fees), rl$Trading_fees + rl$Roll_fees) &&
        near(sum(p$by_group$Share_of_PL), 1))
  check(paste0("smn ", k, ": instruments add up to their asset class"),
        near(p$by_instrument[, sum(Return_before_fees), by = Group][order(Group)]$V1, p$by_group[order(Group)]$Return_before_fees))
  check(paste0("smn ", k, ": 0 bp costs = Sharpe before fees; break-even cost leaves a zero return"),
        near(p$costs_bps[bps == 0, Sharpe], rl$Sharpe_before_fees) &&
        abs(mean(p$daily$Return_before_fees - p$break_even_bps / 1e4 * p$daily$Turnover)) < 1e-12)
}
pw <- performance(paper$tsmom, mkt, from = "2016-01-01", to = "2018-12-31")
check("from / to are respected", pw$paper$From[1] == as.IDate("2016-01-04") && pw$paper$To[1] == as.IDate("2018-12-31"))
check(sprintf("speed: %.2f s per performance() on the cut", secs), secs < 2)

# --- summary ---------------------------------------------------------------------------
cat("\nThe paper's metrics, paper preset (D = 260):\n")
print(rbindlist(lapply(names(perf), function(k) cbind(Strategy = k, perf[[k]]$paper[, .(View, From, E_Return, Vol, Downside, MDD, Sharpe, Sortino, Calmar, Pct_Positive, AvgP_AvgL)]))), digits = 3)
cat("\nReal-life view, smn preset:\n")
print(rbindlist(lapply(names(perf_smn), function(k) cbind(Strategy = k, perf_smn[[k]]$real_life[, .(Return, Return_before_fees, Sharpe, Sharpe_before_fees, Trading_fees, Roll_fees, Turnover, Holding_days, Gross_exposure)]))), digits = 3)
cat("\nBreak-even trading cost (bp of traded notional), smn preset:", paste(names(perf_smn), round(sapply(perf_smn, `[[`, "break_even_bps"), 1)), "\n")
cat(sprintf("\n%d of %d checks passed\n", sum(results), length(results)))
if (!all(results)) quit(status = 1)
