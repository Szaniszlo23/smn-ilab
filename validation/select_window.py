"""Usage (from the project folder):  python3 validation/select_window.py data_2.csv [windows.csv]

Pick a sub-period of data_2.csv whose backtest results are closest to the full sample.

Proxy "results" = the baseline strategies of Lim, Zohren & Roberts (2019), each run from
scratch on the cut data (so warm-up is lost inside the cut, exactly as it would be for us):
  - Long only, vol-scaled
  - TSMOM: sign of trailing 252-day return (Moskowitz et al. 2012), vol-scaled
  - MACD: Baz et al. (2015) combined signal, vol-scaled
Position_t = signal_t * 0.15 / sigma_t (sigma = 60d EWM std, annualised); return earned on t+1.
Portfolio = equal-weight average over assets trading that day.
"""
import sys
import numpy as np
import pandas as pd

SRC = sys.argv[1]
OUT = sys.argv[2] if len(sys.argv) > 2 else None

d = pd.read_csv(SRC, usecols=["Date", "Symbol", "Close", "RoRLog"], parse_dates=["Date"])
d = d.sort_values(["Symbol", "Date"]).reset_index(drop=True)


def phi(y):
    return y * np.exp(-(y ** 2) / 4) / 0.89


def run(df):
    """Return dict of daily portfolio return series for each strategy."""
    out = {"long": [], "tsmom": [], "macd": []}
    for sym, x in df.groupby("Symbol", sort=False):
        x = x.set_index("Date")
        r = np.expm1(x["RoRLog"].fillna(0.0))
        sig = r.ewm(span=60, min_periods=60).std() * np.sqrt(252)
        sig = sig.clip(lower=0.01)  # avoid blow-ups on near-zero vol
        scale = 0.15 / sig
        # 252-day trailing return (compounded)
        cum = np.log1p(r).cumsum()
        ret252 = cum - cum.shift(252)
        # MACD on the (back-adjusted) price; use cumulative return index so negative Close is not an issue
        p = np.exp(cum)
        macd = 0
        for s, l in [(8, 24), (16, 48), (32, 96)]:
            m = p.ewm(halflife=np.log(0.5) / np.log(1 - 1 / s)).mean() - p.ewm(halflife=np.log(0.5) / np.log(1 - 1 / l)).mean()
            q = m / p.rolling(63).std()
            y = q / q.rolling(252).std()
            macd = macd + phi(y) / 3
        sigs = {
            "long": pd.Series(1.0, index=x.index),
            "tsmom": np.sign(ret252),
            "macd": macd,
        }
        valid = ret252.notna() & sig.notna() & pd.Series(macd, index=x.index).notna()  # same start for all
        for k, s in sigs.items():
            pos = (s * scale).where(valid)
            out[k].append((pos.shift(1) * r).rename(sym))
    res = {}
    for k, lst in out.items():
        w = pd.concat(lst, axis=1)
        res[k] = w.mean(axis=1, skipna=True).dropna()
    return res


def metrics(ret):
    ann = 252
    mu = ret.mean() * ann
    vol = ret.std() * np.sqrt(ann)
    dn = ret[ret < 0].std() * np.sqrt(ann)
    eq = ret.cumsum()
    mdd = (eq.cummax() - eq).max()
    return {
        "AnnRet": mu,
        "AnnVol": vol,
        "Sharpe": mu / vol,
        "Sortino": mu / dn,
        "MDD": mdd,
        "Hit": (ret > 0).mean(),
        "Years": len(ret) / ann,
    }


def summarise(df):
    res = run(df)
    return {k: metrics(v) for k, v in res.items()}, res


full_m, full_r = summarise(d)
print("FULL SAMPLE", d.Date.min().date(), "->", d.Date.max().date())
print(pd.DataFrame(full_m).T.round(3).to_string())

# candidate windows: calendar-year aligned
end_all = d.Date.max()
rows = []
for L in [5, 6, 8, 10, 12]:
    for y0 in range(1995, 2025):
        start = pd.Timestamp(f"{y0}-01-01")
        end = pd.Timestamp(f"{y0 + L - 1}-12-31")
        if end > end_all + pd.Timedelta(days=80):  # allow window to end at data end (Oct 2024)
            continue
        cut = d[(d.Date >= start) & (d.Date <= end)]
        m, _ = summarise(cut)
        row = {"L": L, "start": y0, "end": min(end, end_all).year, "rows": len(cut), "nsym": cut.Symbol.nunique()}
        for k in m:
            row[f"{k}_SR"] = m[k]["Sharpe"]
            row[f"{k}_ret"] = m[k]["AnnRet"]
            row[f"{k}_vol"] = m[k]["AnnVol"]
        # distance: Sharpe gaps across the 3 strategies + avg-return gaps (in % pts, scaled)
        row["dSR"] = np.mean([abs(m[k]["Sharpe"] - full_m[k]["Sharpe"]) for k in m])
        row["dRet"] = np.mean([abs(m[k]["AnnRet"] - full_m[k]["AnnRet"]) for k in m])
        row["dVol"] = np.mean([abs(m[k]["AnnVol"] - full_m[k]["AnnVol"]) for k in m])
        rows.append(row)
        print(L, y0, round(row["dSR"], 3), flush=True, file=sys.stderr)

tab = pd.DataFrame(rows)
tab["score"] = tab["dSR"] + tab["dRet"] / 0.02 * 0.1 + tab["dVol"] / 0.02 * 0.1
if OUT:
    tab.to_csv(OUT, index=False)
pd.set_option("display.width", 250)
cols = ["L", "start", "end", "rows", "nsym", "long_SR", "tsmom_SR", "macd_SR", "long_ret", "tsmom_ret", "macd_ret", "dSR", "dRet", "dVol", "score"]
for L in sorted(tab.L.unique()):
    print(f"\n=== {L}-year windows, best 8 ===")
    print(tab[tab.L == L].sort_values("score").head(8)[cols].round(3).to_string(index=False))
