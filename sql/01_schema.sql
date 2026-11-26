-- =====================================================================
-- 01_schema.sql   (MySQL 8.0.16+)
-- Creates the database, loads the cleaned CSV into a staging table,
-- builds typed tables with rules, and creates one view for Power BI.
--
-- Run from the PROJECT ROOT so the relative CSV path works:
--   mysql --local-infile=1 -u root -p < sql/01_schema.sql
--
-- If you get "Loading local data is disabled":
--   run once as admin:  SET GLOBAL local_infile = 1;
--   (in MySQL Workbench: Connection > Advanced > Others, add
--    OPT_LOCAL_INFILE=1)
-- =====================================================================

CREATE DATABASE IF NOT EXISTS bangalore_property
    DEFAULT CHARACTER SET utf8mb4;
USE bangalore_property;

DROP VIEW  IF EXISTS v_listings;
DROP TABLE IF EXISTS listings;
DROP TABLE IF EXISTS localities;
DROP TABLE IF EXISTS stg_listings;

-- 1. Staging table: raw copy of the cleaned CSV, no rules yet -----------------
CREATE TABLE stg_listings (
    listing_id                 INT,
    price                      BIGINT,
    area_sqft                  INT,
    price_per_sqft             DECIMAL(12,2),
    location                   VARCHAR(100),
    location_final             VARCHAR(100),
    listing_count_in_locality  INT,
    bedrooms                   TINYINT,
    bedroom_category           VARCHAR(10),
    property_type              VARCHAR(10),
    is_resale                  TINYINT,
    price_segment              VARCHAR(10),
    maintenance_staff          TINYINT NULL,
    gymnasium                  TINYINT NULL,
    swimming_pool              TINYINT NULL,
    landscaped_gardens         TINYINT NULL,
    jogging_track              TINYINT NULL,
    amenity_data_available     TINYINT,
    pps_outlier_flag           TINYINT
);

-- Empty amenity cells in the CSV mean "not specified" -> load as real NULL.
LOAD DATA LOCAL INFILE 'data/clean/bangalore_properties_clean.csv'
INTO TABLE stg_listings
FIELDS TERMINATED BY ',' OPTIONALLY ENCLOSED BY '"'
LINES TERMINATED BY '\n'
IGNORE 1 LINES
(listing_id, price, area_sqft, price_per_sqft, location, location_final,
 listing_count_in_locality, bedrooms, bedroom_category, property_type,
 is_resale, price_segment,
 @maint, @gym, @pool, @garden, @jog,
 amenity_data_available, pps_outlier_flag)
SET maintenance_staff  = NULLIF(@maint,   ''),
    gymnasium          = NULLIF(@gym,     ''),
    swimming_pool      = NULLIF(@pool,    ''),
    landscaped_gardens = NULLIF(@garden,  ''),
    jogging_track      = NULLIF(@jog,     '');

-- 2. Localities table: one row per locality -----------------------------------
CREATE TABLE localities (
    locality_id    INT          NOT NULL AUTO_INCREMENT,
    locality_name  VARCHAR(100) NOT NULL,
    listing_count  INT          NOT NULL,
    is_small       TINYINT(1)   NOT NULL,          -- fewer than 10 listings
    PRIMARY KEY (locality_id),
    UNIQUE KEY uq_locality_name (locality_name),
    CONSTRAINT chk_listing_count CHECK (listing_count > 0)
) ENGINE = InnoDB;

INSERT INTO localities (locality_name, listing_count, is_small)
SELECT location, COUNT(*), COUNT(*) < 10
FROM   stg_listings
GROUP  BY location;

-- 3. Listings table: typed, with rules that stop bad data getting in ----------
CREATE TABLE listings (
    listing_id              INT           NOT NULL,
    locality_id             INT           NOT NULL,
    price                   BIGINT        NOT NULL,
    area_sqft               INT           NOT NULL,
    price_per_sqft          DECIMAL(12,2) NOT NULL,
    bedrooms                TINYINT       NOT NULL,
    bedroom_category        VARCHAR(10)   NOT NULL,
    is_resale               TINYINT(1)    NOT NULL,
    price_segment           VARCHAR(10)   NOT NULL,
    -- NULL means "not specified in the listing". It does NOT mean "No".
    maintenance_staff       TINYINT(1)    NULL,
    gymnasium               TINYINT(1)    NULL,
    swimming_pool           TINYINT(1)    NULL,
    landscaped_gardens      TINYINT(1)    NULL,
    jogging_track           TINYINT(1)    NULL,
    amenity_data_available  TINYINT(1)    NOT NULL,
    pps_outlier_flag        TINYINT(1)    NOT NULL,
    PRIMARY KEY (listing_id),
    INDEX idx_listings_locality (locality_id),
    INDEX idx_listings_bedrooms (bedroom_category),
    CONSTRAINT fk_listings_locality FOREIGN KEY (locality_id)
        REFERENCES localities (locality_id),
    CONSTRAINT chk_price    CHECK (price > 0),
    CONSTRAINT chk_area     CHECK (area_sqft > 0),
    CONSTRAINT chk_bedrooms CHECK (bedrooms BETWEEN 1 AND 7),
    CONSTRAINT chk_segment  CHECK (price_segment IN ('Luxury', 'Standard'))
) ENGINE = InnoDB;

INSERT INTO listings
SELECT s.listing_id, l.locality_id, s.price, s.area_sqft, s.price_per_sqft,
       s.bedrooms, s.bedroom_category, s.is_resale, s.price_segment,
       s.maintenance_staff, s.gymnasium, s.swimming_pool,
       s.landscaped_gardens, s.jogging_track,
       s.amenity_data_available, s.pps_outlier_flag
FROM   stg_listings s
JOIN   localities   l ON l.locality_name = s.location;

-- 4. One flat view for Power BI to read ----------------------------------------
CREATE VIEW v_listings AS
SELECT li.listing_id,
       lo.locality_name                                        AS location,
       CASE WHEN lo.is_small = 1 THEN 'Other'
            ELSE lo.locality_name END                          AS location_final,
       li.price, li.area_sqft, li.price_per_sqft,
       li.bedrooms, li.bedroom_category,
       CASE WHEN li.bedrooms >= 5 THEN 5 ELSE li.bedrooms END  AS bedroom_sort,
       CASE WHEN li.is_resale = 1 THEN 'Resale' ELSE 'New' END AS property_type,
       li.price_segment,
       li.maintenance_staff, li.gymnasium, li.swimming_pool,
       li.landscaped_gardens, li.jogging_track,
       li.amenity_data_available, li.pps_outlier_flag
FROM   listings   li
JOIN   localities lo ON lo.locality_id = li.locality_id;

DROP TABLE stg_listings;   -- staging is no longer needed

-- 5. Sanity check: expect 5475 listings, 302 localities ------------------------
SELECT COUNT(*) AS listings, COUNT(DISTINCT locality_id) AS localities
FROM   listings;
