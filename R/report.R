# report.R ----------------------------------------------------------------------
# What run.R uses to compare strategies: the list of strategies, the common
# scoring period, the comparison tables, the charts and the report page.
# Nothing here runs on its own; run.R calls these functions in order.
#
# Needs engine.R and metrics.R, and the packages data.table, ggplot2 and scales.
# Used when installed: ggrepel (labels at line ends), ragg (sharper PNGs),
# base64enc (charts embedded in report.html, so the page is a single file).
# ---------------------------------------------------------------------------

library(data.table)
library(ggplot2)

PRESETS          <- c("paper", "smn")
PRESET_LABELS    <- c(paper = "Paper preset", smn = "smn preset")
BENCHMARK_LABELS <- c(long_only = "Long only", tsmom = "TSMOM", macd = "MACD")

# Colours: the reference categorical palette of our chart guide, in its fixed
# order (the order is what keeps neighbouring colours apart for colour-blind
# readers). Colour follows the strategy: the benchmarks always get slots 1-3,
# signal files the next ones. At most 8 strategies per run.
SERIES_COLORS <- c("#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#008a17", "#6a4ce2", "#ec4647")
INK <- c(primary = "#191919", secondary = "#666666", grid = "#e7e7e7", axis = "#c2c2c2",
         muted = "#b5b5b5", mid = "#efefef")

# --- strategies -------------------------------------------------------------------

# Every .csv file in `dir` is a strategy, named after the file. Columns: Date
# (YYYY-MM-DD), Symbol, Signal. The engine's checks run here, so a bad file stops
# the run straight away with its name in the message.
read_signal_files <- function(dir, mkt, ind) {
  if (is.null(dir) || !dir.exists(dir)) return(list())
  files <- sort(list.files(dir, pattern = "\\.csv$", full.names = TRUE))
  out <- list()
  for (f in files) {
    out[[tools::file_path_sans_ext(basename(f))]] <- tryCatch({
      x <- fread(f, colClasses = list(character = intersect(c("Date", "Symbol"), names(fread(f, nrows = 0)))))
      if (!all(c("Date", "Symbol", "Signal") %in% names(x))) stop("needs the columns Date, Symbol, Signal")
      if (!nrow(x)) stop("the file has no rows")
      x <- x[, .(Date = as.IDate(Date), Symbol, Signal = suppressWarnings(as.numeric(Signal)))]
      if (anyNA(x$Date)) stop("unreadable dates (write them as YYYY-MM-DD)")
      invisible(signal_matrix(mkt, ind, x))           # the engine's own checks
      x
    }, error = function(e) stop("Signal file ", f, ": ", conditionMessage(e), call. = FALSE))
  }
  out
}

strategy_table <- function(benchmarks, files, dir) {
  keys   <- c(names(benchmarks), names(files))
  labels <- c(ifelse(is.na(BENCHMARK_LABELS[names(benchmarks)]), names(benchmarks), BENCHMARK_LABELS[names(benchmarks)]),
              names(files))
  if (anyDuplicated(tolower(labels)))
    stop("Two strategies have the same name: ", paste(labels[duplicated(tolower(labels))], collapse = ", "),
         ". Rename the signal file.", call. = FALSE)
  if (length(keys) > length(SERIES_COLORS))
    stop("At most ", length(SERIES_COLORS), " strategies in one run (one colour each); move some files out of ", dir, call. = FALSE)
  data.table(Key = keys, Strategy = unname(labels),
             Source = c(rep("R/benchmarks.R", length(benchmarks)), if (length(files)) file.path(dir, paste0(names(files), ".csv"))),
             Color = SERIES_COLORS[seq_along(keys)])
}

# --- the common scoring period ----------------------------------------------------

# Every strategy is scored on the same days.
#   start: the latest of the strategies' own default starts (see scoring_window()
#          in metrics.R), or `from` if that is later;
#   end:   the earliest last signal date, or `to` if that is earlier.
# A model whose signals cover only its test period therefore sets the period
# for everyone. A strategy that never gives a signal for an instrument trading at
# the start of the data has no default start; it is refused with the instrument's
# name (every strategy must trade the same instruments, methodology rule 5).
common_period <- function(bts, sigs, mkt, from = NULL, to = NULL) {
  starts <- vapply(names(bts), function(k) tryCatch(scoring_window(bts[[k]], mkt)[1], error = function(e) {
    present <- which(apply(mkt$traded, 2, function(x) which(x)[1]) <= 5)
    never   <- present[colSums(!is.na(bts[[k]]$instruments$Signal[, present, drop = FALSE])) == 0]
    stop("Strategy ", k, " never has a signal for every instrument that trades at the start of the data",
         if (length(never)) paste0(" (none at all for ", paste(mkt$symbols[never], collapse = ", "), ")"),
         ". Every strategy must cover the same instruments (methodology rule 5); send Signal = 0 for no view.",
         call. = FALSE)
  }), integer(1))
  i0 <- max(starts)
  if (!is.null(from)) {
    i_from <- which(mkt$dates >= as.IDate(from))[1]
    if (is.na(i_from)) stop("FROM is after the end of the data", call. = FALSE)
    i0 <- max(i0, i_from)
  }
  i1 <- min(vapply(sigs, function(s) match(max(s$Date), mkt$dates), integer(1)))
  if (!is.null(to)) i1 <- min(i1, max(which(mkt$dates <= as.IDate(to))))
  if (!is.finite(i1) || i1 <= i0) stop("The scoring period is empty (check FROM / TO and the signal files' dates)", call. = FALSE)
  list(from = mkt$dates[i0], to = mkt$dates[i1], days = i1 - i0 + 1L,
       starts = setNames(mkt$dates[starts], names(bts)))
}

# Methodology rule 2: 2023-2024 stays untouched until the final evaluation.
# Unless `final` is TRUE, scoring ends the day before `holdout_from`.
HOLDOUT_FROM <- "2023-01-01"
scoring_end <- function(to, final, holdout_from = HOLDOUT_FROM) {
  if (isTRUE(final)) return(to)
  last_dev <- as.IDate(holdout_from) - 1L
  format(if (is.null(to)) last_dev else min(as.IDate(to), last_dev))
}

# The rescaled view needs 60 days of a strategy's own returns; it starts once
# every strategy has them.
rescaled_start <- function(perf) {
  as.IDate(max(vapply(perf, function(p) as.integer(p$paper$daily[!is.na(Return_rescaled), min(Date)]), integer(1))))
}

# --- the ladder: from the paper preset to the smn preset, one setting at a time ------

# Each step keeps the ones before it, so the last step is the smn preset.
# Fees come last: what they cost depends on how much the other settings trade.
ladder_steps <- function() {
  smn <- engine_settings("smn")
  s2 <- list(whole_lots = smn$whole_lots)
  s3 <- c(s2, size_change_bracket = smn$size_change_bracket)
  s4 <- c(s3, trade_at_open = smn$trade_at_open)
  steps <- list(engine_settings("paper"), do.call(engine_settings, c("paper", s2)),
                do.call(engine_settings, c("paper", s3)), do.call(engine_settings, c("paper", s4)), smn)
  names(steps) <- c("Paper preset", "+ whole contracts", sprintf("+ %g%% bracket", 100 * smn$size_change_bracket),
                    "+ open fills", "+ fees = smn preset")
  steps
}

# The paper's metrics with a trading cost of `bps` basis points of traded value
# (the paper's Exhibit 8 uses 10 bp), paper preset, raw and rescaled.
cost_metrics <- function(bts, mkt, period, rs_from, strategies, bps = 10) {
  rbindlist(lapply(names(bts), function(k) {
    x  <- returns_with_cost(bts[[k]], mkt, bps)
    w  <- which(mkt$dates >= period$from & mkt$dates <= period$to)
    ws <- which(mkt$dates >= rs_from & mkt$dates <= period$to)
    lab <- strategies$Strategy[match(k, strategies$Key)]
    rbind(cbind(data.table(Strategy = lab, Preset = "paper", View = "raw", Cost_bps = bps,
                           From = mkt$dates[w[1]], To = mkt$dates[w[length(w)]]), paper_metrics(x[w])),
          cbind(data.table(Strategy = lab, Preset = "paper", View = "rescaled", Cost_bps = bps,
                           From = mkt$dates[ws[1]], To = mkt$dates[ws[length(ws)]]), paper_metrics(rescale_returns(x)[ws])))
  }))
}

# --- the comparison tables -----------------------------------------------------------

# perf[[strategy key]][[preset]] = performance(); ladder[[key]][[step]] = performance()
build_tables <- function(perf, strategies, ladder = NULL, cost10 = NULL) {
  keys <- strategies$Key
  lab  <- function(k) strategies$Strategy[match(k, strategies$Key)]
  each <- function(f) rbindlist(lapply(keys, function(k) rbindlist(lapply(PRESETS, function(p)
    cbind(data.table(Strategy = lab(k), Preset = p), f(perf[[k]][[p]]))))))
  tb <- list()

  tb$paper_metrics <- each(function(x) x$paper[View == "raw", !"View"])

  rs_from <- rescaled_start(perf)
  tb$paper_metrics_rescaled <- rbindlist(lapply(keys, function(k) {
    d <- perf[[k]]$paper$daily[Date >= rs_from]
    cbind(data.table(Strategy = lab(k), Preset = "paper", From = d$Date[1], To = d$Date[nrow(d)]),
          paper_metrics(d$Return_rescaled))
  }))

  if (!is.null(cost10)) tb$paper_metrics_10bp <- cost10

  # every pair of strategies, later minus earlier (models come after the benchmarks)
  tb$sharpe_differences <- rbindlist(lapply(PRESETS, function(p) {
    if (length(keys) < 2) return(NULL)
    rbindlist(lapply(2:length(keys), function(j) rbindlist(lapply(1:(j - 1), function(i) {
      a <- perf[[keys[j]]][[p]]$daily; b <- perf[[keys[i]]][[p]]$daily
      stopifnot(identical(a$Date, b$Date))
      d <- sharpe_difference(a$Return, b$Return)
      data.table(Preset = p, Strategy = lab(keys[j]), Versus = lab(keys[i]),
                 Sharpe_strategy = perf[[keys[j]]][[p]]$paper[View == "raw", Sharpe],
                 Sharpe_versus   = perf[[keys[i]]][[p]]$paper[View == "raw", Sharpe],
                 d[, .(Difference, SE, Low, High, Correlation, Days)],
                 Clear = d$Low > 0 | d$High < 0)
    }))))
  }))

  tb$real_life <- each(function(x) cbind(x$real_life, Break_even_bps = x$break_even_bps))
  tb$costs <- each(function(x) cbind(as.data.table(as.list(setNames(x$costs_bps$Sharpe, paste0(x$costs_bps$bps, "bp")))),
                                     Break_even_bps = x$break_even_bps))

  if (!is.null(ladder))
    tb$ladder <- rbindlist(lapply(keys, function(k) rbindlist(lapply(names(ladder[[k]]), function(s) {
      x <- ladder[[k]][[s]]
      cbind(data.table(Strategy = lab(k), Step = s),
            x$paper[View == "raw", .(E_Return, Vol, MDD, Sharpe)],
            x$real_life[, .(Trading_fees, Roll_fees, Turnover, Entries_per_year, Exits_per_year, Adjustments_per_year)])
    }))))

  tb$by_year       <- each(function(x) x$by_year)
  tb$by_group      <- each(function(x) x$by_group)
  tb$by_instrument <- each(function(x) x$by_instrument)

  # the headline: one row per strategy
  tb$summary <- rbindlist(lapply(keys, function(k) {
    pp <- perf[[k]]$paper; sm <- perf[[k]]$smn
    data.table(Strategy = lab(k),
               Sharpe_paper           = pp$paper[View == "raw", Sharpe],
               Sharpe_paper_rescaled  = tb$paper_metrics_rescaled$Sharpe[match(lab(k), tb$paper_metrics_rescaled$Strategy)],
               Sharpe_smn_before_fees = sm$real_life$Sharpe_before_fees,
               Sharpe_smn             = sm$paper[View == "raw", Sharpe],
               Return_smn             = sm$paper[View == "raw", E_Return],
               Vol_smn                = sm$paper[View == "raw", Vol],
               MDD_smn                = sm$paper[View == "raw", MDD],
               Fees_smn               = sm$real_life$Trading_fees + sm$real_life$Roll_fees,
               Turnover_smn           = sm$real_life$Turnover,
               Break_even_bps_smn     = sm$break_even_bps)
  }))

  order <- c("summary", "paper_metrics", "paper_metrics_rescaled", "paper_metrics_10bp", "sharpe_differences",
             "real_life", "costs", "ladder", "by_year", "by_group", "by_instrument")
  tb[intersect(order, names(tb))]
}

# --- charts --------------------------------------------------------------------------

theme_report <- function() {
  theme_minimal(base_size = 11) +
    theme(text               = element_text(colour = INK[["primary"]]),
          plot.title         = element_text(face = "bold", size = 15, margin = margin(b = 4)),
          plot.subtitle      = element_text(colour = INK[["secondary"]], size = 10.5, margin = margin(b = 12), lineheight = 1.15),
          plot.caption       = element_text(colour = INK[["secondary"]], size = 8.5, hjust = 0, margin = margin(t = 12)),
          plot.title.position = "plot", plot.caption.position = "plot",
          axis.text          = element_text(colour = INK[["secondary"]], size = 9),
          axis.title         = element_text(colour = INK[["secondary"]], size = 9.5),
          panel.grid.major   = element_line(colour = INK[["grid"]], linewidth = 0.3),
          panel.grid.minor   = element_blank(),
          strip.text         = element_text(face = "bold", hjust = 0, size = 10.5, margin = margin(b = 6)),
          legend.position    = "top", legend.justification = "left", legend.title = element_blank(),
          legend.text        = element_text(colour = INK[["secondary"]], size = 9.5),
          legend.margin      = margin(0, 0, 4, 0),
          plot.background    = element_rect(fill = "white", colour = NA),
          panel.spacing      = unit(1.6, "lines"),
          plot.margin        = margin(16, 20, 12, 16))
}

strategy_colours <- function(strategies) setNames(strategies$Color, strategies$Strategy)

# labels at the ends of lines, in the text colour (the dot beside it carries the colour)
end_labels <- function(ends, nudge, x_end) {
  if (requireNamespace("ggrepel", quietly = TRUE))
    ggrepel::geom_text_repel(data = ends, aes(label = label), colour = INK[["primary"]], size = 3.1,
                             hjust = 0, direction = "y", nudge_x = nudge, xlim = c(x_end + nudge, NA),
                             segment.colour = INK[["axis"]],
                             segment.size = 0.3, min.segment.length = 0.3, box.padding = 0.2,
                             seed = 1, show.legend = FALSE)
  else geom_text(data = ends, aes(label = label), colour = INK[["primary"]], size = 3.1, hjust = 0,
                 nudge_x = nudge, show.legend = FALSE)
}
# date axis ticks only inside the data (the right margin holds the labels)
date_breaks_inside <- function(last) function(lims) { b <- scales::breaks_pretty(6)(lims); b[b <= last] }
pct_label <- scales::label_percent(accuracy = 1, style_negative = "minus")

end_dots <- function(ends) geom_point(data = ends, aes(fill = Strategy), shape = 21, colour = "white",
                                      size = 2.8, stroke = 0.9, show.legend = FALSE)

log_breaks_nice <- function(lims) {
  if (lims[2] / lims[1] > 6) return(scales::breaks_log(6)(lims))
  b <- pretty(lims, 6); b[b > 0]
}
times_label <- function(x) paste0(format(x, trim = TRUE, drop0trailing = TRUE), "×")

chart_growth <- function(d, strategies, title, subtitle, caption) {
  d <- copy(d)[, Strategy := factor(Strategy, strategies$Strategy)]
  ends <- d[, .SD[.N], by = .(Strategy, Panel)][, label := sprintf(ifelse(Equity >= 10, "%s  %.0f×", "%s  %.2f×"), Strategy, Equity)]
  span <- as.numeric(diff(range(d$Date)))
  n_panels <- uniqueN(d$Panel)
  ggplot(d, aes(Date, Equity, colour = Strategy)) +
    geom_hline(yintercept = 1, colour = INK[["axis"]], linewidth = 0.35) +
    geom_line(linewidth = 0.6, lineend = "round", linejoin = "round") +
    end_dots(ends) + end_labels(ends, nudge = span * 0.02, x_end = as.numeric(max(d$Date))) +
    facet_wrap(~ Panel, nrow = 1) +
    scale_y_log10(breaks = log_breaks_nice, labels = times_label) +
    scale_x_date(breaks = date_breaks_inside(max(d$Date)), labels = scales::label_date("%Y"),
                 expand = expansion(mult = c(0.01, if (n_panels > 1) 0.36 else 0.2))) +
    scale_colour_manual(values = strategy_colours(strategies), breaks = strategies$Strategy) +
    scale_fill_manual(values = strategy_colours(strategies)) +
    labs(title = title, subtitle = subtitle, caption = caption, x = NULL, y = "Growth of 1 (log scale)") +
    theme_report()
}

chart_drawdowns <- function(d, strategies, caption) {
  d <- copy(d)[, Strategy := factor(Strategy, strategies$Strategy)]
  worst <- d[, .SD[which.max(Drawdown)], by = .(Strategy, Panel)]
  ggplot(d, aes(Date, -Drawdown)) +
    geom_area(aes(fill = Strategy), alpha = 0.12) +
    geom_line(aes(colour = Strategy), linewidth = 0.4) +
    geom_point(data = worst, aes(fill = Strategy), shape = 21, colour = "white", size = 2.6, stroke = 0.8) +
    geom_text(data = worst, aes(label = sprintf("−%.1f%%", 100 * Drawdown)), vjust = 1.8, size = 3,
              colour = INK[["primary"]]) +
    facet_grid(Strategy ~ Panel, switch = "y") +
    scale_y_continuous(labels = pct_label, expand = expansion(mult = c(0.3, 0.05))) +
    scale_colour_manual(values = strategy_colours(strategies)) +
    scale_fill_manual(values = strategy_colours(strategies)) +
    labs(title = "Drawdowns",
         subtitle = "How far each strategy was below its previous peak. The dot marks the deepest point.",
         caption = caption, x = NULL, y = NULL) +
    theme_report() +
    theme(legend.position = "none", strip.placement = "outside",
          strip.text.y.left = element_text(angle = 0, hjust = 1, vjust = 0.5, face = "bold", size = 10))
}

chart_ranges <- function(d, colour_by, values, title, subtitle, caption, xlab, label_fmt = "%.2f", legend = FALSE) {
  ggplot(d, aes(y = Row)) +
    geom_vline(xintercept = 0, colour = INK[["axis"]], linewidth = 0.4) +
    geom_segment(aes(x = Low, xend = High, yend = Row, colour = .data[[colour_by]]), linewidth = 1, lineend = "round") +
    geom_point(aes(x = Value, fill = .data[[colour_by]]), shape = 21, colour = "white", size = 3.6, stroke = 1) +
    geom_text(aes(x = Value, label = sub("^-", "\u2212", sprintf(label_fmt, Value))), vjust = -1.25, size = 3, colour = INK[["primary"]]) +
    facet_wrap(~ Panel, nrow = 1) +
    scale_colour_manual(values = values, aesthetics = c("colour", "fill"), drop = FALSE) +
    scale_y_discrete(expand = expansion(add = c(0.6, 0.9))) +
    scale_x_continuous(breaks = scales::breaks_pretty(6), labels = function(x) sub("^-", "\u2212", format(x, trim = TRUE))) +
    labs(title = title, subtitle = subtitle, caption = caption, x = xlab, y = NULL) +
    theme_report() +
    theme(panel.grid.major.y = element_blank(), legend.position = if (legend) "top" else "none")
}

chart_by_year <- function(d, strategies, caption) {
  d <- copy(d)[, `:=`(Strategy = factor(Strategy, rev(strategies$Strategy)), Year = factor(Year))]
  years <- levels(d$Year)
  ggplot(d, aes(Year, Strategy, fill = Sharpe)) +
    geom_tile(colour = "white", linewidth = 1.2) +
    facet_wrap(~ Panel, ncol = 1) +
    scale_fill_gradientn(colours = c("#a8292a", "#ec4647", "#f8b9b9", INK[["mid"]], "#9dc8f7", "#257de0", "#0f4a96"),
                         values = scales::rescale(c(-3, -2, -1, 0, 1, 2, 3)),
                         limits = c(-3, 3), oob = scales::squish, breaks = -3:3,
                         labels = c("≤ −3", "−2", "−1", "0", "1", "2", "≥ 3"),
                         name = "Sharpe ratio in the year") +
    scale_x_discrete(breaks = years[seq(1, length(years), by = if (length(years) > 16) 2 else 1)]) +
    guides(fill = guide_colourbar(barwidth = unit(16, "lines"), barheight = unit(0.5, "lines"), title.position = "top")) +
    labs(title = "Sharpe ratio in each year",
         subtitle = "Blue: a good year, red: a bad one, gray: about zero. The first and last years may be partial (see the table).",
         caption = caption, x = NULL, y = NULL) +
    theme_report() +
    theme(panel.grid = element_blank(), legend.title = element_text(colour = INK[["secondary"]], size = 9.5))
}

chart_costs <- function(d, strategies, caption) {
  d <- copy(d)[, Strategy := factor(Strategy, strategies$Strategy)]
  ends <- d[bps == max(bps)][, label := sprintf("%s  %.2f", Strategy, Sharpe)]
  ggplot(d, aes(bps, Sharpe, colour = Strategy)) +
    geom_hline(yintercept = 0, colour = INK[["axis"]], linewidth = 0.4) +
    geom_line(linewidth = 0.6, lineend = "round") +
    end_dots(ends) + end_labels(ends, nudge = 0.4, x_end = max(d$bps)) +
    facet_wrap(~ Panel, nrow = 1) +
    scale_x_continuous(breaks = seq(0, 10, 2), labels = function(x) paste(x, "bp"), expand = expansion(mult = c(0.02, 0.42))) +
    scale_colour_manual(values = strategy_colours(strategies), breaks = strategies$Strategy) +
    scale_fill_manual(values = strategy_colours(strategies)) +
    labs(title = "Sharpe ratio after trading costs (the paper's Exhibit 7)",
         subtitle = paste0("Each unit of traded value costs 0 to 10 basis points, instead of smn's fees; rolls not included.\n",
                           "Right panel: the same, on the smn preset's positions (whole contracts, bracket, open fills)."),
         caption = caption, x = "Trading cost per unit of traded value", y = "Sharpe ratio") +
    theme_report()
}

chart_asset_classes <- function(d, strategies, groups, caption, per_class = NULL) {
  d <- copy(d)[, `:=`(Strategy = factor(Strategy, strategies$Strategy), Group = factor(Group, rev(groups)))]
  ggplot(d, aes(Return, Group, fill = Strategy)) +
    geom_vline(xintercept = 0, colour = INK[["axis"]], linewidth = 0.4) +
    geom_col(position = position_dodge2(reverse = TRUE, padding = 0.18), width = 0.8, orientation = "y") +
    facet_wrap(~ Panel, nrow = 1) +
    scale_x_continuous(breaks = scales::breaks_pretty(6), labels = scales::label_percent(accuracy = 0.1, style_negative = "minus")) +
    scale_fill_manual(values = strategy_colours(strategies), breaks = strategies$Strategy) +
    labs(title = "Where the returns come from",
         subtitle = paste0("Each asset class's contribution to the portfolio's annual return, after fees",
                           if (length(per_class) == 1) sprintf(" (%d instruments per class)", per_class), "."),
         caption = caption, x = "Contribution to the annual return", y = NULL) +
    theme_report() +
    theme(panel.grid.major.y = element_blank())
}

chart_ladder <- function(d, strategies, caption) {
  d <- copy(d)[, `:=`(Strategy = factor(Strategy, strategies$Strategy), Step = factor(Step, unique(Step)))]
  ends <- d[Step == levels(Step)[nlevels(Step)]][, label := sprintf("%s  %.2f", Strategy, Sharpe)]
  ggplot(d, aes(Step, Sharpe, colour = Strategy, group = Strategy)) +
    geom_hline(yintercept = 0, colour = INK[["axis"]], linewidth = 0.4) +
    geom_line(linewidth = 0.6) +
    geom_point(aes(fill = Strategy), shape = 21, colour = "white", size = 3.2, stroke = 1, show.legend = FALSE) +
    end_labels(ends, nudge = 0.18, x_end = nlevels(d$Step)) +
    scale_x_discrete(labels = function(x) sub(" = ", "\n= ", x), expand = expansion(add = c(0.3, 1.3))) +
    scale_colour_manual(values = strategy_colours(strategies), breaks = strategies$Strategy) +
    scale_fill_manual(values = strategy_colours(strategies)) +
    labs(title = "From the paper's assumptions to smn's trading",
         subtitle = "Sharpe ratio as smn's trading rules are added one at a time; each step keeps the ones before it.",
         caption = caption, x = NULL, y = "Sharpe ratio") +
    theme_report()
}

# All charts: a list of (file, title, note, plot, height).
make_charts <- function(perf, tables, strategies, groups, info) {
  keys <- strategies$Key
  lab  <- function(k) strategies$Strategy[match(k, strategies$Key)]
  cap  <- sprintf("%s · scored %s to %s (%s days) · annualised with %d days a year",
                  info$data, info$from, info$to, format(info$days, big.mark = ","), info$D)
  cap_rs <- sprintf("%s · scored %s to %s · annualised with %d days a year", info$data, info$rs_from, info$to, info$D)
  n <- length(keys)
  daily <- rbindlist(lapply(keys, function(k) rbindlist(lapply(PRESETS, function(p)
    perf[[k]][[p]]$daily[, .(Strategy = lab(k), Panel = PRESET_LABELS[[p]], Date, Equity, Drawdown)]))))
  rescaled <- rbindlist(lapply(keys, function(k) perf[[k]]$paper$daily[Date >= info$rs_from][
    , .(Strategy = lab(k), Panel = "Paper preset, rescaled", Date, Equity = cumprod(1 + Return_rescaled))]))
  panel <- function(p) unname(PRESET_LABELS[p])
  out <- list()

  out$growth <- list(file = "01_growth.png", height = 5.8,
    title = "Growth of 1, raw returns",
    note  = "What each strategy actually earned, compounded daily, on a log scale (equal steps = equal percentage gains). Left: the paper's assumptions. Right: real trading with smn's fees.",
    plot  = chart_growth(daily, strategies, "Growth of 1, raw returns",
                         "Compounded daily, log scale. Paper preset: no costs, fractional contracts. smn preset: whole contracts, open fills, smn's fees.", cap))

  out$growth_rescaled <- list(file = "02_growth_rescaled.png", height = 5.8,
    title = "Growth of 1, rescaled to 15% volatility (the paper's Exhibit 4)",
    note  = "The paper's view: each day the portfolio is levered to 15% ÷ its own recent volatility (our reading of the paper), so strategies are compared at the same risk. Paper preset only.",
    plot  = chart_growth(rescaled, strategies, "Growth of 1, rescaled to 15% volatility (the paper's Exhibit 4)",
                         "Paper preset. Each day the portfolio is levered to 15% ÷ its own volatility measured up to the day before.", cap_rs) +
      theme(legend.position = "top"))

  out$drawdowns <- list(file = "03_drawdowns.png", height = 1.15 * n + 1.9,
    title = "Drawdowns",
    note  = "How far each strategy was below its previous peak. Raw returns, so a strategy with lower volatility also has shallower drawdowns.",
    plot  = chart_drawdowns(daily, strategies, cap))

  sr <- rbind(tables$paper_metrics[, .(Strategy, Panel = panel(Preset), Value = Sharpe, Low = Sharpe_low, High = Sharpe_high)],
              tables$paper_metrics_rescaled[, .(Strategy, Panel = "Paper preset, rescaled", Value = Sharpe, Low = Sharpe_low, High = Sharpe_high)])
  sr[, `:=`(Row = factor(Strategy, rev(strategies$Strategy)),
            Panel = factor(Panel, c("Paper preset", "Paper preset, rescaled", "smn preset")))]
  out$sharpe <- list(file = "04_sharpe.png", height = 0.5 * n + 2.6,
    title = "Sharpe ratios with their 95% ranges",
    note  = "The dot is the Sharpe ratio, the line its 95% range: with this much data, the true value is probably inside it. Overlapping lines don't settle a comparison; the next chart does.",
    plot  = chart_ranges(sr, "Strategy", strategy_colours(strategies), "Sharpe ratios with their 95% ranges",
                         "The line shows how uncertain each Sharpe ratio is. To compare two strategies, use the next chart:\nit accounts for the luck they share by trading on the same days.",
                         cap, "Sharpe ratio"))

  if (nrow(tables$sharpe_differences)) {
    sd <- copy(tables$sharpe_differences)
    sd[, `:=`(Row = factor(paste(Strategy, "vs", Versus), rev(unique(paste(Strategy, "vs", Versus)))),
              Panel = factor(panel(Preset), PRESET_LABELS), Value = Difference,
              Status = factor(ifelse(Clear, "Clear: the 95% range excludes 0", "Not clear: the 95% range includes 0"),
                              c("Clear: the 95% range excludes 0", "Not clear: the 95% range includes 0")))]
    out$differences <- list(file = "05_sharpe_differences.png", height = 0.42 * nrow(sd) / 2 + 2.6,
      title = "Is one strategy really better than another?",
      note  = "The difference in Sharpe ratio between two strategies on the same days, with its 95% range. Dark: a clear difference. Gray: the data can't tell the two apart.",
      plot  = chart_ranges(sd, "Status", c("Clear: the 95% range excludes 0" = INK[["primary"]],
                                           "Not clear: the 95% range includes 0" = INK[["muted"]]),
                           "Is one strategy really better than another?",
                           "Difference in Sharpe ratio (first minus second) on the same days, with its 95% range.",
                           cap, "Difference in Sharpe ratio", label_fmt = "%+.2f", legend = TRUE))
  }

  out$by_year <- list(file = "06_sharpe_by_year.png", height = 0.75 * n + 2.6,
    title = "Sharpe ratio in each year",
    note  = "Blue: a good year, red: a bad one. Shows whether a strategy's result comes from a few years or is spread out. The numbers are in the table below.",
    plot  = chart_by_year(tables$by_year[, .(Strategy, Panel = panel(Preset), Year, Sharpe)], strategies, cap))

  costs <- rbindlist(lapply(keys, function(k) rbindlist(lapply(PRESETS, function(p)
    perf[[k]][[p]]$costs_bps[, .(Strategy = lab(k), Panel = panel(p), bps, Sharpe)]))))
  costs[, Panel := factor(Panel, PRESET_LABELS)]
  out$costs <- list(file = "07_costs.png", height = 5.6,
    title = "Sharpe ratio after trading costs (the paper's Exhibit 7)",
    note  = "How fast each strategy's Sharpe ratio falls as trading gets more expensive. Strategies that trade a lot fall faster. The break-even cost is in the tables.",
    plot  = chart_costs(costs, strategies, cap))

  out$asset_classes <- list(file = "08_asset_classes.png", height = 0.28 * length(groups) * max(2, n) / 1.5 + 2.4,
    title = "Where the returns come from",
    note  = "Each asset class's contribution to the annual return, after fees. A strategy that earns everywhere is more trustworthy than one that relies on a single class.",
    plot  = chart_asset_classes(tables$by_group[, .(Strategy, Panel = panel(Preset), Group, Return)], strategies, groups, cap,
                                per_class = unique(tables$by_instrument[Strategy == Strategy[1] & Preset == Preset[1], .N, by = Group]$N)))

  if (!is.null(tables$ladder))
    out$ladder <- list(file = "09_ladder.png", height = 5.6,
      title = "From the paper's assumptions to smn's trading",
      note  = "Which of smn's trading rules costs how much. Each step adds one rule to the previous step; the last step is the smn preset.",
      plot  = chart_ladder(tables$ladder[, .(Strategy, Step, Sharpe)], strategies, cap))
  out
}

save_chart <- function(ch, dir, width = 10, dpi = 200) {
  dev <- if (requireNamespace("ragg", quietly = TRUE)) ragg::agg_png else "png"
  ggsave(file.path(dir, ch$file), ch$plot, width = width, height = ch$height, dpi = dpi, device = dev, bg = "white")
}

# --- output folder -------------------------------------------------------------------

# Refuse to clear a folder run.R didn't make (it has no run_info.txt), or the
# project folder itself or anything above it.
check_output_dir <- function(out) {
  full <- normalizePath(out, mustWork = FALSE)
  here <- normalizePath(".", mustWork = TRUE)
  if (startsWith(paste0(here, "/"), paste0(full, "/")))
    stop("The output folder can't be the project folder or a folder above it: ", out, call. = FALSE)
  if (dir.exists(out) && length(list.files(out, all.files = TRUE, no.. = TRUE)) && !file.exists(file.path(out, "run_info.txt")))
    stop("The output folder ", out, " has files run.R didn't write (no run_info.txt). Choose another folder with out=...", call. = FALSE)
  invisible(TRUE)
}

prepare_output_dir <- function(out) {
  check_output_dir(out)
  unlink(out, recursive = TRUE)
  dir.create(file.path(out, "charts"), recursive = TRUE)
  dir.create(file.path(out, "tables"))
}

TABLE_FILES <- c(summary = "01_summary.csv", paper_metrics = "02_paper_metrics.csv",
                 paper_metrics_rescaled = "03_paper_metrics_rescaled.csv", paper_metrics_10bp = "04_paper_metrics_10bp.csv",
                 sharpe_differences = "05_sharpe_differences.csv", real_life = "06_real_life.csv",
                 costs = "07_costs.csv", ladder = "08_ladder.csv", by_year = "09_by_year.csv",
                 by_group = "10_by_group.csv", by_instrument = "11_by_instrument.csv")

# --- the report page -------------------------------------------------------------------

COLUMN_LABELS <- c(
  E_Return = "E[Return]", Vol = "Vol.", Downside = "Downside dev.", MDD = "MDD", Sharpe_SE = "Sharpe SE",
  Pct_Positive = "% positive days", AvgP_AvgL = "Ave. P / Ave. L", Cost_bps = "Cost (bp)",
  Sharpe_paper = "Sharpe, paper preset", Sharpe_paper_rescaled = "Sharpe, paper rescaled",
  Sharpe_smn_before_fees = "Sharpe, smn before fees", Sharpe_smn = "Sharpe, smn preset",
  Return_smn = "Return, smn", Vol_smn = "Vol., smn", MDD_smn = "MDD, smn", Fees_smn = "Fees, smn",
  Turnover_smn = "Turnover, smn", Break_even_bps_smn = "Break-even cost, smn",
  Return_before_fees = "Return before fees", Sharpe_before_fees = "Sharpe before fees",
  Trading_fees = "Trading fees", Roll_fees = "Roll fees", Fees_share_of_PL = "Fees / P&L",
  Entries_per_year = "Entries / yr", Exits_per_year = "Exits / yr", Adjustments_per_year = "Adjustments / yr",
  Holding_days = "Holding days", Gross_exposure = "Gross exposure", Net_exposure = "Net exposure",
  Long_positions = "Long positions", Short_positions = "Short positions", Long_return = "Long contribution",
  Short_return = "Short contribution", Break_even_bps = "Break-even cost", Share_of_PL = "Share of P&L",
  Days_long = "Days long", Days_short = "Days short", Sharpe_strategy = "Sharpe", Sharpe_versus = "Sharpe (versus)",
  Clear = "Clear?")
PCT_COLS   <- c("E_Return", "Vol", "Downside", "MDD", "Pct_Positive", "Return", "Return_before_fees", "Fees",
                "Trading_fees", "Roll_fees", "Fees_share_of_PL", "Long_return", "Short_return", "Share_of_PL",
                "Days_long", "Days_short", "Return_smn", "Vol_smn", "MDD_smn", "Fees_smn", "Heat")
TIMES_COLS <- c("Turnover", "Gross_exposure", "Net_exposure", "Turnover_smn")
BP_COLS    <- c("Break_even_bps", "Break_even_bps_smn")
INT_COLS   <- c("Days", "Holding_days", "Entries_per_year", "Exits_per_year", "Adjustments_per_year", "Cost_bps")
TEXT_COLS  <- c("Strategy", "Preset", "Versus", "Group", "Symbol", "Step", "View", "From", "To", "Year")

esc <- function(x) { x <- gsub("&", "&amp;", x, fixed = TRUE); x <- gsub("<", "&lt;", x, fixed = TRUE); gsub(">", "&gt;", x, fixed = TRUE) }

# numbers to text for the report page; `pct` = extra columns to show as percentages
format_table <- function(dt, pct = NULL) {
  x <- copy(dt)
  if (all(c("Sharpe_low", "Sharpe_high") %in% names(x))) {
    x[, `Sharpe 95% range` := sprintf("%.2f to %.2f", Sharpe_low, Sharpe_high)]
    x[, c("Sharpe_SE", "Sharpe_low", "Sharpe_high") := NULL]
    setcolorder(x, c(seq_len(match("Sharpe", names(x))), ncol(x)))
  }
  if (all(c("Low", "High") %in% names(x))) {
    x[, `95% range` := sprintf("%+.2f to %+.2f", Low, High)]
    x[, c("SE", "Low", "High") := NULL]
    setcolorder(x, c(seq_len(match("Difference", names(x))), ncol(x)))
  }
  if ("Preset" %in% names(x)) x[, Preset := ifelse(Preset == "paper", "Paper", "smn")]
  if ("Clear" %in% names(x)) x[, Clear := ifelse(Clear, "yes", "no")]
  for (col in names(x)) {
    v <- x[[col]]
    if (col %in% TEXT_COLS || !is.numeric(v)) { set(x, j = col, value = as.character(v)); next }
    r <- function(z, d) { z <- round(z, d); z[!is.na(z) & z == 0] <- 0; z }     # no "-0.0"
    f <- if (col %in% c(PCT_COLS, pct)) sprintf("%.1f%%", r(100 * v, 1))
         else if (col %in% TIMES_COLS) sprintf("%.1f×", r(v, 1))
         else if (col %in% BP_COLS) sprintf("%.1f bp", r(v, 1))
         else if (col %in% INT_COLS) formatC(round(v), big.mark = ",", format = "d")
         else if (col == "Difference") sprintf("%+.2f", r(v, 2))
         else sprintf("%.2f", r(v, 2))
    f[is.na(v)] <- "–"
    set(x, j = col, value = f)
  }
  x
}

# The period columns are dropped on the page (each table's note gives the period);
# the CSV files keep them.
html_table <- function(dt, strategies = NULL, cols = NULL, pct = NULL, drop = c("From", "To", "Days", "Cost_bps")) {
  if (!is.null(cols)) dt <- dt[, intersect(cols, names(dt)), with = FALSE]
  x <- format_table(dt[, setdiff(names(dt), drop), with = FALSE], pct)
  cls <- ifelse(names(x) %in% TEXT_COLS | names(x) == "Comparison", "l", "r")
  head <- paste0("<th class='", cls, "'>", esc(ifelse(names(x) %in% names(COLUMN_LABELS), COLUMN_LABELS[names(x)], names(x))), "</th>", collapse = "")
  cells <- lapply(names(x), function(col) {
    v <- esc(x[[col]])
    if (!is.null(strategies) && col %in% c("Strategy", "Versus")) {
      colr <- strategies$Color[match(x[[col]], strategies$Strategy)]
      v <- ifelse(is.na(colr), v, sprintf("<span class='dot' style='background:%s'></span>%s", colr, v))
    }
    v
  })
  rows <- vapply(seq_len(nrow(x)), function(i)
    paste0("<tr>", paste0("<td class='", cls, "'>", vapply(cells, `[`, "", i), "</td>", collapse = ""), "</tr>"), "")
  paste0("<div class='table-wrap'><table><thead><tr>", head, "</tr></thead><tbody>", paste(rows, collapse = ""),
         "</tbody></table></div>")
}

image_src <- function(file, rel) {
  if (requireNamespace("base64enc", quietly = TRUE)) base64enc::dataURI(file = file, mime = "image/png") else rel
}

write_report <- function(out, info, tables, charts, strategies, run_info) {
  tb <- tables
  sec <- character()
  add <- function(...) sec <<- c(sec, paste0(...))

  # header
  add("<header><h1>Strategy comparison</h1><p class='meta'>", esc(info$data), " · scored ", info$from, " to ", info$to,
      " (", format(info$days, big.mark = ","), " days, ", sprintf("%.1f", info$days / info$D), " years) · created ",
      info$created, "</p>", if (nzchar(info$holdout)) paste0("<p class='meta'>", esc(info$holdout), "</p>"), "<nav>",
      "<a href='#glance'>At a glance</a><a href='#charts'>Charts</a><a href='#tables'>Tables</a><a href='#read'>How to read</a><a href='#files'>Files</a>",
      "</nav></header>")

  # at a glance
  add("<section id='glance'><h2>At a glance</h2>",
      "<p class='note'>One row per strategy. Sharpe ratios are annualised; the smn preset trades whole contracts at the open and pays smn's fees.</p>",
      html_table(tb$summary, strategies))
  if (nrow(tb$sharpe_differences)) {
    clear <- tb$sharpe_differences[Clear == TRUE]
    add("<h3>Which differences are clear?</h3>")
    if (nrow(clear)) {
      items <- clear[, sprintf("<li><b>%s</b> has a %s Sharpe ratio than <b>%s</b> in the %s: %+.2f (95%% range %+.2f to %+.2f).</li>",
                               esc(Strategy), ifelse(Difference > 0, "higher", "lower"), esc(Versus),
                               ifelse(Preset == "paper", "paper preset", "smn preset"), Difference, Low, High)]
      add("<ul>", paste(items, collapse = ""), "</ul>")
      n_other <- nrow(tb$sharpe_differences) - nrow(clear)
      if (n_other) add("<p class='note'>The other ", n_other, " comparisons are not clear: the data can't tell those strategies apart.</p>")
    } else {
      add("<p>None of the differences is clear at the 95% level: over this period the data can't tell the strategies apart.</p>")
    }
  }
  add("</section>")

  # charts
  add("<section id='charts'><h2>Charts</h2>")
  for (ch in charts)
    add("<figure class='card'><h3>", esc(ch$title), "</h3><p class='note'>", esc(ch$note), "</p><img src='",
        image_src(file.path(out, "charts", ch$file), file.path("charts", ch$file)), "' alt='", esc(ch$title), "'></figure>")
  add("</section>")

  # tables
  add("<section id='tables'><h2>Tables</h2>",
      "<p class='note'>Every table is also in <code>tables/</code> as a CSV file, with full precision.</p>")
  per <- sprintf("Scored %s to %s (%s days).", info$from, info$to, format(info$days, big.mark = ","))
  table_block <- function(title, note, ...) add("<h3>", esc(title), "</h3><p class='note'>", esc(note), "</p>", html_table(...))
  table_block("The paper's metrics, raw (the paper's Exhibit 2)", paste("What each strategy actually did, in both presets.", per),
              tb$paper_metrics, strategies)
  table_block("Rescaled to 15% volatility (the paper's Exhibit 3)",
              sprintf("Paper preset; our reading of the paper's portfolio-level scaling. From %s, once every strategy has 60 days of returns.", info$rs_from),
              tb$paper_metrics_rescaled, strategies)
  if (!is.null(tb$paper_metrics_10bp))
    table_block("With 10 bp trading costs (the paper's Exhibit 8)",
                sprintf("Paper preset; each unit of traded value costs 0.1%%. Raw from %s, rescaled from %s.", info$from, info$rs_from),
                tb$paper_metrics_10bp, strategies)
  if (nrow(tb$sharpe_differences))
    table_block("Every pair of strategies",
                "Difference in Sharpe ratio on the same days, its 95% range, and how closely the two strategies' daily returns move together (correlation).",
                tb$sharpe_differences, strategies)
  table_block("The real-life view: returns and fees",
              "Break-even cost = the trading cost (per unit of traded value) at which the return before fees would be gone. Long / short contribution: the part of the return before fees earned by long / short positions.",
              tb$real_life, strategies,
              cols = c("Strategy", "Preset", "Return", "Return_before_fees", "Sharpe", "Sharpe_before_fees", "Trading_fees",
                       "Roll_fees", "Fees_share_of_PL", "Break_even_bps", "Long_return", "Short_return"))
  table_block("The real-life view: trading and exposure",
              "Orders per year. Turnover = value traded per year ÷ equity. Holding days = average length of a position. Exposure = total value of the positions ÷ equity (net: longs minus shorts). Heat = the positions' annual volatilities added up, as if they all moved together, ÷ equity (15% when every position is at full size).",
              tb$real_life, strategies,
              cols = c("Strategy", "Preset", "Entries_per_year", "Exits_per_year", "Adjustments_per_year", "Turnover", "Holding_days",
                       "Gross_exposure", "Net_exposure", "Long_positions", "Short_positions", "Heat"))
  table_block("Sharpe ratio at 0–10 bp trading costs", "Instead of smn's fees; the data behind the costs chart.", tb$costs, strategies)
  if (!is.null(tb$ladder))
    table_block("From the paper preset to the smn preset", "Each step adds one of smn's trading rules to the step before.", tb$ladder, strategies)

  wide_of <- function(dt, row, value) {
    w <- dcast(dt, as.formula(paste(row, "~ Strategy + Preset")), value.var = value, sep = ", ")
    setcolorder(w, c(row, intersect(as.vector(t(outer(strategies$Strategy, PRESETS, paste, sep = ", "))), names(w))))
    w
  }
  by_group <- wide_of(tb$by_group, "Group", "Return")
  table_block("By asset class",
              "Each asset class's contribution to the annual return, after fees. Columns: strategy, preset. More detail (before fees, Sharpe, share of P&L) in tables/10_by_group.csv; each instrument in tables/11_by_instrument.csv.",
              by_group, pct = setdiff(names(by_group), "Group"))
  by_year <- wide_of(tb$by_year, "Year", "Sharpe")[, Year := as.character(Year)]
  table_block("Sharpe ratio by year", "Columns: strategy, preset. Returns, fees and drawdowns per year are in tables/09_by_year.csv.", by_year)
  add("</section>")

  # how to read
  add("<section id='read'><h2>How to read this</h2><ul>",
      "<li><b>Paper preset</b>: the paper's assumptions. No costs, fractional contracts, trades at the previous close, and every position is resized every day.</li>",
      "<li><b>smn preset</b>: how smn would trade it. Whole contracts, trades at the next open, a position is resized only when its size moved more than ", info$bracket, ", and smn's trading and roll fees are paid.</li>",
      "<li><b>Raw</b> returns are what the strategy actually did; they are the main result. <b>Rescaled</b> is the paper's Exhibit 3 view (our reading of it): each day the portfolio is levered to 15% ÷ its own recent volatility. It is shown for the paper preset only.</li>",
      "<li>Every strategy is scored on the <b>same days</b>. Annual numbers use <b>", info$D, " days a year</b>, the number of days in our calendar.</li>",
      "<li>A <b>95% range</b> shows the uncertainty: with this much data, the true value is probably inside it. A difference between two strategies is <b>clear</b> when its range excludes 0.</li>",
      "<li>E[Return] = average daily return × ", info$D, ". MDD = the largest fall from a peak. Sortino = E[Return] ÷ downside deviation; Calmar = E[Return] ÷ MDD.</li>",
      "</ul></section>")

  # files
  files <- c(sprintf("<li><code>charts/%s</code> – %s</li>", vapply(charts, `[[`, "", "file"), esc(vapply(charts, `[[`, "", "title"))),
             sprintf("<li><code>tables/%s</code></li>", TABLE_FILES[names(TABLE_FILES) %in% names(tb)]),
             "<li><code>run_info.txt</code> – what was run: data, period, settings, versions</li>",
             "<li><code>performance.rds</code> – every metric in R: <code>readRDS()</code></li>")
  add("<section id='files'><h2>Files in this folder</h2><ul class='files'>", paste(files, collapse = ""), "</ul>",
      "<h3>Run info</h3><pre>", esc(paste(run_info, collapse = "\n")), "</pre></section>")

  css <- "
:root { color-scheme: light; }
body { margin: 0; background: #f9f9f9; color: #191919; font: 15px/1.55 system-ui, -apple-system, 'Segoe UI', sans-serif; }
main { max-width: 1120px; margin: 0 auto; padding: 36px 28px 72px; }
h1 { font-size: 28px; margin: 0 0 4px; }
h2 { font-size: 20px; margin: 44px 0 10px; padding-top: 26px; border-top: 1px solid #e7e7e7; }
h3 { font-size: 16px; margin: 26px 0 2px; }
figure h3 { margin-top: 0; }
.meta, .note { color: #666666; margin: 2px 0 10px; }
nav { margin-top: 14px; } nav a { margin-right: 18px; color: #1b64be; text-decoration: none; font-weight: 500; }
nav a:hover { text-decoration: underline; }
.card { background: #ffffff; border: 1px solid rgba(11,11,11,0.10); border-radius: 12px; padding: 18px 20px 12px; margin: 16px 0; }
img { width: 100%; height: auto; display: block; margin-top: 6px; }
.table-wrap { overflow-x: auto; background: #ffffff; border: 1px solid rgba(11,11,11,0.10); border-radius: 12px; padding: 6px 10px; }
table { border-collapse: collapse; font-size: 13px; font-variant-numeric: tabular-nums; width: 100%; }
th { color: #666666; font-weight: 600; padding: 8px 10px; border-bottom: 1px solid #c2c2c2; vertical-align: bottom; min-width: 52px; }
td { padding: 6px 10px; border-bottom: 1px solid #e7e7e7; white-space: nowrap; }
tbody tr:last-child td { border-bottom: none; }
.r { text-align: right; } .l { text-align: left; }
.dot { display: inline-block; width: 9px; height: 9px; border-radius: 50%; margin-right: 7px; }
ul { padding-left: 22px; } li { margin: 4px 0; }
code, pre { font-family: ui-monospace, 'SF Mono', Menlo, Consolas, monospace; font-size: 12.5px; }
pre { background: #ffffff; border: 1px solid rgba(11,11,11,0.10); border-radius: 12px; padding: 14px 16px; overflow-x: auto; }
"
  html <- paste0("<!DOCTYPE html><html lang='en'><head><meta charset='utf-8'><meta name='viewport' content='width=device-width, initial-scale=1'>",
                 "<title>Strategy comparison – ", esc(info$data), "</title><style>", css, "</style></head><body><main>",
                 paste(sec, collapse = "\n"), "</main></body></html>")
  writeLines(html, file.path(out, "report.html"), useBytes = TRUE)
}
