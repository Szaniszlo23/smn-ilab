# test_engine.R -----------------------------------------------------------------
# Checks for R/engine.R. Run from the project folder:
#   Rscript tests/test_engine.R
# Prints PASS/FAIL per check and exits with an error if any check fails.
# (testthat is not installed, so this uses a small runner of its own.)
# ---------------------------------------------------------------------------

suppressWarnings({
  source("R/data.R"); source("R/indicators.R"); source("R/benchmarks.R"); source("R/engine.R")
})

results <- c()
check <- function(name, ok) {
  ok <- isTRUE(ok)
  cat(if (ok) "PASS " else "FAIL ", name, "\n", sep = "")
  results[name] <<- ok
}
fails <- function(expr) inherits(try(expr, silent = TRUE), "try-error")
near  <- function(a, b, tol = 1e-6) isTRUE(all.equal(as.numeric(a), as.numeric(b), tolerance = tol, scale = 1))
sharpe <- function(r) mean(r) / sd(r) * sqrt(252)

# --- 1. A toy example worked out by hand -------------------------------------
# Two instruments, five days. A: USD, point value 10, fee 2, roll fee 3, rolls on
# day 4. B: point value 5, FX 2 (2 units of its currency per USD), fee 4, holiday
# on day 3, rolls on day 4 (roll fee 1) while it exits. Volatility: A 15%, 12%,
# 12.5%, 15%, 15%; B 30%. Equity 10,000.
# Signals: A +1, +1, +1, -1 (days 1-4); B +1 (day 1), 0 (day 2), +1 (day 4).
#
# Hand calculation (smn preset: open fills, whole contracts, fees, 10% bracket):
#   Day 2: A w = 1*.15/.15/2 = .5, lots = 10000*.5/(10*100) = 5, buy 5 at 101, close 102: +50, fee 10
#          B w = .15/.30/2 = .25, lots = 10000*.25*2/(5*50) = 20, buy at 51, close 52: 20*1*5/2 = +50, fee 40
#          equity 10000 + 100 - 50 = 10050
#   Day 3: A w = .15/.12/2 = .625; contracts per USD vs. at entry: (.625/102)/(.5/100) = 1.23 > 1.10
#          -> adjust: 10050*.625/(10*102) = 6.16 -> 6
#          P&L 5*(103-102)*10 + 6*(101-103)*10 = 50 - 120 = -70, fee 2;  B holiday
#          equity 10050 - 72 = 9978
#   Day 4: A w = .15/.125/2 = .6; (.6/101)/(.625/102) = .97 -> inside the bracket, keep 6; roll fee 6*3 = 18
#          P&L 6*(104-101)*10 + 6*(105-104)*10 = 240
#          B signal of day 2 (0) -> exit 20 at 53 (previous close 52): 20*1*5/2 = +50, fee 40;
#          B also rolls today, but closes: no roll fee (it sells the old contract)
#          equity 9978 + 290 - 58 = 10210
#   Day 5: A reversal: 10210*(-.5)/(10*95) = -5.37 -> -5; P&L 6*(104-105)*10 - 5*(106-104)*10 = -160, fee 11*2 = 22
#          B entry: 10210*.25*2/(5*54) = 18.9 -> 19; P&L 19*(53-55)*5/2 = -95, fee 19*4/2 = 38
#          equity 10210 - 255 - 60 = 9895
toy_dates <- as.IDate("2020-01-01") + 0:4
toy_syms  <- c("A", "B")
tm <- function(a, b) matrix(c(a, b), 5, 2, dimnames = list(as.character(toy_dates), toy_syms))
toy <- list(
  dates = toy_dates, symbols = toy_syms,
  open   = tm(c(99, 101, 103, 104, 104), c(50, 51, NA, 53, 55)),
  close  = tm(c(100, 102, 101, 105, 106), c(50, 52, NA, 54, 53)),
  unadj  = tm(c(100, 102, 101, 95, 96),   c(50, 52, NA, 54, 53)),
  traded = tm(rep(TRUE, 5), c(TRUE, TRUE, FALSE, TRUE, TRUE)),
  roll   = tm(c(FALSE, FALSE, FALSE, TRUE, FALSE), c(FALSE, FALSE, FALSE, TRUE, FALSE)),
  specs  = data.table(Symbol = toy_syms, BigPointV = c(10, 5), CrossRate = c(1, 2),
                      Fees_Trade = c(2, 4), Fees_Roll = c(3, 1)))
toy_ind <- list(vol = tm(c(0.15, 0.12, 0.125, 0.15, 0.15), c(0.30, 0.30, NA, 0.30, 0.30)))
toy_sig <- data.table(Date   = toy_dates[c(1, 2, 3, 4, 1, 2, 4)],
                      Symbol = c("A", "A", "A", "A", "B", "B", "B"),
                      Signal = c(1, 1, 1, -1, 1, 0, 1))
tb <- run_backtest(toy, toy_ind, toy_sig, engine_settings("smn", InitialEquity = 10000))
tp <- tb$portfolio
check("toy: contracts held each day (A, B)",
      near(tb$instruments$Lots * tb$instruments$Position, tm(c(0, 5, 6, 6, -5), c(0, 20, 20, 0, 19))))
check("toy: TotalEquity", near(tp$TotalEquity, c(10000, 10050, 9978, 10210, 9895)))
check("toy: trading fees", near(tp$TradeFeesUSD, c(0, 50, 2, 40, 60)))
check("toy: roll fees (none for B, which closes on its roll day)", near(tp$RollFeesUSD, c(0, 0, 0, 18, 0)))
zero_vol <- toy_ind; zero_vol$vol[1, "A"] <- 0
check("toy: refuses zero volatility", fails(run_backtest(toy, zero_vol, toy_sig, engine_settings("smn", InitialEquity = 10000))))
check("toy: orders (entries, exits, adjustments)",
      near(tp$OrdEnt, c(0, 2, 0, 0, 2)) && near(tp$OrdEx, c(0, 0, 0, 1, 1)) && near(tp$OrdAdj, c(0, 0, 1, 0, 0)))
check("toy: LongPLCum and ShortPLCum",
      near(tp$LongPLCum, c(0, 100, 30, 320, 165)) && near(tp$ShortPLCum, c(0, 0, 0, 0, -100)))
check("toy: NotionalUSD on day 5", near(tb$instruments$NotionalUSD[5, ], c(-4800, 2517.5)))

# --- real data --------------------------------------------------------------------
mkt <- load_market("data_2.csv", "data_1.csv", start = "2013-01-01", end = "2022-12-31")   # the 2013-2022 window
ind <- compute_indicators(mkt)
sig <- make_benchmarks(ind)
nT <- length(mkt$dates); nS <- length(mkt$symbols)

# --- 2. Paper preset = an independent one-line calculation ------------------------
# portfolio return = sum over instruments of w * (price change / previous price),
# w = Signal * 15% / volatility / N, carried over days without a value and
# lagged one day; a day without trading counts as 0 and the next day catches up.
own_prev <- function(m) apply(m, 2, function(x) { i <- which(!is.na(x)); o <- rep(NA_real_, length(x)); o[i[-1]] <- x[i[-length(i)]]; o })
r_price <- (mkt$close - own_prev(mkt$close)) / own_prev(mkt$unadj)
one_line <- function(s) {
  m <- ind$vol; m[] <- NA; m[cbind(as.character(s$Date), s$Symbol)] <- s$Signal
  w <- m * 0.15 / ind$vol
  w <- apply(w, 2, nafill, type = "locf"); w <- rbind(NA, w[-nrow(w), ])
  n <- rowSums(!is.na(w)); w[is.na(w)] <- 0; r <- r_price; r[is.na(r)] <- 0
  ifelse(n > 0, rowSums(w * r) / n, 0)
}
paper <- lapply(sig, function(s) run_backtest(mkt, ind, s, engine_settings("paper")))
for (k in names(sig))
  check(paste0("paper preset matches the one-line calculation: ", k),
        max(abs(paper[[k]]$portfolio$Return - one_line(sig[[k]]))) < 1e-12)

# --- 3. Look-ahead ---------------------------------------------------------------
# A signal that knows the next day's move must look impossibly good (so the test
# can detect cheating); the honest version of it (today's move) must not.
start <- which(paper$long_only$portfolio$N >= nS)[1]
win <- start:nT
ok <- eligible(ind)
next_own <- function(m) apply(m, 2, function(x) { i <- which(!is.na(x)); o <- rep(NA_real_, length(x)); o[i[-length(i)]] <- x[i[-1]]; o })
mk_sig <- function(m) { m[!ok | is.na(m)] <- NA; idx <- which(!is.na(m), arr.ind = TRUE)
  data.table(Date = mkt$dates[idx[, 1]], Symbol = colnames(m)[idx[, 2]], Signal = m[idx]) }
cheat  <- run_backtest(mkt, ind, mk_sig(sign(next_own(r_price))), engine_settings("paper"))
honest <- run_backtest(mkt, ind, mk_sig(sign(r_price)), engine_settings("paper"))
s_cheat <- sharpe(cheat$portfolio$Return[win]); s_honest <- sharpe(honest$portfolio$Return[win])
check(sprintf("look-ahead: signal knowing tomorrow is caught (Sharpe %.1f > 5)", s_cheat), s_cheat > 5)
check(sprintf("look-ahead: signal from today's move is ordinary (Sharpe %.2f)", s_honest), abs(s_honest) < 1.5)

# --- 4. Bookkeeping (smn preset) -----------------------------------------------------
t0 <- Sys.time()
smn <- lapply(sig, function(s) run_backtest(mkt, ind, s))
secs <- as.numeric(Sys.time() - t0, units = "secs") / length(sig)
for (k in names(sig)) {
  p <- smn[[k]]$portfolio; m <- smn[[k]]$instruments
  eq_prev <- c(1e8, p$TotalEquity[-nT])
  check(paste0("smn ", k, ": equity = yesterday + P&L - fees, every day"),
        near(p$TotalEquity, eq_prev + p$PLUSD - p$TradeFeesUSD - p$RollFeesUSD, 1e-4))
  check(paste0("smn ", k, ": LongPLCum + ShortPLCum = cumulative P&L"),
        near(p$LongPLCum + p$ShortPLCum, cumsum(p$PLUSD), 1e-4))
  check(paste0("smn ", k, ": whole contracts only"), all(m$Lots == round(m$Lots)))
  nt <- !mkt$traded
  check(paste0("smn ", k, ": nothing happens on days an instrument doesn't trade"),
        !any(m$OrderEntry[nt] | m$OrderExit[nt] | m$OrderAdjustment[nt]) && all(m$PL[nt] == 0) &&
        all((m$Lots * m$Position)[-1, ][nt[-1, ]] == (m$Lots * m$Position)[-nT, ][nt[-1, ]]))
  adj <- which(m$OrderAdjustment, arr.ind = TRUE)
  ratio <- (m$Target[adj] / eq_prev[adj[, 1]]) / m$SizeOpen[cbind(adj[, 1] - 1, adj[, 2])]
  check(paste0("smn ", k, ": adjustments only when the size moved more than 10%"),
        all(abs(ratio - 1) > 0.10 - 1e-12))
  held <- (m$Lots * m$Position)[win, ]; tgt <- m$Target[win, ]; sel <- mkt$traded[win, ] & held != 0 & abs(tgt) >= 5
  check(paste0("smn ", k, ": positions stay close to the target (95% within 12%)"),
        quantile(abs(held[sel] / tgt[sel] - 1), 0.95) < 0.12)
}
check(sprintf("speed: %.2f s per backtest on the cut", secs), secs < 5)

zero <- copy(sig$tsmom)[, Signal := 0]
z <- run_backtest(mkt, ind, zero)$portfolio
check("all signals 0: no orders, no fees, equity unchanged",
      all(z$OrdEnt == 0) && all(z$TradeFeesUSD == 0) && all(z$TotalEquity == 1e8))
lo <- run_backtest(mkt, ind, sig$tsmom, engine_settings("smn", ddir = 2))$instruments
so <- run_backtest(mkt, ind, sig$tsmom, engine_settings("smn", ddir = 3))$instruments
check("ddir = 2 holds no shorts, ddir = 3 no longs", all(lo$Position >= 0) && all(so$Position <= 0))

# --- 5. Bad input is refused ------------------------------------------------------
bad <- copy(sig$tsmom)
check("refuses a signal above 1",          fails(run_backtest(mkt, ind, copy(bad)[1, Signal := 1.5])))
check("refuses an unknown symbol",         fails(run_backtest(mkt, ind, copy(bad)[1, Symbol := "XYZ"])))
check("refuses duplicate rows",            fails(run_backtest(mkt, ind, rbind(bad, bad[1]))))
hol <- which(!mkt$traded[, "GC"])[1]
check("refuses a signal on a non-trading day",
      fails(run_backtest(mkt, ind, rbind(bad, data.table(Date = mkt$dates[hol], Symbol = "GC", Signal = 1)))))
check("refuses an unknown setting",        fails(engine_settings("smn", bracket = 0.2)))

# --- summary -----------------------------------------------------------------------
cat("\nSharpe ratios from", as.character(mkt$dates[start]), "(all instruments active):\n")
for (k in names(sig)) cat(sprintf("  %-9s paper preset %.3f | smn preset %.3f\n", k,
  sharpe(paper[[k]]$portfolio$Return[win]), sharpe(smn[[k]]$portfolio$Return[win])))
cat(sprintf("\n%d of %d checks passed\n", sum(results), length(results)))
if (!all(results)) quit(status = 1)
