-- =====================================================================
-- SQL Marketing Analytics Assessment 01
-- Student : Ansh Devendra Rai
-- Course  : Data Analytics Master Course 2.0 - IIM SKILLS
-- DB      : PostgreSQL, schema mkt_assessment
-- =====================================================================
SET search_path TO mkt_assessment;

-- =====================================================================
-- SECTION A. PROFILING AND DATA QUALITY
-- =====================================================================

-- A1. Row counts of every table, distinct order_id in orders, intended grain
SELECT 'campaigns' AS table_name, COUNT(*) AS row_count, NULL::bigint AS distinct_order_ids,
       'one row per campaign_id' AS intended_grain FROM campaigns
UNION ALL
SELECT 'customers', COUNT(*), NULL, 'one row per customer_id' FROM customers
UNION ALL
SELECT 'ad_spend', COUNT(*), NULL, 'one row per campaign_id per spend_date' FROM ad_spend
UNION ALL
SELECT 'events', COUNT(*), NULL, 'one row per event_id' FROM events
UNION ALL
SELECT 'orders', COUNT(*), COUNT(DISTINCT order_id),
       'one row per order_id (raw extract, order_id not unique)' FROM orders;
-- Answer: orders has more rows than distinct order_id values, so the raw
-- extract contains duplicate orders that must be removed before analysis.

-- A2. Every order_id that appears more than once, with number of copies
SELECT order_id, COUNT(*) AS copies
FROM orders
GROUP BY order_id
HAVING COUNT(*) > 1
ORDER BY order_id;

-- A3. Result: (a) 60  (b) 120
--     (a) orders with NULL net revenue, (b) customers with missing city
--     (NULL, blank or whitespace-only all count as missing)
SELECT
  (SELECT COUNT(*) FROM orders WHERE net_revenue_inr IS NULL)              AS orders_null_revenue,
  (SELECT COUNT(*) FROM customers WHERE city IS NULL OR TRIM(city) = '')  AS customers_missing_city;

-- A4. Orders whose customer_id does not exist in customers (orphans)
SELECT o.order_id, o.customer_id
FROM orders o
LEFT JOIN customers c ON c.customer_id = o.customer_id
WHERE c.customer_id IS NULL
ORDER BY o.order_id;

-- A5. Distinct values of order_status and product_category, as stored
--     and after TRIM + INITCAP (initial capitals)
SELECT
  COUNT(DISTINCT order_status)                    AS status_raw,
  COUNT(DISTINCT INITCAP(TRIM(order_status)))     AS status_clean,
  COUNT(DISTINCT product_category)                AS category_raw,
  COUNT(DISTINCT INITCAP(TRIM(product_category))) AS category_clean
FROM orders;

-- A6. Orders placed before the customer's signup_date
SELECT COUNT(*) AS orders_before_signup
FROM orders o
JOIN customers c ON c.customer_id = o.customer_id
WHERE o.order_date < c.signup_date;
-- Comment: a customer cannot place an order before they exist as a customer.
-- These rows are timestamp/data-entry errors from the source system, so their
-- dates (and possibly the order itself) cannot be trusted and would distort
-- time-based metrics such as monthly revenue and cohorts.

-- =====================================================================
-- SECTION B. BUILD THE CLEAN LAYER AND RECONCILE
-- =====================================================================

-- B1. clean_orders view
-- Rules:
--  1. One row per order_id: ROW_NUMBER() over order_id, keep rn = 1.
--     (Duplicate copies are identical in every column, so which copy is kept
--      does not change any value.)
--  2. product_category and order_status trimmed and set to initial capitals.
--  3. NULL net_revenue_inr rebuilt as qty x unit price x (1 - discount/100),
--     rounded to 2 decimals. 100.0 avoids integer division.
--  4. Orphan orders (customer not in customers) removed via INNER JOIN.
--  5. Orders placed before the customer's signup_date removed.
DROP VIEW IF EXISTS clean_orders;
CREATE VIEW clean_orders AS
WITH dedup AS (
  SELECT o.*,
         ROW_NUMBER() OVER (PARTITION BY o.order_id
                            ORDER BY o.order_date, o.customer_id) AS rn
  FROM orders o
)
SELECT d.order_id,
       d.customer_id,
       d.order_date,
       INITCAP(TRIM(d.product_category)) AS product_category,
       d.quantity,
       d.unit_price_inr,
       d.discount_pct,
       COALESCE(d.net_revenue_inr,
                ROUND(d.quantity * d.unit_price_inr * (1 - d.discount_pct / 100.0), 2)
               ) AS net_revenue_inr,
       (d.net_revenue_inr IS NULL) AS revenue_rebuilt,
       INITCAP(TRIM(d.order_status)) AS order_status
FROM dedup d
JOIN customers c ON c.customer_id = d.customer_id   -- rule 4
WHERE d.rn = 1                                      -- rule 1
  AND d.order_date >= c.signup_date;                -- rule 5

-- B1 report: row count, total net revenue, total Delivered net revenue
SELECT COUNT(*)                                                         AS clean_rows,
       ROUND(SUM(net_revenue_inr), 2)                                   AS total_net_revenue,
       ROUND(SUM(net_revenue_inr) FILTER (WHERE order_status = 'Delivered'), 2) AS delivered_revenue
FROM clean_orders;

-- B2. Reconcile raw orders to clean_orders.
-- Priority: duplicate > orphan > before signup > revenue rebuilt > kept as is.
-- Revenue shown is the stored value; rebuilt rows show the rebuilt value.
WITH raw AS (
  SELECT o.*,
         ROW_NUMBER() OVER (PARTITION BY o.order_id
                            ORDER BY o.order_date, o.customer_id) AS rn,
         c.customer_id AS cust_found,
         c.signup_date
  FROM orders o
  LEFT JOIN customers c ON c.customer_id = o.customer_id
),
tagged AS (
  SELECT CASE
           WHEN rn > 1                    THEN '3 removed as duplicate'
           WHEN cust_found IS NULL        THEN '4 removed as orphan'
           WHEN order_date < signup_date  THEN '5 removed as before signup'
           WHEN net_revenue_inr IS NULL   THEN '2 kept with revenue rebuilt'
           ELSE                                '1 kept as is'
         END AS disposition,
         COALESCE(net_revenue_inr,
                  ROUND(quantity * unit_price_inr * (1 - discount_pct / 100.0), 2)) AS revenue
  FROM raw
)
SELECT disposition,
       COUNT(*)               AS row_count,
       ROUND(SUM(revenue), 2) AS revenue_inr
FROM tagged
GROUP BY ROLLUP (disposition)
ORDER BY disposition NULLS LAST;
-- The ROLLUP total row equals the raw row count (6,150), and
-- "kept as is" + "kept with revenue rebuilt" equals the B1 clean row count.

-- =====================================================================
-- SECTION C. MARKETING KPIs  (all from clean_orders)
-- =====================================================================

-- C1. Delivered orders, revenue and AOV by channel
SELECT ca.channel,
       COUNT(*)                                AS delivered_orders,
       ROUND(SUM(co.net_revenue_inr), 2)       AS revenue_inr,
       ROUND(AVG(co.net_revenue_inr), 2)       AS avg_order_value_inr
FROM clean_orders co
JOIN customers cu ON cu.customer_id = co.customer_id
JOIN campaigns ca ON ca.campaign_id = cu.acquired_campaign_id
WHERE co.order_status = 'Delivered'
GROUP BY ca.channel
ORDER BY revenue_inr DESC;

-- C2. Ad performance by channel. NULLIF guards every denominator.
SELECT ca.channel,
       SUM(a.impressions)                                                   AS impressions,
       SUM(a.clicks)                                                        AS clicks,
       ROUND(SUM(a.spend_inr), 2)                                           AS spend_inr,
       ROUND(SUM(a.clicks) * 100.0 / NULLIF(SUM(a.impressions), 0), 2)      AS ctr_pct,
       ROUND(SUM(a.spend_inr) / NULLIF(SUM(a.clicks), 0), 2)                AS cpc_inr
FROM ad_spend a
JOIN campaigns ca ON ca.campaign_id = a.campaign_id
GROUP BY ca.channel
ORDER BY ca.channel;

-- C3. New customers, spend, revenue, ROAS and CAC by channel.
-- Each measure is aggregated to channel level in its own CTE BEFORE joining,
-- so joining customers/orders/ad_spend cannot multiply rows (no fan-out).
WITH ch AS (
  SELECT DISTINCT channel FROM campaigns
),
new_cust AS (
  SELECT ca.channel, COUNT(*) AS new_customers
  FROM customers cu JOIN campaigns ca ON ca.campaign_id = cu.acquired_campaign_id
  GROUP BY ca.channel
),
spend AS (
  SELECT ca.channel, SUM(a.spend_inr) AS spend_inr
  FROM ad_spend a JOIN campaigns ca ON ca.campaign_id = a.campaign_id
  GROUP BY ca.channel
),
rev AS (
  SELECT ca.channel, SUM(co.net_revenue_inr) AS revenue_inr
  FROM clean_orders co
  JOIN customers cu ON cu.customer_id = co.customer_id
  JOIN campaigns ca ON ca.campaign_id = cu.acquired_campaign_id
  WHERE co.order_status = 'Delivered'
  GROUP BY ca.channel
)
SELECT ch.channel,
       COALESCE(n.new_customers, 0)                                AS new_customers,
       ROUND(COALESCE(s.spend_inr, 0), 2)                          AS spend_inr,
       ROUND(COALESCE(r.revenue_inr, 0), 2)                        AS revenue_inr,
       ROUND(r.revenue_inr / NULLIF(s.spend_inr, 0), 2)            AS roas,
       ROUND(s.spend_inr / NULLIF(n.new_customers, 0), 2)          AS cac_inr
FROM ch
LEFT JOIN new_cust n ON n.channel = ch.channel
LEFT JOIN spend    s ON s.channel = ch.channel
LEFT JOIN rev      r ON r.channel = ch.channel
ORDER BY roas DESC NULLS LAST;
-- Note: Organic Search has zero paid spend, so ROAS is NULL (sorted last) and
-- CAC is 0. Email has by far the best ROAS (~4x); Influencer and Meta Ads
-- return well under 1 rupee of revenue per rupee spent.

-- C4. Highest-revenue campaign in each channel (ties all shown via RANK)
WITH camp_rev AS (
  SELECT ca.channel, ca.campaign_name,
         SUM(co.net_revenue_inr) AS revenue_inr,
         RANK() OVER (PARTITION BY ca.channel
                      ORDER BY SUM(co.net_revenue_inr) DESC) AS rnk
  FROM clean_orders co
  JOIN customers cu ON cu.customer_id = co.customer_id
  JOIN campaigns ca ON ca.campaign_id = cu.acquired_campaign_id
  WHERE co.order_status = 'Delivered'
  GROUP BY ca.channel, ca.campaign_name
)
SELECT channel, campaign_name, ROUND(revenue_inr, 2) AS revenue_inr
FROM camp_rev
WHERE rnk = 1
ORDER BY revenue_inr DESC;

-- C5. Monthly revenue and month-over-month % change (first month NULL)
WITH m AS (
  SELECT DATE_TRUNC('month', order_date)::date AS month,
         SUM(net_revenue_inr)                  AS revenue_inr
  FROM clean_orders
  WHERE order_status = 'Delivered'
  GROUP BY 1
)
SELECT month,
       ROUND(revenue_inr, 2) AS revenue_inr,
       ROUND((revenue_inr - LAG(revenue_inr) OVER (ORDER BY month)) * 100.0
             / NULLIF(LAG(revenue_inr) OVER (ORDER BY month), 0), 1) AS mom_change_pct
FROM m
ORDER BY month;

-- =====================================================================
-- SECTION D. FUNNEL AND COHORTS
-- =====================================================================

-- D1. Customer-level funnel by channel (each customer counted once per stage)
WITH f AS (
  SELECT ca.channel,
         COUNT(DISTINCT e.customer_id) FILTER (WHERE e.event_type = 'visit')       AS visitors,
         COUNT(DISTINCT e.customer_id) FILTER (WHERE e.event_type = 'add_to_cart') AS carts,
         COUNT(DISTINCT e.customer_id) FILTER (WHERE e.event_type = 'checkout')    AS checkouts,
         COUNT(DISTINCT e.customer_id) FILTER (WHERE e.event_type = 'purchase')    AS purchasers
  FROM events e
  JOIN customers cu ON cu.customer_id = e.customer_id
  JOIN campaigns ca ON ca.campaign_id = cu.acquired_campaign_id
  GROUP BY ca.channel
)
SELECT channel, visitors, carts, checkouts, purchasers,
       ROUND(carts      * 100.0 / NULLIF(visitors, 0), 1)  AS visit_to_cart_pct,
       ROUND(checkouts  * 100.0 / NULLIF(carts, 0), 1)     AS cart_to_checkout_pct,
       ROUND(purchasers * 100.0 / NULLIF(checkouts, 0), 1) AS checkout_to_purchase_pct,
       ROUND(purchasers * 100.0 / NULLIF(visitors, 0), 1)  AS visit_to_purchase_pct
FROM f
ORDER BY visit_to_purchase_pct DESC;

-- D2. Funnel validation
SELECT
  (SELECT COUNT(DISTINCT p.customer_id)
     FROM events p
    WHERE p.event_type = 'purchase'
      AND NOT EXISTS (SELECT 1 FROM events c
                       WHERE c.customer_id = p.customer_id
                         AND c.event_type = 'checkout'))          AS purchase_without_checkout,
  (SELECT COUNT(DISTINCT p.customer_id)
     FROM events p
    WHERE p.event_type = 'purchase'
      AND NOT EXISTS (SELECT 1 FROM orders o
                       WHERE o.customer_id = p.customer_id))      AS purchase_without_raw_order;
-- Result: (a) 0  (b) 18
-- Comment on (b): 18 customers have a purchase event but no order row at all.
-- The 18 IDs are 3 base customers x 6 replicas, so this is one source issue
-- copied by the dataset expansion. Section A showed the same kind of problem
-- from the other side: 36 orphan orders (A4) carry customer_ids (99001+,
-- 205001+ ...) that do not exist in customers. The most likely cause is that
-- these purchases were written to orders with a wrong customer_id, or were
-- lost during extraction. The ID patterns do not let us match them
-- one-to-one, so the event system and the order system do not fully
-- reconcile: event-based purchaser counts run slightly ahead of order data.

-- D3. Cohort retention: cohort = month of first Delivered order in clean_orders
WITH d AS (
  SELECT customer_id, DATE_TRUNC('month', order_date)::date AS m
  FROM clean_orders
  WHERE order_status = 'Delivered'
),
first_m AS (
  SELECT customer_id, MIN(m) AS cohort_month FROM d GROUP BY customer_id
),
act AS (
  SELECT DISTINCT f.cohort_month, d.customer_id,
         (EXTRACT(YEAR FROM AGE(d.m, f.cohort_month)) * 12
          + EXTRACT(MONTH FROM AGE(d.m, f.cohort_month)))::int AS month_no
  FROM d JOIN first_m f ON f.customer_id = d.customer_id
)
SELECT cohort_month,
       COUNT(DISTINCT customer_id) FILTER (WHERE month_no = 0) AS cohort_size,
       ROUND(COUNT(DISTINCT customer_id) FILTER (WHERE month_no = 1) * 100.0
             / NULLIF(COUNT(DISTINCT customer_id) FILTER (WHERE month_no = 0), 0), 1) AS m1_pct,
       ROUND(COUNT(DISTINCT customer_id) FILTER (WHERE month_no = 2) * 100.0
             / NULLIF(COUNT(DISTINCT customer_id) FILTER (WHERE month_no = 0), 0), 1) AS m2_pct,
       ROUND(COUNT(DISTINCT customer_id) FILTER (WHERE month_no = 3) * 100.0
             / NULLIF(COUNT(DISTINCT customer_id) FILTER (WHERE month_no = 0), 0), 1) AS m3_pct
FROM act
GROUP BY cohort_month
ORDER BY cohort_month;
-- Comment: cohorts I would not trust:
--  * 2026-01 and 2026-02: only 6 customers each. Because the data was expanded
--    with 6 copies of every customer, that is really ONE original customer,
--    and both cohorts fall after the Jul-Dec 2025 acquisition window.
--  * 2025-12 (and partly 2025-11): orders end on 2026-03-28, so month 3 is
--    an incomplete month and later months have less time to be observed.
--  * 2025-07: small (282) and starts mid-month (first order 2025-07-12).
--  * In general, every cohort size is 6x the real sample, so percentages look
--    more stable than the underlying data really is.
-- The most reliable cohorts are 2025-08 to 2025-10 (largest, fully observed).
