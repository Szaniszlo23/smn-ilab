# run.R -------------------------------------------------------------------------
# Runs everything, in order: the data, the indicators, the strategies, the
# backtests in both presets, the metrics, and the comparison. Writes one output
# folder: a report page, the charts and the tables.
#
#   Rscript run.R                          the full history (data_2.csv), scored up to 2022
#   Rscript run.R from=2014-04-15          scored on the same days as the old 2013-2022 cut
#   Rscript run.R from=2005-01-01 to=2015-12-31 ladder=false
#   Rscript run.R final=true               the final evaluation, 2023-2024 included
#   Rscript run.R data_2_2013_2022.csv     another price file (here: the old 2013-2022 cut)
#
# 2023-2024 is the untouched final test (methodology rule 2 in the README):
# unless FINAL is TRUE, scoring stops on 31 Dec 2022.
# In RStudio: change the settings below and source the file.
# Afterwards open output/<data name>/report.html.
#
# Strategies: the three benchmarks, plus every CSV file in signals/ (columns
# Date, Symbol, Signal; see signals/README.md). That is how our models come in.
# The functions used here are in R/; the comparison, charts and report page are
# in R/report.R.
# ---------------------------------------------------------------------------

# --- settings ----------------------------------------------------------------------
DATA    <- "data_2.csv"             # smn's price file
SPECS   <- "data_1.csv"             # smn's contract specifications
FROM    <- NULL                     # first scored day, "YYYY-MM-DD"; NULL = the common default
TO      <- NULL                     # last scored day; NULL = the end of the data
SIGNALS <- "signals"                # folder with extra strategies (our models)
LADDER  <- TRUE                     # also go from the paper preset to the smn preset one setting at a time
FINAL   <- FALSE                    # TRUE only for the final evaluation: also score 2023-2024
OUT     <- NULL                     # output folder; NULL = output/<data name> (+ "_final")

# Settings on the command line (name=value) override the ones above.
for (a in commandArgs(trailingOnly = TRUE)) {
  if (!grepl("=", a)) a <- paste0("data=", a)
  key <- toupper(sub("=.*$", "", a)); val <- sub("^[^=]*=", "", a)
  if (!key %in% c("DATA", "SPECS", "FROM", "TO", "SIGNALS", "LADDER", "FINAL", "OUT"))
    stop("Unknown setting on the command line: ", a, call. = FALSE)
  if (key %in% c("LADDER", "FINAL")) {
    val <- as.logical(val); if (is.na(val)) stop(tolower(key), "= must be true or false", call. = FALSE)
  }
  assign(key, val)
}
if (!file.exists("R/engine.R")) stop("Run run.R from the project folder", call. = FALSE)
for (f in c(DATA, SPECS)) if (!file.exists(f)) stop("Data file not found: ", f, call. = FALSE)
if (is.null(OUT)) OUT <- file.path("output", paste0(tools::file_path_sans_ext(basename(DATA)), if (isTRUE(FINAL)) "_final"))

suppressWarnings(suppressPackageStartupMessages({
  source("R/data.R"); source("R/indicators.R"); source("R/benchmarks.R")
  source("R/engine.R"); source("R/metrics.R"); source("R/report.R")
}))
check_output_dir(OUT)                 # fail now, not after the work
TO <- scoring_end(TO, FINAL)          # keeps 2023-2024 out unless FINAL

t_start <- Sys.time()
say <- function(...) cat(sprintf("[%5.1f s] ", as.numeric(Sys.time() - t_start, units = "secs")), ..., "\n", sep = "")

# --- 1. data and indicators -------------------------------------------------------------
mkt <- load_market(DATA, SPECS)
ind <- compute_indicators(mkt)
say("Data: ", DATA, ", ", length(mkt$symbols), " instruments, ", format(min(mkt$dates)), " to ", format(max(mkt$dates)))

# --- 2. strategies: the benchmarks and every signal file ------------------------------
bench      <- make_benchmarks(ind)
files      <- read_signal_files(SIGNALS, mkt, ind)
sig        <- c(bench, files)
strategies <- strategy_table(bench, files, SIGNALS)
say("Strategies: ", paste(strategies$Strategy, collapse = ", "))

# --- 3. backtests, both presets -----------------------------------------------------------
bt <- lapply(sig, function(s) list(paper = run_backtest(mkt, ind, s, engine_settings("paper")),
                                   smn   = run_backtest(mkt, ind, s, engine_settings("smn"))))
say("Backtests: ", length(sig), " strategies x 2 presets")

# --- 4. the common scoring period ------------------------------------------------------
period <- common_period(lapply(bt, `[[`, "paper"), sig, mkt, FROM, TO)
say("Scored on the same days for every strategy: ", format(period$from), " to ", format(period$to), " (", period$days, " days)")
if (!is.null(FROM) && period$from > as.IDate(FROM))
  say("Note: starts after FROM = ", FROM, ", because not every strategy has all its instruments active before ", format(period$from))

# --- 5. metrics -------------------------------------------------------------------------
perf    <- lapply(bt, function(b) lapply(b, performance, mkt = mkt, from = period$from, to = period$to))
rs_from <- rescaled_start(perf)
cost10  <- cost_metrics(lapply(bt, `[[`, "paper"), mkt, period, rs_from, strategies, bps = 10)
rm(bt); invisible(gc())
say("Metrics done")

ladder <- NULL
if (isTRUE(LADDER)) {
  steps  <- ladder_steps()
  ladder <- lapply(setNames(names(sig), names(sig)), function(k) {
    out <- list()
    for (s in names(steps)) {
      out[[s]] <- if (s == names(steps)[1]) perf[[k]]$paper
                  else if (s == names(steps)[length(steps)]) perf[[k]]$smn
                  else performance(run_backtest(mkt, ind, sig[[k]], steps[[s]]), mkt,
                                   from = period$from, to = period$to, rescaled = FALSE)
    }
    out
  })
  say("Ladder: ", length(steps), " steps from the paper preset to the smn preset")
}

# --- 6. comparison, charts, report --------------------------------------------------------
tables <- build_tables(perf, strategies, ladder, cost10)
info <- list(data = basename(DATA), from = period$from, to = period$to, days = period$days, rs_from = rs_from,
             D = DAYS_PER_YEAR, created = format(Sys.time(), "%Y-%m-%d %H:%M"),
             bracket = sprintf("%g%%", 100 * engine_settings("smn")$size_change_bracket),
             holdout = if (!isTRUE(FINAL) && max(mkt$dates) >= as.IDate(HOLDOUT_FROM))
                         "2023 onwards is held out as the final test (methodology rule 2); run with final=true only for the final evaluation."
                       else if (isTRUE(FINAL)) "Final evaluation: 2023 onwards included." else "")
charts <- make_charts(perf, tables, strategies, unique(mkt$specs$Group), info)

prepare_output_dir(OUT)
for (nm in names(tables)) fwrite(tables[[nm]], file.path(OUT, "tables", TABLE_FILES[[nm]]))
for (ch in charts) save_chart(ch, file.path(OUT, "charts"))
saveRDS(list(perf = perf, ladder = ladder, tables = tables, strategies = strategies, period = period, rescaled_from = rs_from),
        file.path(OUT, "performance.rds"))

show_settings <- function(s) paste(names(s), vapply(s, format, ""), sep = " = ", collapse = ", ")
run_info <- c(
  paste0("Created:        ", info$created),
  paste0("Data:           ", DATA, " (", format(min(mkt$dates)), " to ", format(max(mkt$dates)), ", ", length(mkt$symbols), " instruments); specs ", SPECS),
  paste0("Scored:         ", format(period$from), " to ", format(period$to), " (", period$days, " days), the same days for every strategy"),
  paste0("Rescaled view:  from ", format(rs_from), " (once every strategy has 60 days of returns)"),
  paste0("Days per year:  ", DAYS_PER_YEAR),
  paste0("Final test:     ", if (isTRUE(FINAL)) "included (final = TRUE)" else "2023 onwards held out (final = FALSE)"),
  paste0("Strategies:     ", paste(sprintf("%s (%s)", strategies$Strategy, strategies$Source), collapse = "; ")),
  paste0("Paper preset:   ", show_settings(engine_settings("paper"))),
  paste0("smn preset:     ", show_settings(engine_settings("smn"))),
  paste0("Ladder:         ", if (isTRUE(LADDER)) paste(names(ladder_steps()), collapse = " -> ") else "not run"),
  paste0("Command:        Rscript run.R ", paste(commandArgs(trailingOnly = TRUE), collapse = " ")),
  paste0("Software:       ", R.version.string, "; data.table ", packageVersion("data.table"), "; ggplot2 ", packageVersion("ggplot2")),
  sprintf("Run time:       %.0f s", as.numeric(Sys.time() - t_start, units = "secs")))
writeLines(run_info, file.path(OUT, "run_info.txt"))
write_report(OUT, info, tables, charts, strategies, run_info)
say("Wrote ", OUT, ": report.html, ", length(charts), " charts, ", length(tables), " tables")

# --- summary in the console --------------------------------------------------------------
cat("\n")
print(format_table(tables$summary), row.names = FALSE)
cat("\nOpen the report: ", file.path(OUT, "report.html"), "\n", sep = "")
