# Bengaluru Property Market: Python + MySQL + Power BI

I cleaned 6,207 Bengaluru property listings with Python, stored and analysed them in MySQL, and built a 5-page Power BI dashboard on top. I then used a regression to test whether the amenity "price premiums" shown on the dashboard are real. Most of them are not.

## Dashboard

| | |
|---|---|
| ![Market overview](powerbi/screenshots/01_market_overview.png) | ![Location analysis](powerbi/screenshots/02_location_analysis.png) |
| ![Property segmentation](powerbi/screenshots/03_property_segmentation.png) | ![Amenity impact](powerbi/screenshots/04_amenity_impact.png) |
| ![Resale market](powerbi/screenshots/05_resale_market.png) | |

The file is `powerbi/bangalore_property_dashboard.pbix`.

## Pipeline

```
raw CSV  ->  Python (clean + validate)  ->  MySQL (tables, rules, view, 12 queries)  ->  Power BI
                                        \->  Python (amenity regression)
```

| Step | File | What it does |
|---|---|---|
| 1 | `python/01_clean.py` | Checks the data, removes 732 exact duplicates, turns the amenity code `9` ("not specified") into missing values, groups localities with fewer than 10 listings into "Other", and flags price-per-sq.ft. outliers (flagged only, nothing deleted). Writes the clean CSV and a cleaning log to `data/clean/`. |
| 2 | `sql/01_schema.sql` | Loads the clean CSV, builds the `localities` and `listings` tables with keys and CHECK rules, and creates the `v_listings` view that Power BI reads. |
| 3 | `sql/02_queries.sql` | 12 analysis queries: CTEs, window functions (`RANK`, `AVG() OVER`, running totals), medians with `ROW_NUMBER()`, and conditional aggregation. |
| 4 | `python/02_amenity_analysis.py` | Regression on log price: the raw gap vs the gap after holding size, bedrooms, resale status and locality fixed. |
| 4b | `notebooks/02_amenity_analysis.ipynb` | The same analysis as a notebook, with the outputs and chart shown. |

## How to run

Needs Python 3.8+, MySQL 8.0.16+ (CTEs, window functions and CHECK rules) and the MySQL service running.

1. Get the raw file (see Data source below) and put it at `data/raw/Bangalore-selected-columns.csv`.
2. From the project folder:

```powershell
pip install pandas numpy statsmodels matplotlib
python python/01_clean.py
mysql --local-infile=1 -u root -p -e "source sql/01_schema.sql"
python python/02_amenity_analysis.py
```

3. Open `sql/02_queries.sql` in MySQL Workbench and run one query at a time (highlight it, then Ctrl+Enter).

Notes:
- Run every command from the project root, because the paths are relative.
- If `mysql` is not found, use its full path, for example `C:\Program Files\MySQL\MySQL Server 8.0\bin\mysql.exe`.
- If you see "Loading local data is disabled", run `SET GLOBAL local_infile = 1;` once as an admin.
- The schema script drops and recreates its own tables, so it is safe to re-run.

## Power BI

Connect: Get Data > MySQL database > server `localhost`, database `bangalore_property`, table `v_listings`.

- Power BI needs the **MySQL Connector/NET** driver installed. Restart Power BI after installing it.
- In the login box, choose the Database (Basic) tab and untick "Use encrypted connection" for a local server.
- The report renames the view's columns in Power Query so that the visuals use readable names.
- `pps_outlier_flag` and `amenity_data_available` arrive as True/False. Page 3 filters `pps_outlier_flag` to False, which removes the 43 outliers.
- The report data is imported into the `.pbix`, so the file opens on any PC. Refreshing needs the local MySQL database.

Measures used on the report:

```
Total Listings            = COUNTROWS(BangalorePropertiesClean)
Resale Listings           = CALCULATE(COUNTROWS(BangalorePropertiesClean), BangalorePropertiesClean[property_type] = "Resale")
Avg Resale Price          = CALCULATE(AVERAGE(BangalorePropertiesClean[Price]), BangalorePropertiesClean[property_type] = "Resale")
Avg Resale Price per Sqft = CALCULATE(AVERAGE(BangalorePropertiesClean[price_per_sqft]), BangalorePropertiesClean[property_type] = "Resale")
```

## Findings

**Data quality**
- 6,207 raw rows became 5,475 after removing 732 exact duplicates.
- 71% of listings (3,904 of 5,475) have no amenity data. In the raw file these were coded `9`, so they looked complete. They are treated as missing, not as "No". Amenity results therefore rest on 1,571 listings.
- 43 listings have implausible prices per sq. ft. (outside Rs 639 to Rs 45,610; for example Rs 30 crore for 785 sq. ft.). They are flagged, not deleted.
- My first version of the dashboard had wrong cards: total listings read 384K (it summed a per-locality count) and three resale cards were wrong. They are corrected to 5,475 listings, 405 resale listings, Rs 6,500 per sq. ft. and Rs 94,04,338.

**Market**
- Average price is Rs 1.08 crore. The median is Rs 5,333 per sq. ft. Only 7.4% of listings are resale (405).
- New homes average Rs 7,273 per sq. ft. against Rs 6,500 for resale, about 12% higher. This is a raw comparison and does not control for location or size.
- Luxury (above Rs 3 crore) is 260 listings, 4.7% of the total.
- With outliers excluded, 1 BHK flats have the highest average price per sq. ft. (Rs 8.6K) and 4 BHK the lowest (Rs 6.2K). These are plain averages by size. The 5+ BHK group has only about 23 listings, so it is not reliable.
- Among the 15 localities with the most listings, Bellandur has the highest average price per sq. ft. Across all localities with at least 10 listings, the medians for Richmond Town (Rs 22,759) and Koramangala (Rs 13,814) are far higher than Bellandur's (Rs 8,061). The city median is Rs 5,333.

**Amenities: the dashboard's raw gaps are mostly size and location**
- The dashboard compares average prices and shows a +95% gap for a swimming pool (Rs 11.1M vs Rs 5.7M).
- Flats with pools are also bigger and sit in pricier areas. On log price with outliers removed, the pool gap is +52%. It falls to +13% after holding area, bedrooms and resale status fixed, +9% after also comparing within the same locality, and +4% in a joint model of all five amenities (95% interval -8% to +17%, p = 0.56).
- In the joint model none of the five amenities is statistically significant (estimates between +0.4% and +3.8%).
- The amenity flags are correlated with each other (for example pool and gym 0.51), so single effects are hard to separate.

## Data limits

- One snapshot with no dates, so price trends over time cannot be studied.
- The regression is explanatory, not predictive. It shows the raw gaps are mostly explained by size and location. It does not prove amenities have no effect.
- Only 29% of listings have amenity data, so the amenity findings describe that subset.
- Locality names are not fully standardised (for example spelling variants of Sarjapur Road), so some localities are split.

## Data source

Kaggle dataset, file `Bangalore-selected-columns.csv` (6,207 rows, 10 columns: price, area, location, bedrooms, resale flag and five amenity flags). Check the dataset's licence on Kaggle before reusing it.

## Repo layout

```
data/raw/        original CSV (never edited)
data/clean/      cleaned CSV + cleaning log
python/          cleaning + analysis scripts
notebooks/       amenity analysis notebook (with outputs)
sql/             schema + load, 12 queries
outputs/         analysis tables and chart
powerbi/         dashboard (.pbix) + screenshots
```
