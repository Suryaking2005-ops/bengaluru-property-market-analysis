-- =====================================================================
-- 02_queries.sql   (MySQL 8.0+)
-- Run after 01_schema.sql.  Run ONE query at a time in Workbench
-- (highlight it, then Ctrl+Enter).
-- Prices are in rupees. 1 lakh = 100,000.  1 crore = 10,000,000.
-- MySQL has no MEDIAN(), so medians use ROW_NUMBER() + COUNT() windows:
-- the median is the average of the middle one or two rows.
-- =====================================================================
USE bangalore_property;


-- Q1. RECONCILIATION: do these match the Power BI cards? --------------
-- Expect: 5475 listings, ~1.080 crore average, ~5333 median price/sqft,
--         405 resale listings (7.4%)
SELECT COUNT(*)                                  AS total_listings,
       ROUND(AVG(price) / 1e7, 3)                AS avg_price_crore,
       SUM(is_resale)                            AS resale_listings,
       ROUND(100 * SUM(is_resale) / COUNT(*), 1) AS resale_pct,
       (SELECT ROUND(AVG(price_per_sqft))
          FROM (SELECT price_per_sqft,
                       ROW_NUMBER() OVER (ORDER BY price_per_sqft) AS rn,
                       COUNT(*)     OVER ()                        AS cnt
                  FROM listings) r
         WHERE rn IN (FLOOR((cnt + 1) / 2), CEIL((cnt + 1) / 2)))
                                                 AS median_price_per_sqft
FROM listings;


-- Q2. Price and size by bedroom category (average vs median) ----------
WITH ranked AS (
    SELECT bedroom_category, price, price_per_sqft, area_sqft,
           ROW_NUMBER() OVER (PARTITION BY bedroom_category ORDER BY price) AS rn_price,
           ROW_NUMBER() OVER (PARTITION BY bedroom_category ORDER BY price_per_sqft) AS rn_pps,
           COUNT(*)     OVER (PARTITION BY bedroom_category) AS cnt
    FROM listings
)
SELECT bedroom_category,
       COUNT(*)                                                     AS listings,
       ROUND(AVG(price) / 1e5, 1)                                   AS avg_price_lakh,
       ROUND(AVG(CASE WHEN rn_price IN (FLOOR((cnt+1)/2), CEIL((cnt+1)/2))
                      THEN price END) / 1e5, 1)                     AS median_price_lakh,
       ROUND(AVG(area_sqft))                                        AS avg_area_sqft,
       ROUND(AVG(CASE WHEN rn_pps IN (FLOOR((cnt+1)/2), CEIL((cnt+1)/2))
                      THEN price_per_sqft END))                     AS median_price_per_sqft
FROM ranked
GROUP BY bedroom_category
ORDER BY bedroom_category;


-- Q3. Locality ranking: supply vs price (localities with 10+ listings)
-- RANK() window function on two different measures.
WITH ranked AS (
    SELECT lo.locality_name, li.price_per_sqft,
           ROW_NUMBER() OVER (PARTITION BY lo.locality_id ORDER BY li.price_per_sqft) AS rn,
           COUNT(*)     OVER (PARTITION BY lo.locality_id) AS cnt
    FROM listings li
    JOIN localities lo ON lo.locality_id = li.locality_id
    WHERE lo.is_small = 0
),
locality_stats AS (
    SELECT locality_name,
           MAX(cnt) AS listings,
           AVG(CASE WHEN rn IN (FLOOR((cnt+1)/2), CEIL((cnt+1)/2))
                    THEN price_per_sqft END) AS median_pps
    FROM ranked
    GROUP BY locality_name
)
SELECT locality_name, listings, ROUND(median_pps) AS median_pps,
       RANK() OVER (ORDER BY listings DESC)   AS supply_rank,
       RANK() OVER (ORDER BY median_pps DESC) AS price_rank
FROM locality_stats
ORDER BY supply_rank
LIMIT 10;


-- Q4. Locality premium or discount against the city median ------------
WITH ranked AS (
    SELECT lo.locality_name, li.price_per_sqft,
           ROW_NUMBER() OVER (PARTITION BY lo.locality_id ORDER BY li.price_per_sqft) AS rn,
           COUNT(*)     OVER (PARTITION BY lo.locality_id) AS cnt
    FROM listings li
    JOIN localities lo ON lo.locality_id = li.locality_id
    WHERE lo.is_small = 0
),
loc AS (
    SELECT locality_name, MAX(cnt) AS listings,
           AVG(CASE WHEN rn IN (FLOOR((cnt+1)/2), CEIL((cnt+1)/2))
                    THEN price_per_sqft END) AS loc_median
    FROM ranked
    GROUP BY locality_name
),
city AS (
    SELECT AVG(price_per_sqft) AS city_median
    FROM (SELECT price_per_sqft,
                 ROW_NUMBER() OVER (ORDER BY price_per_sqft) AS rn,
                 COUNT(*)     OVER ()                        AS cnt
          FROM listings) r
    WHERE rn IN (FLOOR((cnt+1)/2), CEIL((cnt+1)/2))
)
SELECT loc.locality_name, loc.listings,
       ROUND(loc.loc_median)                                   AS median_pps,
       ROUND(100 * (loc.loc_median / city.city_median - 1), 1) AS vs_city_pct
FROM loc CROSS JOIN city
ORDER BY loc.loc_median DESC
LIMIT 10;


-- Q5. New vs resale price per sq. ft., by bedroom size + overall ------
SELECT bedroom_category,
       SUM(is_resale = 0)                                      AS new_listings,
       SUM(is_resale = 1)                                      AS resale_listings,
       ROUND(AVG(CASE WHEN is_resale = 0 THEN price_per_sqft END)) AS new_avg_pps,
       ROUND(AVG(CASE WHEN is_resale = 1 THEN price_per_sqft END)) AS resale_avg_pps,
       ROUND(100 * (AVG(CASE WHEN is_resale = 0 THEN price_per_sqft END)
                  / AVG(CASE WHEN is_resale = 1 THEN price_per_sqft END) - 1), 1)
                                                               AS new_premium_pct
FROM listings
GROUP BY bedroom_category
UNION ALL
SELECT 'All sizes',
       SUM(is_resale = 0), SUM(is_resale = 1),
       ROUND(AVG(CASE WHEN is_resale = 0 THEN price_per_sqft END)),
       ROUND(AVG(CASE WHEN is_resale = 1 THEN price_per_sqft END)),
       ROUND(100 * (AVG(CASE WHEN is_resale = 0 THEN price_per_sqft END)
                  / AVG(CASE WHEN is_resale = 1 THEN price_per_sqft END) - 1), 1)
FROM listings
ORDER BY bedroom_category;   -- 'All sizes' sorts after the digits


-- Q6. DATA QUALITY: how much amenity data is missing? -----------------
-- This decides how far the amenity analysis can be trusted.
SELECT CASE WHEN is_resale = 1 THEN 'Resale' ELSE 'New' END AS property_type,
       COUNT(*)                                              AS listings,
       SUM(amenity_data_available)                           AS with_amenity_data,
       ROUND(100 * SUM(amenity_data_available) / COUNT(*), 1) AS pct_with_data
FROM listings
GROUP BY is_resale
ORDER BY is_resale;


-- Q7. Raw amenity price gap, only listings with amenity data ----------
-- RAW gaps. They ignore size and location, so they overstate the effect.
-- See python/02_amenity_analysis.py for the adjusted numbers.
WITH amenity_long AS (
    SELECT 'Swimming pool' AS amenity, swimming_pool AS has_it, price, area_sqft FROM listings WHERE amenity_data_available = 1
    UNION ALL SELECT 'Gymnasium',          gymnasium,          price, area_sqft FROM listings WHERE amenity_data_available = 1
    UNION ALL SELECT 'Jogging track',      jogging_track,      price, area_sqft FROM listings WHERE amenity_data_available = 1
    UNION ALL SELECT 'Landscaped gardens', landscaped_gardens, price, area_sqft FROM listings WHERE amenity_data_available = 1
    UNION ALL SELECT 'Maintenance staff',  maintenance_staff,  price, area_sqft FROM listings WHERE amenity_data_available = 1
)
SELECT amenity,
       SUM(has_it = 1)                                              AS with_amenity,
       SUM(has_it = 0)                                              AS without_amenity,
       ROUND(AVG(CASE WHEN has_it = 1 THEN price END) / 1e5)        AS avg_price_with_lakh,
       ROUND(AVG(CASE WHEN has_it = 0 THEN price END) / 1e5)        AS avg_price_without_lakh,
       ROUND(100 * (AVG(CASE WHEN has_it = 1 THEN price END)
                  / AVG(CASE WHEN has_it = 0 THEN price END) - 1))  AS raw_price_gap_pct,
       ROUND(AVG(CASE WHEN has_it = 1 THEN area_sqft END))          AS avg_area_with,
       ROUND(AVG(CASE WHEN has_it = 0 THEN area_sqft END))          AS avg_area_without
FROM amenity_long
GROUP BY amenity
ORDER BY raw_price_gap_pct DESC;


-- Q8. Where does the market value sit? Cumulative share by locality ---
WITH locality_value AS (
    SELECT lo.locality_name, SUM(li.price) AS total_value
    FROM listings li
    JOIN localities lo ON lo.locality_id = li.locality_id
    GROUP BY lo.locality_name
)
SELECT locality_name,
       ROUND(total_value / 1e7)                                  AS total_value_crore,
       ROUND(100 * total_value / SUM(total_value) OVER (), 1)    AS share_pct,
       ROUND(100 * SUM(total_value) OVER (ORDER BY total_value DESC)
                 / SUM(total_value) OVER (), 1)                  AS cumulative_pct
FROM locality_value
ORDER BY total_value DESC
LIMIT 10;


-- Q9. Each listing against its own locality + size peers (window fn) --
SELECT lo.locality_name, li.listing_id, li.bedroom_category, li.price_per_sqft,
       ROUND(AVG(li.price_per_sqft) OVER (PARTITION BY li.locality_id, li.bedroom_category)) AS peer_avg_pps,
       ROUND(100 * (li.price_per_sqft
             / AVG(li.price_per_sqft) OVER (PARTITION BY li.locality_id, li.bedroom_category) - 1)) AS vs_peers_pct
FROM listings li
JOIN localities lo ON lo.locality_id = li.locality_id
WHERE lo.is_small = 0
ORDER BY vs_peers_pct DESC
LIMIT 10;


-- Q10. Luxury segment (above Rs 3 crore): where is it concentrated?
SELECT lo.locality_name,
       COUNT(*)                                                    AS listings,
       SUM(li.price_segment = 'Luxury')                            AS luxury_listings,
       ROUND(100 * SUM(li.price_segment = 'Luxury') / COUNT(*), 1) AS luxury_pct
FROM listings li
JOIN localities lo ON lo.locality_id = li.locality_id
WHERE lo.is_small = 0
GROUP BY lo.locality_name
HAVING SUM(li.price_segment = 'Luxury') > 0
ORDER BY luxury_listings DESC
LIMIT 10;


-- Q11. Outlier audit: flagged listings with the highest price/sqft ----
SELECT li.listing_id, lo.locality_name, li.bedrooms, li.area_sqft,
       ROUND(li.price / 1e7, 2) AS price_crore, li.price_per_sqft
FROM listings li
JOIN localities lo ON lo.locality_id = li.locality_id
WHERE li.pps_outlier_flag = 1
ORDER BY li.price_per_sqft DESC
LIMIT 8;


-- Q12. Do flagged outliers change the headline numbers? ---------------
WITH versions AS (
    SELECT 'All listings' AS version, price, price_per_sqft FROM listings
    UNION ALL
    SELECT 'Outliers removed', price, price_per_sqft FROM listings WHERE pps_outlier_flag = 0
),
ranked AS (
    SELECT version, price, price_per_sqft,
           ROW_NUMBER() OVER (PARTITION BY version ORDER BY price_per_sqft) AS rn,
           COUNT(*)     OVER (PARTITION BY version) AS cnt
    FROM versions
)
SELECT version,
       COUNT(*)                                   AS listings,
       ROUND(AVG(price) / 1e7, 3)                 AS avg_price_crore,
       ROUND(AVG(price_per_sqft))                 AS avg_price_per_sqft,
       ROUND(AVG(CASE WHEN rn IN (FLOOR((cnt+1)/2), CEIL((cnt+1)/2))
                      THEN price_per_sqft END))   AS median_price_per_sqft
FROM ranked
GROUP BY version
ORDER BY version;
