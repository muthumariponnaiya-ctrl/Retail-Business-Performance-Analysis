/* =========================================================================
   RETAIL BUSINESS PERFORMANCE & PROFITABILITY ANALYSIS
   -------------------------------------------------------------------------
   Dialect: PostgreSQL (works with minor tweaks in MySQL / SQL Server)
   Source data: retail transactions (Sample Superstore-style export)
   Load cleaned_superstore.csv into the table below before running.
   ========================================================================= */


/* -------------------------------------------------------------------------
   1. SCHEMA + IMPORT
   ------------------------------------------------------------------------- */
DROP TABLE IF EXISTS retail_transactions;

CREATE TABLE retail_transactions (
    order_id             BIGINT,
    item_id              BIGINT,
    item                 TEXT,
    category             TEXT,        -- top-level: Office Supplies / Furniture / Technology
    sub_category         TEXT,        -- granular product type: Paper, Chairs, Binders, etc.
    container            TEXT,
    customer_id          BIGINT,
    customer_name        TEXT,
    customer_segment     TEXT,
    order_date           DATE,
    ship_date            DATE,
    ship_mode            TEXT,
    order_priority       TEXT,
    region               TEXT,
    state                TEXT,
    city                 TEXT,
    postal_code          TEXT,
    discount             NUMERIC(5,4),
    order_quantity       INT,
    product_base_margin  NUMERIC(6,4),
    profit               NUMERIC(12,2),
    sales                NUMERIC(12,2),
    shipping_cost        NUMERIC(12,2),
    unit_price           NUMERIC(12,2)
);

-- \copy retail_transactions FROM 'cleaned_superstore.csv' WITH (FORMAT csv, HEADER true);


/* -------------------------------------------------------------------------
   2. CLEAN / VALIDATE  (mirrors the Python cleaning step; safe to re-run)
   ------------------------------------------------------------------------- */

-- 2a. Remove exact duplicate transactions
DELETE FROM retail_transactions a
USING retail_transactions b
WHERE a.ctid < b.ctid
  AND a.order_id = b.order_id
  AND a.item_id = b.item_id
  AND a.sales = b.sales
  AND a.profit = b.profit;

-- 2b. Drop rows with missing/unparseable dates or non-positive sales (bad records)
DELETE FROM retail_transactions
WHERE order_date IS NULL
   OR ship_date IS NULL
   OR sales <= 0;

-- 2c. Null-safe standardization of key categorical fields
UPDATE retail_transactions
SET region = COALESCE(NULLIF(TRIM(region), ''), 'Unknown'),
    category = COALESCE(NULLIF(TRIM(category), ''), 'Unknown'),
    sub_category = COALESCE(NULLIF(TRIM(sub_category), ''), 'Unknown');

-- 2d. Sanity check: no more nulls in fields the analysis depends on
SELECT
    SUM(CASE WHEN order_date IS NULL THEN 1 ELSE 0 END)     AS null_order_date,
    SUM(CASE WHEN sales IS NULL THEN 1 ELSE 0 END)          AS null_sales,
    SUM(CASE WHEN profit IS NULL THEN 1 ELSE 0 END)         AS null_profit
FROM retail_transactions;


/* -------------------------------------------------------------------------
   3. PROFIT MARGIN BY CATEGORY & SUB-CATEGORY
   ------------------------------------------------------------------------- */

-- 3a. Profit margin by top-level Category
SELECT
    category,
    SUM(sales)                                    AS total_sales,
    SUM(profit)                                   AS total_profit,
    ROUND(SUM(profit) / NULLIF(SUM(sales), 0) * 100, 2)  AS profit_margin_pct,
    COUNT(DISTINCT order_id)                      AS orders
FROM retail_transactions
GROUP BY category
ORDER BY profit_margin_pct;

-- 3b. Profit margin by Category + Sub-Category (drill-down)
SELECT
    category,
    sub_category,
    SUM(sales)                                            AS total_sales,
    SUM(profit)                                           AS total_profit,
    ROUND(SUM(profit) / NULLIF(SUM(sales), 0) * 100, 2)   AS profit_margin_pct,
    ROUND(AVG(discount) * 100, 1)                         AS avg_discount_pct,
    ROUND(AVG(ship_date - order_date), 1)                 AS avg_fulfillment_days
FROM retail_transactions
GROUP BY category, sub_category
ORDER BY profit_margin_pct ASC;   -- worst (biggest profit drains) first

-- 3c. Top 5 profit-draining sub-categories
SELECT category, sub_category,
       SUM(profit) AS total_profit,
       ROUND(SUM(profit) / NULLIF(SUM(sales), 0) * 100, 2) AS profit_margin_pct
FROM retail_transactions
GROUP BY category, sub_category
ORDER BY profit_margin_pct ASC
LIMIT 5;


/* -------------------------------------------------------------------------
   4. INVENTORY / FULFILLMENT SPEED vs. PROFITABILITY
   (order_date -> ship_date lag used as an inventory-turnover proxy;
    join in real on-hand inventory-days data here if available)
   ------------------------------------------------------------------------- */

SELECT
    CASE
        WHEN (ship_date - order_date) <= 1  THEN '0-1 days'
        WHEN (ship_date - order_date) <= 3  THEN '2-3 days'
        WHEN (ship_date - order_date) <= 7  THEN '4-7 days'
        WHEN (ship_date - order_date) <= 14 THEN '8-14 days'
        ELSE '15+ days'
    END AS fulfillment_bucket,
    COUNT(DISTINCT order_id)                              AS orders,
    ROUND(AVG(profit / NULLIF(sales, 0)) * 100, 2)         AS avg_profit_margin_pct
FROM retail_transactions
GROUP BY 1
ORDER BY MIN(ship_date - order_date);


/* -------------------------------------------------------------------------
   5. SEASONAL PRODUCT BEHAVIOR
   ------------------------------------------------------------------------- */

-- 5a. Sales & profit by season and category
SELECT
    CASE EXTRACT(MONTH FROM order_date)::int
        WHEN 12 THEN 'Winter' WHEN 1 THEN 'Winter' WHEN 2 THEN 'Winter'
        WHEN 3  THEN 'Spring' WHEN 4 THEN 'Spring' WHEN 5 THEN 'Spring'
        WHEN 6  THEN 'Summer' WHEN 7 THEN 'Summer' WHEN 8 THEN 'Summer'
        ELSE 'Fall'
    END AS season,
    category,
    SUM(sales)  AS total_sales,
    SUM(profit) AS total_profit
FROM retail_transactions
GROUP BY 1, 2
ORDER BY 1, 2;

-- 5b. Monthly sales & profit trend (for seasonality line chart)
SELECT
    DATE_TRUNC('month', order_date) AS month,
    SUM(sales)  AS total_sales,
    SUM(profit) AS total_profit
FROM retail_transactions
GROUP BY 1
ORDER BY 1;

-- 5c. Most seasonal sub-categories (share of annual sales concentrated in one season)
WITH season_sales AS (
    SELECT
        sub_category,
        CASE EXTRACT(MONTH FROM order_date)::int
            WHEN 12 THEN 'Winter' WHEN 1 THEN 'Winter' WHEN 2 THEN 'Winter'
            WHEN 3  THEN 'Spring' WHEN 4 THEN 'Spring' WHEN 5 THEN 'Spring'
            WHEN 6  THEN 'Summer' WHEN 7 THEN 'Summer' WHEN 8 THEN 'Summer'
            ELSE 'Fall'
        END AS season,
        SUM(sales) AS sales
    FROM retail_transactions
    GROUP BY 1, 2
),
totals AS (
    SELECT sub_category, SUM(sales) AS total_sales
    FROM season_sales GROUP BY 1
)
SELECT s.sub_category,
       s.season,
       s.sales,
       ROUND(s.sales / NULLIF(t.total_sales, 0) * 100, 1) AS pct_of_annual_sales
FROM season_sales s
JOIN totals t ON s.sub_category = t.sub_category
ORDER BY pct_of_annual_sales DESC
LIMIT 10;


/* -------------------------------------------------------------------------
   6. REGIONAL PERFORMANCE
   ------------------------------------------------------------------------- */
SELECT
    region,
    SUM(sales)  AS total_sales,
    SUM(profit) AS total_profit,
    ROUND(AVG(discount) * 100, 1)                        AS avg_discount_pct,
    ROUND(SUM(profit) / NULLIF(SUM(sales), 0) * 100, 2)  AS profit_margin_pct
FROM retail_transactions
GROUP BY region
ORDER BY profit_margin_pct;


/* -------------------------------------------------------------------------
   7. SLOW-MOVING / OVERSTOCK RISK FLAGS
   (negative margin + longer-than-median fulfillment => discontinue/renegotiate candidate)
   ------------------------------------------------------------------------- */
WITH sub_stats AS (
    SELECT
        category, sub_category,
        SUM(sales)  AS total_sales,
        SUM(profit) AS total_profit,
        ROUND(SUM(profit) / NULLIF(SUM(sales), 0) * 100, 2) AS profit_margin_pct,
        AVG(ship_date - order_date) AS avg_fulfillment_days
    FROM retail_transactions
    GROUP BY category, sub_category
),
median_fulfillment AS (
    SELECT PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY avg_fulfillment_days) AS med
    FROM sub_stats
)
SELECT
    s.*,
    CASE
        WHEN s.profit_margin_pct < 0 AND s.avg_fulfillment_days > m.med
            THEN 'High Risk - Discontinue/Renegotiate'
        WHEN s.profit_margin_pct < 5
            THEN 'Watch - Thin Margin'
        ELSE 'Healthy'
    END AS risk_flag
FROM sub_stats s, median_fulfillment m
ORDER BY s.profit_margin_pct;
