# test_run.R -------------------------------------------------------------------
# Checks for run.R and R/report.R. Run from the project folder:
#   Rscript tests/test_run.R
# Runs run.R a few times into a temporary folder (about a minute). The full run
# uses run.R's defaults: all of data_2.csv, scored up to 2022.
# ---------------------------------------------------------------------------

suppressWarnings(suppressPackageStartupMessages({
  source("R/data.R"); source("R/indicators.R"); source("R/benchmarks.R")
  source("R/engine.R"); source("R/metrics.R"); source("R/report.R")
}))

results <- c()
check <- function(name, ok) {
  ok <- isTRUE(ok)
  cat(if (ok) "PASS " else "FAIL ", name, "\n", sep = "")
  results[name] <<- ok
}
fails <- function(expr) inherits(tryCatch(expr, error = function(e) e), "error")

tmp <- tempfile("ilab_test_run_"); dir.create(tmp)
rscript <- file.path(R.home("bin"), "Rscript")
run <- function(...) {
  out <- suppressWarnings(system2(rscript, c("run.R", ...), stdout = TRUE, stderr = TRUE))
  list(ok = is.null(attr(out, "status")), text = out)
}

# The checks of the functions (sections 2, 4, 5) use the 2013-2022 window: faster.
mkt <- suppressMessages(load_market("data_2.csv", "data_1.csv", start = "2013-01-01", end = "2022-12-31"))
ind <- compute_indicators(mkt)
sig <- make_benchmarks(ind)

# --- 1. A full run, with a signal file that is a copy of TSMOM -----------------------
# (a copy of TSMOM on all of data_2.csv, so it starts and ends where TSMOM does)
sigdir <- file.path(tmp, "signals"); dir.create(sigdir)
full <- suppressMessages(load_market("data_2.csv", "data_1.csv"))
fwrite(make_benchmarks(compute_indicators(full))$tsmom, file.path(sigdir, "tsmom_copy.csv"))
rm(full)
out <- file.path(tmp, "out")
r1 <- run(paste0("signals=", sigdir), paste0("out=", out))
check("run.R finishes", r1$ok)
if (!r1$ok) cat(tail(r1$text, 20), sep = "\n")

charts <- c("01_growth.png", "02_growth_rescaled.png", "03_drawdowns.png", "04_sharpe.png", "05_sharpe_differences.png",
            "06_sharpe_by_year.png", "07_costs.png", "08_asset_classes.png", "09_ladder.png")
expected <- c("report.html", "run_info.txt", "performance.rds", file.path("tables", TABLE_FILES), file.path("charts", charts))
sizes <- file.size(file.path(out, expected))
check(sprintf("every table and chart is written and not empty (%d files)", length(expected)), all(!is.na(sizes) & sizes > 0))
html <- paste(readLines(file.path(out, "report.html"), warn = FALSE), collapse = "\n")
check("report.html is one file with all 9 charts inside",
      lengths(regmatches(html, gregexpr("data:image/png;base64", html, fixed = TRUE))) == 9)

pm  <- fread(file.path(out, "tables", "02_paper_metrics.csv"))
pmr <- fread(file.path(out, "tables", "03_paper_metrics_rescaled.csv"))
b   <- c("Long only", "TSMOM", "MACD")
s_paper <- pm[Preset == "paper"][match(b, Strategy), Sharpe]
s_smn   <- pm[Preset == "smn"][match(b, Strategy), Sharpe]
check(sprintf("benchmarks reproduce the reference numbers on 1996-2022 (paper %.3f / %.3f / %.3f, smn %.3f / %.3f / %.3f)",
              s_paper[1], s_paper[2], s_paper[3], s_smn[1], s_smn[2], s_smn[3]),
      all(round(s_paper, 3) == c(0.620, 1.221, 1.084)) && all(round(s_smn, 3) == c(0.265, 0.415, 0.500)))
check("every row of a table covers the same days (raw 12 Apr 1996 to 30 Dec 2022: 2023-2024 held out; rescaled from one common day)",
      uniqueN(pm[, .(From, To, Days)]) == 1 && pm$From[1] == as.IDate("1996-04-12") && pm$To[1] == as.IDate("2022-12-30") &&
      uniqueN(pmr[, .(From, To, Days)]) == 1)
cols <- setdiff(names(pm), "Strategy")
check("a signal file that copies TSMOM gives exactly TSMOM's numbers",
      isTRUE(all.equal(pm[Strategy == "tsmom_copy", ..cols], pm[Strategy == "TSMOM", ..cols], check.attributes = FALSE)))
sd <- fread(file.path(out, "tables", "05_sharpe_differences.csv"))
cp <- sd[Strategy == "tsmom_copy" & Versus == "TSMOM"]
check("... and a Sharpe difference of 0 with no uncertainty, in both presets",
      nrow(cp) == 2 && all(abs(cp$Difference) < 1e-12) && all(abs(cp$SE) < 1e-6) && all(!cp$Clear))   # SE ~5e-9: rounding
check("every pair of strategies is compared once per preset (4 strategies: 6 pairs x 2)", nrow(sd) == 12)
ld <- fread(file.path(out, "tables", "08_ladder.csv"))
first <- ld[, .SD[1], by = Strategy]; last <- ld[, .SD[.N], by = Strategy]
check("the ladder starts at the paper preset and ends at the smn preset",
      isTRUE(all.equal(first$Sharpe, pm[Preset == "paper"][match(first$Strategy, Strategy), Sharpe])) &&
      isTRUE(all.equal(last$Sharpe, pm[Preset == "smn"][match(last$Strategy, Strategy), Sharpe])))
c10 <- fread(file.path(out, "tables", "04_paper_metrics_10bp.csv"))
cst <- fread(file.path(out, "tables", "07_costs.csv"))
check("the 10 bp table (Exhibit 8) agrees with the cost table at 10 bp",
      isTRUE(all.equal(c10[View == "raw"][match(b, Strategy), Sharpe], cst[Preset == "paper"][match(b, Strategy), `10bp`])))
sm <- fread(file.path(out, "tables", "01_summary.csv"))
check("the summary agrees with the detailed tables",
      isTRUE(all.equal(sm[match(b, Strategy), Sharpe_smn], s_smn)) &&
      isTRUE(all.equal(sm[match(b, Strategy), Sharpe_paper_rescaled], pmr[match(b, Strategy), Sharpe])))
info <- readLines(file.path(out, "run_info.txt"))
check("run_info.txt names the signal file", any(grepl("tsmom_copy (", info, fixed = TRUE)))

# --- 2. A bad signal file stops the run, with the file's name -------------------------
bad_dir <- file.path(tmp, "bad"); dir.create(bad_dir)
bad <- copy(sig$tsmom[1:500]); bad[5, Signal := 2]
fwrite(bad, file.path(bad_dir, "bad_model.csv"))
r2 <- run(paste0("signals=", bad_dir), paste0("out=", file.path(tmp, "out_bad")))
check("a bad signal file stops the run and the message names the file", !r2$ok && any(grepl("bad_model.csv", r2$text, fixed = TRUE)))
check("... and nothing is written", !dir.exists(file.path(tmp, "out_bad")))

# --- 3. The output folder is protected -------------------------------------------------
foreign <- file.path(tmp, "notes"); dir.create(foreign); writeLines("keep me", file.path(foreign, "notes.txt"))
r3 <- run(paste0("out=", foreign))
check("run.R refuses to clear a folder it didn't write", !r3$ok && file.exists(file.path(foreign, "notes.txt")))
check("... or the project folder, or a folder above it", fails(check_output_dir(".")) && fails(check_output_dir("..")))
check("an unknown command-line setting is refused", !run("colour=blue")$ok)

# --- 4. The common scoring period ------------------------------------------------------
paper <- function(s) run_backtest(mkt, ind, s, engine_settings("paper"))
late  <- sig$tsmom[Date >= as.IDate("2018-01-01")]
early <- sig$tsmom[Date <= as.IDate("2020-06-30")]
bt_full <- paper(sig$tsmom); bt_late <- paper(late)
p1 <- common_period(list(a = bt_full), list(a = sig$tsmom), mkt)
check("one strategy: from its default start (15 Apr 2014) to the end of the data",
      p1$from == as.IDate("2014-04-15") && p1$to == max(mkt$dates))
p2 <- common_period(list(a = bt_full, b = bt_late), list(a = sig$tsmom, b = late), mkt)
check(sprintf("a strategy that starts later moves the start for everyone (%s)", p2$from),
      p2$from == mkt$dates[scoring_window(bt_late, mkt)[1]] && p2$from > as.IDate("2018-01-01"))
p3 <- common_period(list(a = bt_full, b = bt_full), list(a = sig$tsmom, b = early), mkt)
check("a strategy whose signals end earlier moves the end for everyone", p3$to == max(early$Date))
p4 <- common_period(list(a = bt_full), list(a = sig$tsmom), mkt, from = "2010-01-01", to = "2019-12-31")
p5 <- common_period(list(a = bt_full), list(a = sig$tsmom), mkt, from = "2016-03-01")
check("FROM earlier than a strategy's start can't move the start back; a later FROM and TO are used",
      p4$from == as.IDate("2014-04-15") && p4$to == max(mkt$dates[mkt$dates <= as.IDate("2019-12-31")]) &&
      p5$from == min(mkt$dates[mkt$dates >= as.IDate("2016-03-01")]))

no_cs1 <- sig$tsmom[Symbol != "CS1"]
e <- tryCatch(common_period(list(TSMOM = bt_full, no_cheese = paper(no_cs1)), list(TSMOM = sig$tsmom, no_cheese = no_cs1), mkt),
              error = conditionMessage)
check("a model that leaves out an instrument is refused, naming the model and the instrument",
      is.character(e) && grepl("no_cheese", e) && grepl("CS1", e))
empty_dir <- file.path(tmp, "empty"); dir.create(empty_dir); fwrite(sig$tsmom[0], file.path(empty_dir, "empty_model.csv"))
e <- tryCatch(read_signal_files(empty_dir, mkt, ind), error = conditionMessage)
check("an empty signal file is refused, with its name", is.character(e) && grepl("empty_model.csv", e) && grepl("no rows", e))

check("2023-2024 stays out unless final: scoring ends on 31 Dec 2022",
      scoring_end(NULL, FALSE) == "2022-12-31" && scoring_end("2024-06-30", FALSE) == "2022-12-31" &&
      scoring_end("2018-12-31", FALSE) == "2018-12-31" && is.null(scoring_end(NULL, TRUE)))

# --- 5. Strategy names and colours -------------------------------------------------------
check("a signal file with a benchmark's name is refused", fails(strategy_table(sig, list(TSMOM = sig$tsmom), "signals")))
check("more than 8 strategies are refused (one colour each)",
      fails(strategy_table(sig, setNames(rep(list(sig$tsmom), 6), paste0("m", 1:6)), "signals")))
st <- strategy_table(sig, list(lstm = sig$tsmom), "signals")
check("colour follows the strategy: benchmarks keep slots 1-3, a model file gets slot 4",
      identical(st$Color, SERIES_COLORS[1:4]) && st$Strategy[4] == "lstm")

unlink(tmp, recursive = TRUE)
cat(sprintf("\n%d of %d checks passed\n", sum(results), length(results)))
if (!all(results)) quit(status = 1)
