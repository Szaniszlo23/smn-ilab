# signals/

Every `.csv` file in this folder is one strategy in `run.R`, next to the three benchmarks. The file name becomes the strategy's name (`lstm.csv` → "lstm"). This is how our models (the linear model, the LSTM) come into the comparison.

## Format

| Column | Content |
|---|---|
| `Date` | `YYYY-MM-DD`, a day in `data_2` |
| `Symbol` | The instrument, as in `data_1.csv` |
| `Signal` | The model's position, from −1 (full short) to +1 (full long); the paper's X |

- A row dated t says: "after the close of day t, this is the position I want". The engine trades it on the instrument's next trading day, so the model may use data up to t's close.
- A signal is held until the next row for that instrument. `0` closes the position.
- Rows only on days the instrument trades and has a volatility estimate. The engine refuses anything else, and `run.R` stops with the file's name.
- Cover the same instruments as the benchmarks (methodology rule 5): from your first date, signals for every instrument on the days it trades, with `0` where the model has no view. `run.R` refuses a file that never gives a signal for an instrument trading at the start of the data, and an empty file.
- Don't size the positions: the engine does that for every strategy in the same way (15% ÷ volatility, ÷ number of instruments, contracts).
- A model file usually covers only its out-of-sample test period. `run.R` then scores every strategy, the benchmarks included, on exactly those days.
- At most 8 strategies per run (3 benchmarks + 5 files), and the names must differ from the benchmarks' names.

## Writing a file

```r
library(data.table)
fwrite(data.table(Date = dates, Symbol = symbols, Signal = positions), "signals/lstm.csv")
```

```python
pd.DataFrame({"Date": dates, "Symbol": symbols, "Signal": positions}).to_csv("signals/lstm.csv", index=False)
```

To leave a strategy out of a run, move its file out of this folder.
