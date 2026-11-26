"""
01_clean.py - Step 1: raw CSV -> clean CSV + cleaning log.

Python does the cleaning and validation. MySQL (next step) enforces the rules,
stores the data and answers the business questions. Power BI reads from MySQL.

Steps:
  1. Load and rename columns
  2. Validate types and ranges
  3. Trim location text
  4. Remove exact duplicates
  5. Recode the amenity value 9 ("not specified") to missing
  6. Add derived columns (price per sqft, bedroom category, segment, ...)
  7. Group localities with < 10 listings into 'Other'
  8. FLAG extreme price-per-sqft rows (flag only, never delete)
  9. Save clean CSV + cleaning log

Run from the project root:   python python/01_clean.py
Needs: pandas, numpy
"""
from pathlib import Path

import numpy as np
import pandas as pd

ROOT = Path(__file__).resolve().parent.parent
RAW = ROOT / "data" / "raw" / "Bangalore-selected-columns.csv"
CLEAN = ROOT / "data" / "clean" / "bangalore_properties_clean.csv"
LOG = ROOT / "data" / "clean" / "cleaning_log.csv"

AMENITIES = ["maintenance_staff", "gymnasium", "swimming_pool",
             "landscaped_gardens", "jogging_track"]
LUXURY_CUTOFF = 30_000_000     # above Rs 3 crore = Luxury
MIN_LISTINGS = 10              # localities below this become 'Other'
OUTLIER_K = 3.0                # fence = k * IQR on log10(price per sqft)

log = []


def record(step, rows_after, note, rows_removed=0):
    log.append({"step": step, "rows_after": rows_after,
                "rows_removed": rows_removed, "note": note})
    print(f"{step:<42} rows: {rows_after:>6}  {note}")


# 1. LOAD -------------------------------------------------------------------
df = pd.read_csv(RAW)
record("Load raw file", len(df), f"{len(df):,} listings, {df.shape[1]} columns")
df = df.rename(columns={
    "Price": "price", "Area": "area_sqft", "Location": "location",
    "No. of Bedrooms": "bedrooms", "Resale": "is_resale",
    "MaintenanceStaff": "maintenance_staff", "Gymnasium": "gymnasium",
    "SwimmingPool": "swimming_pool", "LandscapedGardens": "landscaped_gardens",
    "JoggingTrack": "jogging_track"})

# 2. VALIDATE ---------------------------------------------------------------
assert df.isna().sum().sum() == 0, "unexpected nulls in raw file"
assert (df["price"] > 0).all() and (df["area_sqft"] > 0).all()
assert df["bedrooms"].between(1, 7).all()
assert set(df["is_resale"].unique()) <= {0, 1}
for c in AMENITIES:
    assert set(df[c].unique()) <= {0, 1, 9}, f"{c} has unexpected codes"

# 3. TRIM LOCATION ----------------------------------------------------------
n_loc = df["location"].nunique()
df["location"] = df["location"].str.strip().str.replace(r"\s+", " ", regex=True)
record("Trim location text", len(df),
       f"unique localities {n_loc} -> {df['location'].nunique()}")

# 4. REMOVE DUPLICATES ------------------------------------------------------
n = len(df)
df = df.drop_duplicates().reset_index(drop=True)
record("Remove exact duplicates", len(df), "all 10 columns identical",
       rows_removed=n - len(df))

# 5. RECODE 9 -> MISSING ----------------------------------------------------
df[AMENITIES] = df[AMENITIES].replace(9, np.nan).astype("Int64")
record("Replace 9 with null in amenity columns", len(df),
       "no rows removed; 9 = not specified")

# 6. DERIVED COLUMNS --------------------------------------------------------
df["price_per_sqft"] = (df["price"] / df["area_sqft"]).round(2)
df["bedroom_category"] = np.where(df["bedrooms"] >= 5, "5+ BHK",
                                  df["bedrooms"].astype(str) + " BHK")
df["property_type"] = np.where(df["is_resale"] == 1, "Resale", "New")
df["price_segment"] = np.where(df["price"] > LUXURY_CUTOFF, "Luxury", "Standard")
df["amenity_data_available"] = df[AMENITIES].notna().all(axis=1).astype(int)

# 7. GROUP SMALL LOCALITIES -------------------------------------------------
df["listing_count_in_locality"] = df.groupby("location")["location"].transform("size")
small = df["listing_count_in_locality"] < MIN_LISTINGS
df["location_final"] = np.where(small, "Other", df["location"])
record("Group small localities", len(df),
       f"{int(small.sum())} rows moved to 'Other'")

# 8. FLAG OUTLIERS (flag only) ----------------------------------------------
lg = np.log10(df["price_per_sqft"])
q1, q3 = lg.quantile([0.25, 0.75])
iqr = q3 - q1
lo, hi = 10 ** (q1 - OUTLIER_K * iqr), 10 ** (q3 + OUTLIER_K * iqr)
df["pps_outlier_flag"] = ((df["price_per_sqft"] < lo) | (df["price_per_sqft"] > hi)).astype(int)
record("Flag price-per-sqft outliers", len(df),
       f"{int(df['pps_outlier_flag'].sum())} rows flagged outside "
       f"Rs {lo:,.0f} - Rs {hi:,.0f} per sqft (kept, not removed)")

# 9. SAVE -------------------------------------------------------------------
df.insert(0, "listing_id", range(1, len(df) + 1))
cols = ["listing_id", "price", "area_sqft", "price_per_sqft", "location",
        "location_final", "listing_count_in_locality", "bedrooms",
        "bedroom_category", "property_type", "is_resale", "price_segment",
        *AMENITIES, "amenity_data_available", "pps_outlier_flag"]
df = df[cols]
record("Final clean table", len(df), "listing_id added")

CLEAN.parent.mkdir(parents=True, exist_ok=True)
df.to_csv(CLEAN, index=False, lineterminator="\n")          # missing amenity -> empty cell -> NULL in MySQL
pd.DataFrame(log).to_csv(LOG, index=False, lineterminator="\n")
print(f"\nSaved {len(df):,} rows -> {CLEAN.relative_to(ROOT)}")
print(f"Saved log        -> {LOG.relative_to(ROOT)}")
