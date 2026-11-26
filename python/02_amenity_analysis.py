"""
02_amenity_analysis.py - Is the amenity "price premium" real, or just size and location?

The dashboard shows big price gaps (e.g. swimming pool +95%). But flats with
pools are also bigger and sit in different areas. This script compares:
  1. Raw gap            - price with vs without the amenity
  2. Size-adjusted      - same, holding area, bedrooms and new/resale fixed
  3. Size + locality    - same, comparing flats within the same locality
  4. Joint model        - all five amenities together (they are highly correlated)

Run from the project root:  python python/02_amenity_analysis.py
Needs: pandas, numpy, statsmodels, matplotlib
"""
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
import statsmodels.formula.api as smf

ROOT = Path(__file__).resolve().parent.parent
CLEAN = ROOT / "data" / "clean" / "bangalore_properties_clean.csv"
OUT = ROOT / "outputs"
OUT.mkdir(exist_ok=True)

AMENITIES = {
    "swimming_pool": "Swimming pool",
    "gymnasium": "Gymnasium",
    "jogging_track": "Jogging track",
    "landscaped_gardens": "Landscaped gardens",
    "maintenance_staff": "Maintenance staff",
}

df_all = pd.read_csv(CLEAN)
df_all["log_price"] = np.log(df_all["price"])
df_all["log_area"] = np.log(df_all["area_sqft"])

# ---- A. Are listings with amenity data different from the rest? ---------------
print("=" * 70)
print("A. Listings WITH vs WITHOUT amenity data (is the sample representative?)")
print("=" * 70)
cmp = df_all.groupby("amenity_data_available").agg(
    listings=("price", "size"),
    avg_price_crore=("price", lambda s: s.mean() / 1e7),
    median_price_per_sqft=("price_per_sqft", "median"),
    avg_area_sqft=("area_sqft", "mean"),
    resale_share_pct=("is_resale", lambda s: 100 * s.mean()),
).round(2)
cmp.index = ["No amenity data", "Has amenity data"]
print(cmp.to_string())
cmp.to_csv(OUT / "amenity_sample_comparison.csv")

# ---- B. Correlation between amenities -----------------------------------------
sub_all = df_all[df_all["amenity_data_available"] == 1].copy()
print("\nB. Correlation between amenity flags (listings with data)")
corr = sub_all[list(AMENITIES)].corr().round(2)
corr.index = corr.columns = list(AMENITIES.values())
print(corr.to_string())
corr.to_csv(OUT / "amenity_correlation.csv")


# ---- C. Regressions -----------------------------------------------------------
def premium(model, var):
    """Convert a log-price coefficient into a % premium with 95% CI."""
    b, (lo, hi) = model.params[var], model.conf_int().loc[var]
    return 100 * (np.exp(b) - 1), 100 * (np.exp(lo) - 1), 100 * (np.exp(hi) - 1), model.pvalues[var]


def fit(data, formula):
    # Standard errors clustered by locality: flats in one locality are not independent.
    return smf.ols(formula, data=data).fit(
        cov_type="cluster", cov_kwds={"groups": pd.factorize(data["location"])[0]})


def run(data, label):
    rows = []
    controls = "log_area + C(bedroom_category) + is_resale"
    joint = fit(data, f"log_price ~ {' + '.join(AMENITIES)} + {controls} + C(location_final)")
    for col, name in AMENITIES.items():
        m1 = fit(data, f"log_price ~ {col}")
        m2 = fit(data, f"log_price ~ {col} + {controls}")
        m3 = fit(data, f"log_price ~ {col} + {controls} + C(location_final)")
        raw, r_lo, r_hi, _ = premium(m1, col)
        size, _, _, _ = premium(m2, col)
        loc, _, _, _ = premium(m3, col)
        jnt, j_lo, j_hi, j_p = premium(joint, col)
        rows.append({"sample": label, "amenity": name,
                     "raw_gap_pct": raw, "size_adjusted_pct": size,
                     "size_and_locality_pct": loc,
                     "joint_model_pct": jnt, "joint_ci_low": j_lo,
                     "joint_ci_high": j_hi, "joint_p_value": j_p})
    return pd.DataFrame(rows), joint


main_sample = sub_all[sub_all["pps_outlier_flag"] == 0]
res_main, joint_main = run(main_sample, "Outliers removed")
res_all, _ = run(sub_all, "All listings")
res = pd.concat([res_main, res_all]).round(2)
res.to_csv(OUT / "amenity_premium.csv", index=False)

print("\n" + "=" * 70)
print(f"C. Amenity price premium (%)  |  n = {len(main_sample):,} listings, outliers removed")
print("=" * 70)
show = res_main.drop(columns=["sample"]).round(1)
print(show.to_string(index=False))
print(f"\nJoint model R-squared: {joint_main.rsquared:.3f}")
print("\nRobustness: same table with the outliers kept")
print(res_all.drop(columns=["sample"]).round(1).to_string(index=False))

# ---- D. Chart: raw gap vs what survives ---------------------------------------
plot = res_main.sort_values("raw_gap_pct")
fig, ax = plt.subplots(figsize=(9, 5), dpi=160)
surface, ink, muted, grid = "#fcfcfb", "#0b0b0b", "#52514e", "#e4e3df"
blue, orange = "#2a78d6", "#eb6834"
fig.patch.set_facecolor(surface)
ax.set_facecolor(surface)
y = np.arange(len(plot))
h = 0.34
ax.barh(y + h / 2, plot["raw_gap_pct"], h, color=blue, label="Raw gap (what the dashboard shows)")
ax.barh(y - h / 2, plot["joint_model_pct"], h, color=orange,
        label="After holding size, bedrooms, resale and locality fixed")
for yi, a, b in zip(y, plot["raw_gap_pct"], plot["joint_model_pct"]):
    ax.text(a + (2 if a >= 0 else -2), yi + h / 2, f"{a:+.0f}%", va="center",
            ha="left" if a >= 0 else "right", fontsize=9, color=ink)
    ax.text(b + (2 if b >= 0 else -2), yi - h / 2, f"{b:+.0f}%", va="center",
            ha="left" if b >= 0 else "right", fontsize=9, color=ink)
ax.set_yticks(y)
ax.set_yticklabels(plot["amenity"], fontsize=10, color=ink)
ax.axvline(0, color=muted, lw=1)
ax.xaxis.grid(True, color=grid, lw=0.8)
ax.set_axisbelow(True)
for s in ["top", "right", "left"]:
    ax.spines[s].set_visible(False)
ax.spines["bottom"].set_color(grid)
ax.tick_params(axis="x", colors=muted, labelsize=9)
ax.tick_params(axis="y", length=0)
ax.set_xlabel("Price difference, flats with vs without the amenity (%)", color=muted, fontsize=9)
ax.set_title("Most of the amenity 'premium' disappears once size and location are controlled",
             loc="left", fontsize=11.5, color=ink, fontweight="bold", pad=26)
ax.text(0, 1.02, f"Listings with amenity data only (n = {len(main_sample):,}); outliers removed",
        transform=ax.transAxes, fontsize=9, color=muted)
ax.legend(loc="lower right", frameon=False, fontsize=8.5, labelcolor=ink)
fig.tight_layout()
fig.savefig(OUT / "amenity_premium.png", facecolor=surface)
print(f"\nSaved chart and tables to {OUT.relative_to(ROOT)}/")
