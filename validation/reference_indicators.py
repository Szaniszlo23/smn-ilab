# Independent reference for R/indicators.R: the same indicators computed with pandas,
# on the 2013-2022 rows of data_2.csv. Run from the project folder:  python3 validation/reference_indicators.py
# Writes validation/reference_indicators.csv (one row per date and instrument).
import pandas as pd, numpy as np
d=pd.read_csv('data_2.csv',usecols=['Date','Symbol','RoRLog'],parse_dates=['Date']).sort_values(['Symbol','Date'])
d=d[(d.Date>='2013-01-01')&(d.Date<='2022-12-31')]
out=[]
for sym,x in d.groupby('Symbol'):
    x=x.set_index('Date'); r=np.expm1(x.RoRLog)
    vd=r.ewm(span=60,min_periods=60).std()
    p=(1+r).cumprod()
    o=pd.DataFrame({'Symbol':sym,'vol':vd*np.sqrt(252)},index=x.index)
    for n in [1,21,63,126,252]:
        o[f'nret_{n}']=(p/p.shift(n)-1)/(vd*np.sqrt(n))
    for s,l in [(8,24),(16,48),(32,96)]:
        hl=lambda k:np.log(.5)/np.log(1-1/k)
        q=(p.ewm(halflife=hl(s)).mean()-p.ewm(halflife=hl(l)).mean())/p.rolling(63).std()
        o[f'macd_{s}_{l}']=q/q.rolling(252).std()
    out.append(o)
pd.concat(out).reset_index().to_csv('validation/reference_indicators.csv',index=False)
print('reference written')
