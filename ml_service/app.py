import os
import hmac
import itertools
from typing import Optional
import numpy as np
import pandas as pd
from fastapi import FastAPI, Header, HTTPException
from pydantic import BaseModel, Field
from sklearn.ensemble import IsolationForest, RandomForestRegressor
from sklearn.metrics import mean_absolute_error

app = FastAPI(title="CarbonIQ industrial ML", version="1.0")
SECRET = os.environ.get("ML_SECRET", "")
if len(SECRET) < 32:
    raise RuntimeError("ML_SECRET must contain at least 32 characters")

def authorize(header):
    if not header or not hmac.compare_digest(header, "Bearer " + SECRET):
        raise HTTPException(401, "Unauthorized")

class Month(BaseModel):
    month: str
    emissions: float = Field(ge=0, allow_inf_nan=False)
    production: float = Field(default=0, ge=0, allow_inf_nan=False)
    productionUnit: Optional[str] = None
    fuels: dict[str, float] = Field(default_factory=dict)

class History(BaseModel):
    months: list[Month] = Field(max_length=600)

def forecast(values):
    y = np.asarray(values, dtype=float)
    if len(y) < 8:
        return {"status": "insufficient history", "requiredMonths": 8}
    def features(seq):
        return np.array([seq[i-3:i] for i in range(3, len(seq))])
    def model(n):
        if n >= 18:
            try:
                from xgboost import XGBRegressor
                return XGBRegressor(n_estimators=100, max_depth=3, learning_rate=.05,
                                    objective="reg:squarederror", random_state=42, n_jobs=1), "XGBoost"
            except ImportError:
                pass  # Random Forest remains available when XGBoost is not installed.
        return RandomForestRegressor(n_estimators=100, max_depth=4, random_state=42, n_jobs=1), "Random Forest"
    x = features(y)
    train_y = y[3:]
    estimator, name = model(len(y))
    estimator.fit(x[:-2], train_y[:-2])
    errors = []
    for i in range(len(x)-2, len(x)):
        errors.append(float(estimator.predict(x[i:i+1])[0]))
    mae = float(mean_absolute_error(train_y[-2:], errors))
    estimator, name = model(len(y))
    estimator.fit(x, train_y)
    seq = list(y)
    future = []
    for _ in range(3):
        pred = max(0., float(estimator.predict(np.array([seq[-3:]]))[0]))
        future.append(pred)
        seq.append(pred)
    anomalies = []
    if np.ptp(y) > 0:
        scores = IsolationForest(random_state=42, contamination="auto").fit_predict(y.reshape(-1, 1))
        anomalies = [int(i) for i, v in enumerate(scores) if v == -1]
    return {"status": "estimated", "model": name, "forecast": future,
            "holdoutMAE": mae, "anomalyIndexes": anomalies,
            "notice": "Investigate flagged months against production, shifts and records. Flags do not prove inefficiency."}

@app.post("/analyse")
def analyse(history: History, authorization: Optional[str] = Header(default=None)):
    authorize(authorization)
    months = sorted(history.months, key=lambda m: m.month)
    try:
        periods = pd.PeriodIndex([m.month for m in months], freq="M")
    except Exception:
        raise HTTPException(400, "Invalid month")
    if len(periods) and (periods.has_duplicates or (len(periods) > 1 and not np.all(np.diff(periods.asi8) == 1))):
        return {"status": "insufficient history", "reason": "Monthly history must be contiguous; missing months are not zero."}
    result = forecast([m.emissions for m in months])
    result["months"] = [m.month for m in months]
    result["fuelForecasts"] = {}
    units = {m.productionUnit for m in months}
    if len(months) >= 8 and len(units) == 1 and None not in units and all(m.production > 0 for m in months):
        intensity = np.asarray([m.emissions / m.production for m in months])
        flags = []
        if np.ptp(intensity) > 0:
            scores = IsolationForest(random_state=42, contamination="auto").fit_predict(intensity.reshape(-1, 1))
            flags = [int(i) for i, value in enumerate(scores) if value == -1]
        result["intensity"] = {"unit": next(iter(units)), "tonnesPerUnit": intensity.tolist(),
                               "anomalyIndexes": flags}
    else:
        result["intensity"] = {"status": "Insufficient comparable production records"}
    keys = set.intersection(*(set(m.fuels) for m in months)) if months else set()
    for key in sorted(keys):
        values = [m.fuels[key] for m in months]
        if all(np.isfinite(v) and v >= 0 for v in values):
            result["fuelForecasts"][key] = forecast(values)
    return result

class Action(BaseModel):
    name: str
    reductionTonnes: float = Field(ge=0, allow_inf_nan=False)
    cost: float = Field(ge=0, allow_inf_nan=False)
    annualSavings: float = Field(ge=0, allow_inf_nan=False)

class Optimization(BaseModel):
    budget: float = Field(ge=0, allow_inf_nan=False)
    actions: list[Action] = Field(max_length=16)

@app.post("/optimise")
def optimise(data: Optimization, authorization: Optional[str] = Header(default=None)):
    authorize(authorization)
    best, gain, cost = [], 0., 0.
    for size in range(1, len(data.actions) + 1):
        for group in itertools.combinations(data.actions, size):
            c = sum(a.cost for a in group)
            g = sum(a.reductionTonnes for a in group)
            if c <= data.budget and (g > gain or (g == gain and c < cost)):
                best, gain, cost = list(group), g, c
    return {"selected": [a.name for a in best], "cost": cost, "reductionTonnes": gain,
            "annualSavings": sum(a.annualSavings for a in best),
            "assumption": "Independent additive projects; check overlaps before implementation."}

