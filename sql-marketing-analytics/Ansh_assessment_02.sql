-- =====================================================================
-- SQL Assessment 02: Database Analysis, Advanced Querying and Window Functions
-- Student : Ansh Devendra Rai
-- Course  : Data Analytics Master Course 2.0 - IIM SKILLS
-- DB      : PostgreSQL, schema mkt_assessment (clean_orders view from Assignment 01)
-- Revenue = net_revenue_inr of Delivered orders in clean_orders unless stated.
-- =====================================================================
SET search_path TO mkt_assessment;

-- =====================================================================
-- SECTION E. DATABASE STRUCTURE AND QUERY FUNDAMENTALS
-- =====================================================================

-- E1. Understanding database relationships
-- E1.1 Primary keys (verified from the catalog by the query below):
--   campaigns.campaign_id, customers.customer_id, ad_spend.spend_id,
--   events.event_id. orders has NO primary key (raw landing table).
SELECT tc.table_name, kcu.column_name, tc.constraint_type
FROM information_schema.table_constraints tc
JOIN information_schema.key_column_usage kcu
  ON kcu.constraint_name = tc.constraint_name AND kcu.table_schema = tc.table_schema
WHERE tc.table_schema = 'mkt_assessment'
  AND tc.constraint_type IN ('PRIMARY KEY', 'FOREIGN KEY')
ORDER BY tc.constraint_type DESC, tc.table_name;
-- E1.2 Foreign keys (declared):
--   customers.acquired_campaign_id -> campaigns.campaign_id
--   ad_spend.campaign_id           -> campaigns.campaign_id
--   events.customer_id             -> customers.customer_id
--   Logical (NOT declared) key: orders.customer_id -> customers.customer_id.
--   It is left undeclared on purpose so the raw extract can load orphan rows.
-- E1.3 campaigns-customers: one campaign acquires many customers; each
--   customer is acquired by exactly one campaign (one-to-many).
-- E1.4 customers-orders: one customer can place zero or many orders; each
--   order belongs to one customer (one-to-many, unenforced in raw orders).
-- E1.5 customers-events: one customer generates many website events
--   (visit, add_to_cart, checkout, purchase); each event belongs to one customer.
-- E1.6 Grain: campaigns = one row per campaign; customers = one per customer;
--   ad_spend = one per campaign per day; events = one per event;
--   orders = one per order (raw extract contains duplicate copies).
-- E1.7 ERD (crow's-foot in text; || = one, |< = many):
--
--   campaigns ||---|< customers ||---|< orders
--       ||                ||
--       |<                |<
--    ad_spend           events
--
--   campaigns(PK campaign_id) 1 --- N customers(FK acquired_campaign_id)
--   campaigns(PK campaign_id) 1 --- N ad_spend(FK campaign_id)
--   customers(PK customer_id) 1 --- N events(FK customer_id)
--   customers(PK customer_id) 1 --- N orders(customer_id, logical FK)
-- E1.8 All four relationships above are one-to-many. The clearest example
--   is customers -> orders: one customer, many orders.
-- E1.9 Many-to-many example: one campaign can target many products and one
--   product can appear in many campaigns. A junction table resolves it:
CREATE SCHEMA IF NOT EXISTS test_env;   -- sandbox schema so the original tables are untouched
DROP TABLE IF EXISTS test_env.campaign_products_demo, test_env.products_demo, test_env.orders_curated;
CREATE TABLE test_env.products_demo (product_id INT PRIMARY KEY, product_name VARCHAR(50));
CREATE TABLE test_env.campaign_products_demo (
  campaign_id INT REFERENCES campaigns(campaign_id),
  product_id  INT REFERENCES test_env.products_demo(product_id),
  PRIMARY KEY (campaign_id, product_id)     -- one row per campaign-product pair
);
-- Each row links one campaign to one product, which turns M:N into two 1:N relationships.

-- E2. Constraints and data types
-- E2.1 Data type of every column:
SELECT table_name, column_name, data_type,
       character_maximum_length, numeric_precision, numeric_scale, is_nullable
FROM information_schema.columns
WHERE table_schema = 'mkt_assessment'
  AND table_name IN ('campaigns','customers','ad_spend','events','orders')
ORDER BY table_name, ordinal_position;
-- E2.2 customer_id is an INT because it is a surrogate key: compact (4 bytes),
--   fast to index and join, compares exactly, and can't contain spelling
--   variants the way text keys can. (customer_code is the readable label.)
-- E2.3 NUMERIC stores exact decimals. FLOAT is binary floating point, where
--   0.1 + 0.2 <> 0.3, so summing thousands of rupee amounts drifts by
--   paise. Financial totals must reconcile exactly, so use NUMERIC(12,2).
SELECT 0.1::float8 + 0.2::float8 = 0.3::float8 AS float_equal,     -- false
       0.1::numeric + 0.2::numeric = 0.3::numeric AS numeric_equal; -- true
-- E2.4 Should be NOT NULL: every PK; customers.signup_date, acquired_campaign_id;
--   ad_spend.campaign_id, spend_date, spend_inr; events.customer_id,
--   event_type, event_ts; orders.order_id, customer_id, order_date,
--   quantity, unit_price_inr, order_status; campaigns.campaign_name, channel.
--   (city, gender, age can be legitimately unknown.)
-- E2.5 order_id is not a PK in raw orders because it is a landing table:
--   it must accept the source extract exactly as delivered, including the
--   72 duplicate rows found in Assignment 01. A PK would reject the load and
--   hide the data-quality problem. Uniqueness is enforced later in clean_orders.
-- E2.6 Adding PK and FK to a suitable new table (new table in a sandbox schema test_env):
CREATE TABLE test_env.orders_curated AS SELECT * FROM clean_orders;
ALTER TABLE test_env.orders_curated ADD CONSTRAINT pk_orders_curated PRIMARY KEY (order_id);
ALTER TABLE test_env.orders_curated ADD CONSTRAINT fk_orders_curated_customer
  FOREIGN KEY (customer_id) REFERENCES customers(customer_id);
-- (Both succeed because clean_orders is deduplicated and orphan-free.)
-- E2.7 PRIMARY KEY = unique + not null; identifies each row (one per table).
--   FOREIGN KEY = value must exist in the referenced parent key.
--   UNIQUE = no duplicates, but NULLs allowed; many per table.
--   NOT NULL = a value is mandatory; says nothing about duplicates.

-- E3. Filtering and retrieval
-- E3.1
SELECT * FROM customers WHERE city IN ('Bengaluru', 'Chennai', 'Hyderabad');
-- E3.2 (BETWEEN is inclusive of both dates)
SELECT * FROM clean_orders WHERE order_date BETWEEN DATE '2025-08-01' AND DATE '2025-09-30';
-- E3.3
SELECT * FROM customers WHERE customer_code LIKE 'CUST00%';
-- E3.4 (budget_inr is in rupees, Rs 5,00,000 = 500000)
SELECT * FROM campaigns
WHERE budget_inr > 500000 AND channel IN ('Google Ads', 'Meta Ads');
-- E3.5
SELECT * FROM clean_orders WHERE order_status = 'Delivered' AND net_revenue_inr > 2000;
-- E3.6
SELECT order_id, customer_id, order_date, product_category, net_revenue_inr
FROM clean_orders WHERE order_status = 'Delivered'
ORDER BY net_revenue_inr DESC, order_id
LIMIT 5;
-- Note: many orders tie at Rs 6,396.00, so order_id is the tie-breaker.
-- E3.7
SELECT DISTINCT product_category FROM clean_orders ORDER BY 1;
-- E3.8 Reasonable business age range assumed: 18 to 80.
--   Result: 120 customers, all with a missing city; ages range 18-55, so none are out of range.
SELECT customer_id, customer_code, city, age
FROM customers
WHERE city IS NULL OR TRIM(city) = '' OR age IS NULL OR age NOT BETWEEN 18 AND 80;

-- E4. GROUP BY and HAVING
-- E4.1 (all statuses, so both order count and total net revenue are shown;
--       delivered revenue shown separately for context)
SELECT product_category,
       COUNT(*)                                                      AS total_orders,
       ROUND(SUM(net_revenue_inr), 2)                                AS total_net_revenue,
       ROUND(SUM(net_revenue_inr) FILTER (WHERE order_status = 'Delivered'), 2) AS delivered_revenue
FROM clean_orders GROUP BY product_category ORDER BY total_net_revenue DESC;
-- E4.2
SELECT product_category, COUNT(*) AS delivered_orders
FROM clean_orders WHERE order_status = 'Delivered'
GROUP BY product_category HAVING COUNT(*) > 100;
-- E4.3
SELECT ca.channel, ROUND(SUM(a.spend_inr), 2) AS total_spend
FROM ad_spend a JOIN campaigns ca ON ca.campaign_id = a.campaign_id
GROUP BY ca.channel HAVING SUM(a.spend_inr) > 500000
ORDER BY total_spend DESC;
-- E4.4
SELECT cu.city, ROUND(AVG(co.net_revenue_inr), 2) AS aov
FROM clean_orders co JOIN customers cu ON cu.customer_id = co.customer_id
WHERE co.order_status = 'Delivered' AND cu.city IS NOT NULL
GROUP BY cu.city HAVING AVG(co.net_revenue_inr) > 1000
ORDER BY aov DESC;
-- E4.5 WHERE filters individual rows BEFORE grouping; HAVING filters groups
--   AFTER aggregation. Example: WHERE order_status = 'Delivered' removes
--   non-delivered rows first; HAVING COUNT(*) > 100 then drops categories
--   whose delivered count is 100 or less (query E4.2 uses both).

-- E5. Logical query execution
-- E5.1 Logical order: FROM (and JOINs) -> WHERE -> GROUP BY -> HAVING ->
--   SELECT (expressions, aliases, window functions) -> DISTINCT -> ORDER BY -> LIMIT.
-- E5.2 WHERE is evaluated before SELECT, so a SELECT alias does not exist
--   yet when WHERE runs. Repeat the expression or wrap it in a subquery/CTE:
SELECT * FROM (
  SELECT order_id, quantity * unit_price_inr AS gross_value FROM clean_orders
) t WHERE gross_value > 5000;
-- (ORDER BY runs after SELECT, so ORDER BY gross_value would work.)
-- E5.3
SELECT product_category, ROUND(SUM(net_revenue_inr), 2) AS revenue
FROM clean_orders WHERE order_status = 'Delivered'
GROUP BY product_category HAVING SUM(net_revenue_inr) > 2500000;
-- E5.4 DISTINCT removes duplicate output rows only. GROUP BY forms groups
--   so you can also compute aggregates per group. With no aggregates they
--   return the same rows:
SELECT DISTINCT product_category FROM clean_orders;                     -- unique list
SELECT product_category, COUNT(*) FROM clean_orders GROUP BY 1;         -- list + counts

-- =====================================================================
-- SECTION F. ADVANCED QUERYING AND SQL FUNCTIONS
-- =====================================================================

-- F1. Subqueries
-- F1.1
SELECT customer_id, age FROM customers
WHERE age > (SELECT AVG(age) FROM customers);
-- F1.2
SELECT order_id, net_revenue_inr FROM clean_orders
WHERE net_revenue_inr > (SELECT AVG(net_revenue_inr) FROM clean_orders
                         WHERE order_status = 'Delivered');
-- F1.3
SELECT ca.campaign_name, s.spend
FROM (SELECT campaign_id, SUM(spend_inr) AS spend FROM ad_spend GROUP BY campaign_id) s
JOIN campaigns ca ON ca.campaign_id = s.campaign_id
WHERE s.spend > (SELECT AVG(spend) FROM (SELECT SUM(spend_inr) AS spend
                                          FROM ad_spend GROUP BY campaign_id) x)
ORDER BY s.spend DESC;
-- F1.4 NOT IN is safe here because clean_orders.customer_id has no NULLs
SELECT customer_id, customer_code FROM customers
WHERE customer_id NOT IN (SELECT customer_id FROM clean_orders
                          WHERE order_status = 'Delivered');
-- F1.5
SELECT product_category, revenue FROM (
  SELECT product_category, SUM(net_revenue_inr) AS revenue
  FROM clean_orders WHERE order_status = 'Delivered' GROUP BY product_category
) c
WHERE revenue > (SELECT AVG(revenue) FROM (
                   SELECT SUM(net_revenue_inr) AS revenue FROM clean_orders
                   WHERE order_status = 'Delivered' GROUP BY product_category) a);

-- F2. Correlated subqueries
-- F2.1 Customer revenue vs the average customer revenue in the same city
WITH cust_rev AS (
  SELECT cu.customer_id, cu.city, SUM(co.net_revenue_inr) AS revenue
  FROM clean_orders co JOIN customers cu ON cu.customer_id = co.customer_id
  WHERE co.order_status = 'Delivered' GROUP BY cu.customer_id, cu.city
)
SELECT r.customer_id, r.city, r.revenue
FROM cust_rev r
WHERE r.revenue > (SELECT AVG(r2.revenue) FROM cust_rev r2
                   WHERE r2.city IS NOT DISTINCT FROM r.city);   -- correlated on city
-- F2.2
SELECT DISTINCT o.customer_id
FROM clean_orders o
WHERE o.net_revenue_inr > (SELECT AVG(o2.net_revenue_inr) FROM clean_orders o2
                           WHERE o2.customer_id = o.customer_id);
-- F2.3
SELECT o.customer_id, o.order_id, o.net_revenue_inr
FROM clean_orders o
WHERE o.order_status = 'Delivered'
  AND o.net_revenue_inr = (SELECT MAX(o2.net_revenue_inr) FROM clean_orders o2
                           WHERE o2.customer_id = o.customer_id
                             AND o2.order_status = 'Delivered')
ORDER BY o.customer_id;
-- F2.4 A non-correlated subquery runs once on its own (e.g. F1.1 overall
--   average age). A correlated subquery references the outer row
--   (o2.customer_id = o.customer_id) so it is conceptually re-evaluated per
--   outer row; it answers "compared with its own group" questions.

-- F3. CTEs
-- F3.1-F3.3 Segment thresholds: High >= Rs 5,000, Medium Rs 2,000-4,999.99, Low < Rs 2,000
WITH cust_rev AS (                                   -- F3.1
  SELECT customer_id, SUM(net_revenue_inr) AS revenue
  FROM clean_orders WHERE order_status = 'Delivered' GROUP BY customer_id
),
segmented AS (                                       -- F3.2
  SELECT customer_id, revenue,
         CASE WHEN revenue >= 5000 THEN 'High Value'
              WHEN revenue >= 2000 THEN 'Medium Value'
              ELSE 'Low Value' END AS segment
  FROM cust_rev
)
SELECT segment,                                      -- F3.3
       COUNT(*)                                                    AS customers,
       ROUND(SUM(revenue), 2)                                      AS revenue,
       ROUND(SUM(revenue) * 100.0 / SUM(SUM(revenue)) OVER (), 2)  AS revenue_share_pct
FROM segmented GROUP BY segment ORDER BY revenue DESC;
-- F3.4 Multi-step CTE: acquisition, spend and revenue each pre-aggregated
WITH acq AS (
  SELECT ca.channel, COUNT(*) AS customers_acquired
  FROM customers cu JOIN campaigns ca ON ca.campaign_id = cu.acquired_campaign_id
  GROUP BY ca.channel),
spend AS (
  SELECT ca.channel, SUM(a.spend_inr) AS ad_spend
  FROM ad_spend a JOIN campaigns ca ON ca.campaign_id = a.campaign_id
  GROUP BY ca.channel),
rev AS (
  SELECT ca.channel, SUM(co.net_revenue_inr) AS delivered_revenue
  FROM clean_orders co JOIN customers cu ON cu.customer_id = co.customer_id
  JOIN campaigns ca ON ca.campaign_id = cu.acquired_campaign_id
  WHERE co.order_status = 'Delivered' GROUP BY ca.channel)
SELECT acq.channel, acq.customers_acquired, ROUND(spend.ad_spend, 2) AS ad_spend,
       ROUND(rev.delivered_revenue, 2) AS delivered_revenue
FROM acq JOIN spend USING (channel) JOIN rev USING (channel)
ORDER BY delivered_revenue DESC;
-- F3.5 CTEs name each step, read top-to-bottom like a recipe, can be
--   tested one at a time, and can be referenced more than once, instead of
--   nesting subqueries inside subqueries.

-- F4. Set operations
-- F4.1 UNION removes duplicates
SELECT customer_id FROM orders UNION SELECT customer_id FROM events;
-- F4.2 UNION ALL keeps every row
SELECT customer_id FROM orders UNION ALL SELECT customer_id FROM events;
-- F4.3
SELECT customer_id FROM orders INTERSECT SELECT customer_id FROM events;
-- F4.4
SELECT customer_id FROM customers EXCEPT SELECT customer_id FROM orders;
-- Counts for comparison:
SELECT (SELECT COUNT(*) FROM (SELECT customer_id FROM orders UNION SELECT customer_id FROM events) u)      AS union_rows,
       (SELECT COUNT(*) FROM (SELECT customer_id FROM orders UNION ALL SELECT customer_id FROM events) ua) AS union_all_rows,
       (SELECT COUNT(*) FROM (SELECT customer_id FROM orders INTERSECT SELECT customer_id FROM events) i)  AS intersect_rows,
       (SELECT COUNT(*) FROM (SELECT customer_id FROM customers EXCEPT SELECT customer_id FROM orders) e)  AS except_rows;
-- UNION sorts/hashes to remove duplicate rows (slower, distinct result);
-- UNION ALL simply appends (faster, keeps duplicates). Use UNION ALL when
-- duplicates are impossible or meaningful.

-- F5. Joins and missing records
-- F5.1 Two separately prepared lists: customers with a Delivered order vs
--      customers with a purchase event.
WITH buyers_orders AS (SELECT DISTINCT customer_id FROM clean_orders WHERE order_status = 'Delivered'),
     buyers_events AS (SELECT DISTINCT customer_id FROM events WHERE event_type = 'purchase')
SELECT CASE WHEN o.customer_id IS NULL THEN 'only in purchase events'
            WHEN e.customer_id IS NULL THEN 'only in delivered orders'
            ELSE 'in both' END AS comparison,
       COUNT(*) AS customers
FROM buyers_orders o FULL OUTER JOIN buyers_events e ON e.customer_id = o.customer_id
GROUP BY 1 ORDER BY 1;
-- F5.2
SELECT cu.customer_id, cu.customer_code
FROM customers cu LEFT JOIN clean_orders co ON co.customer_id = cu.customer_id
WHERE co.order_id IS NULL;
-- F5.3 Anti-join (NOT EXISTS)
SELECT ca.campaign_id, ca.campaign_name, ca.channel
FROM campaigns ca
WHERE NOT EXISTS (SELECT 1 FROM ad_spend a WHERE a.campaign_id = ca.campaign_id);
-- Result: no rows - every campaign has ad_spend rows (Organic Search rows have spend 0).
SELECT ca.campaign_name FROM campaigns ca
WHERE NOT EXISTS (SELECT 1 FROM ad_spend a WHERE a.campaign_id = ca.campaign_id AND a.spend_inr > 0);
-- Variant: campaigns with no PAID spend = the two Organic Search campaigns.
-- F5.4 Inflation demo: joining orders to ad_spend on campaign_id repeats
--   every order once per campaign-day, multiplying revenue.
SELECT ROUND(SUM(co.net_revenue_inr), 2) AS inflated_revenue
FROM clean_orders co
JOIN customers cu ON cu.customer_id = co.customer_id
JOIN ad_spend a   ON a.campaign_id  = cu.acquired_campaign_id   -- many rows per campaign
WHERE co.order_status = 'Delivered';
-- Result: Rs 98,27,95,785 - about 94x the true figure, because each order
-- repeats once per campaign-day of spend.
-- vs the correct Delivered revenue (aggregate before joining):
SELECT ROUND(SUM(net_revenue_inr), 2) AS correct_revenue
FROM clean_orders WHERE order_status = 'Delivered';
-- F5.5 INNER JOIN keeps only matching rows on both sides (customers with
--   orders). LEFT JOIN keeps every left row, with NULLs where there is no
--   match (all customers; those without orders get NULL order columns).
--   FULL OUTER JOIN keeps unmatched rows from both sides (F5.1).
SELECT 'inner' AS join_type, COUNT(DISTINCT cu.customer_id) FROM customers cu JOIN clean_orders co ON co.customer_id = cu.customer_id
UNION ALL
SELECT 'left',  COUNT(DISTINCT cu.customer_id) FROM customers cu LEFT JOIN clean_orders co ON co.customer_id = cu.customer_id
UNION ALL
SELECT 'full outer (customers vs raw orders)', COUNT(*) FROM
  (SELECT DISTINCT customer_id FROM customers) a FULL OUTER JOIN (SELECT DISTINCT customer_id FROM orders) b USING (customer_id);

-- F6. Functions and conditional calculations
-- F6.1
SELECT customer_id, age,
       CASE WHEN age < 25 THEN '18-24' WHEN age < 35 THEN '25-34'
            WHEN age < 45 THEN '35-44' WHEN age < 55 THEN '45-54'
            WHEN age IS NULL THEN 'Unknown' ELSE '55+' END AS age_band
FROM customers;
-- F6.2
SELECT ca.campaign_name, SUM(a.spend_inr) AS spend,
       CASE WHEN SUM(a.spend_inr) = 0 THEN 'No paid spend'
            WHEN SUM(a.spend_inr) < 1000000 THEN 'Low spend'
            WHEN SUM(a.spend_inr) < 2000000 THEN 'Medium spend'
            ELSE 'High spend' END AS spend_class
FROM campaigns ca JOIN ad_spend a ON a.campaign_id = ca.campaign_id
GROUP BY ca.campaign_name ORDER BY spend DESC;
-- F6.3
SELECT customer_id, COALESCE(NULLIF(TRIM(city), ''), 'Unknown') AS city FROM customers;
-- F6.4
SELECT campaign_id, ROUND(SUM(spend_inr) / NULLIF(SUM(clicks), 0), 2) AS cpc
FROM ad_spend GROUP BY campaign_id;
-- F6.5
SELECT DISTINCT product_category AS raw_value, UPPER(TRIM(product_category)) AS upper_clean,
       INITCAP(TRIM(product_category)) AS initcap_clean
FROM orders;
-- F6.6
SELECT CONCAT(customer_code, ' | ', COALESCE(city, 'Unknown'), ' | ', gender, ' | ', age) AS customer_details
FROM customers LIMIT 10;
-- F6.7 digits after the 'CUST' prefix
SELECT customer_code, SUBSTRING(customer_code FROM 5) AS code_number FROM customers LIMIT 10;
-- F6.8
SELECT order_id,
       CAST(quantity * unit_price_inr * (1 - discount_pct / 100.0) AS NUMERIC(12,2)) AS computed_revenue
FROM clean_orders LIMIT 10;
-- F6.9 Pivot: Delivered revenue by category (rows) x month (columns)
SELECT product_category,
       ROUND(SUM(net_revenue_inr) FILTER (WHERE DATE_TRUNC('month', order_date) = '2025-07-01'), 2) AS jul_2025,
       ROUND(SUM(net_revenue_inr) FILTER (WHERE DATE_TRUNC('month', order_date) = '2025-08-01'), 2) AS aug_2025,
       ROUND(SUM(net_revenue_inr) FILTER (WHERE DATE_TRUNC('month', order_date) = '2025-09-01'), 2) AS sep_2025,
       ROUND(SUM(net_revenue_inr) FILTER (WHERE DATE_TRUNC('month', order_date) = '2025-10-01'), 2) AS oct_2025,
       ROUND(SUM(net_revenue_inr) FILTER (WHERE DATE_TRUNC('month', order_date) = '2025-11-01'), 2) AS nov_2025,
       ROUND(SUM(net_revenue_inr) FILTER (WHERE DATE_TRUNC('month', order_date) = '2025-12-01'), 2) AS dec_2025,
       ROUND(SUM(net_revenue_inr) FILTER (WHERE order_date >= '2026-01-01'), 2)                   AS y2026_jan_mar
FROM clean_orders WHERE order_status = 'Delivered'
GROUP BY product_category ORDER BY product_category;

-- =====================================================================
-- SECTION G. WINDOW FUNCTIONS AND BUSINESS ANALYSIS
-- =====================================================================

-- Reusable revenue base (Delivered revenue with channel and campaign)
CREATE OR REPLACE TEMP VIEW delivered AS
SELECT co.*, cu.acquired_campaign_id AS campaign_id, ca.campaign_name, ca.channel
FROM clean_orders co
JOIN customers cu ON cu.customer_id = co.customer_id
JOIN campaigns ca ON ca.campaign_id = cu.acquired_campaign_id
WHERE co.order_status = 'Delivered';

-- G1. Ranking
-- G1.1
SELECT campaign_name, ROUND(SUM(net_revenue_inr), 2) AS revenue,
       RANK() OVER (ORDER BY SUM(net_revenue_inr) DESC) AS revenue_rank
FROM delivered GROUP BY campaign_name;
-- G1.2
SELECT ca.campaign_name, ROUND(SUM(a.spend_inr), 2) AS spend,
       DENSE_RANK() OVER (ORDER BY SUM(a.spend_inr) DESC) AS spend_dense_rank
FROM ad_spend a JOIN campaigns ca ON ca.campaign_id = a.campaign_id
GROUP BY ca.campaign_name;
-- G1.3
SELECT channel, customer_id, ROUND(SUM(net_revenue_inr), 2) AS revenue,
       ROW_NUMBER() OVER (PARTITION BY channel ORDER BY SUM(net_revenue_inr) DESC, customer_id) AS rn
FROM delivered GROUP BY channel, customer_id;
-- G1.4 Ties: Organic Search campaigns both have spend 0 -> identical values.
SELECT ca.campaign_name, SUM(a.spend_inr) AS spend,
       ROW_NUMBER() OVER (ORDER BY SUM(a.spend_inr)) AS row_number,
       RANK()       OVER (ORDER BY SUM(a.spend_inr)) AS rank,
       DENSE_RANK() OVER (ORDER BY SUM(a.spend_inr)) AS dense_rank
FROM ad_spend a JOIN campaigns ca ON ca.campaign_id = a.campaign_id
GROUP BY ca.campaign_name ORDER BY spend LIMIT 4;
-- ROW_NUMBER: 1,2,3 (ties broken arbitrarily). RANK: 1,1,3 (gap after tie).
-- DENSE_RANK: 1,1,2 (no gap).
-- G1.5 Top 3 customers per channel (ROW_NUMBER: exactly 3 even with ties)
SELECT * FROM (
  SELECT channel, customer_id, ROUND(SUM(net_revenue_inr), 2) AS revenue,
         ROW_NUMBER() OVER (PARTITION BY channel ORDER BY SUM(net_revenue_inr) DESC, customer_id) AS rn
  FROM delivered GROUP BY channel, customer_id
) t WHERE rn <= 3 ORDER BY channel, rn;
-- Note: the top customers tie in groups of 6 (the dataset was expanded with
-- 6 copies of each customer), so ROW_NUMBER picks 3 of 6 equal customers by
-- lowest customer_id. RANK would return all 6.

-- G2. LEAD and LAG
-- G2.1 & G2.2
WITH m AS (
  SELECT DATE_TRUNC('month', order_date)::date AS month, SUM(net_revenue_inr) AS revenue
  FROM delivered GROUP BY 1)
SELECT month, ROUND(revenue, 2) AS revenue,
       ROUND(revenue - LAG(revenue) OVER (ORDER BY month), 2)                      AS mom_change,
       ROUND((revenue - LAG(revenue) OVER (ORDER BY month)) * 100.0
             / NULLIF(LAG(revenue) OVER (ORDER BY month), 0), 1)                    AS mom_pct,
       ROUND(LEAD(revenue) OVER (ORDER BY month), 2)                               AS next_month_revenue
FROM m ORDER BY month;
-- G2.3
SELECT customer_id, order_id, order_date, net_revenue_inr, prev_value
FROM (SELECT customer_id, order_id, order_date, net_revenue_inr,
             LAG(net_revenue_inr) OVER (PARTITION BY customer_id ORDER BY order_date, order_id) AS prev_value
      FROM delivered) t
WHERE net_revenue_inr > prev_value;
-- G2.4 (all statuses: time between any two consecutive orders)
SELECT customer_id, order_id, order_date,
       order_date - LAG(order_date) OVER (PARTITION BY customer_id ORDER BY order_date, order_id) AS days_since_prev_order
FROM clean_orders ORDER BY customer_id, order_date;
-- G2.5 PARTITION BY restarts the calculation for each group (each customer),
--   so LAG never reaches into another customer's orders. ORDER BY defines
--   which row is "previous"/"next"; without it LAG/LEAD are meaningless.

-- G3. Running totals and moving averages
-- G3.1 & G3.3
WITH m AS (
  SELECT DATE_TRUNC('month', order_date)::date AS month, SUM(net_revenue_inr) AS revenue
  FROM delivered GROUP BY 1)
SELECT month, ROUND(revenue, 2) AS revenue,
       ROUND(SUM(revenue) OVER (ORDER BY month ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW), 2) AS cumulative_revenue,
       ROUND(AVG(revenue) OVER (ORDER BY month ROWS BETWEEN 2 PRECEDING AND CURRENT ROW), 2)         AS moving_avg_3m
FROM m ORDER BY month;
-- Frame note: ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW sums from the
-- first month up to this one (running total). ROWS BETWEEN 2 PRECEDING AND
-- CURRENT ROW averages at most 3 rows; the first two months average fewer rows.
-- G3.2 Cumulative spend by channel over time (daily)
SELECT ca.channel, a.spend_date,
       ROUND(SUM(SUM(a.spend_inr)) OVER (PARTITION BY ca.channel ORDER BY a.spend_date
                                          ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW), 2) AS cumulative_spend
FROM ad_spend a JOIN campaigns ca ON ca.campaign_id = a.campaign_id
GROUP BY ca.channel, a.spend_date ORDER BY ca.channel, a.spend_date;
-- G3.4 Cumulative contribution by product category (largest first)
SELECT product_category, ROUND(SUM(net_revenue_inr), 2) AS revenue,
       ROUND(SUM(SUM(net_revenue_inr)) OVER (ORDER BY SUM(net_revenue_inr) DESC
             ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) * 100.0
             / SUM(SUM(net_revenue_inr)) OVER (), 2) AS cumulative_pct
FROM delivered GROUP BY product_category ORDER BY revenue DESC;
-- G3.5 GROUP BY collapses rows into one row per group. A window aggregate
--   keeps every row and adds the aggregate alongside it (e.g. each order
--   next to its customer's total), so detail and summary appear together.

-- G4. Latest / first record
-- G4.1
SELECT * FROM (
  SELECT e.*, ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY event_ts DESC, event_id DESC) AS rn
  FROM events e) t WHERE rn = 1;
-- G4.2
SELECT * FROM (
  SELECT e.*, ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY event_ts, event_id) AS rn
  FROM events e) t WHERE rn = 1;
-- G4.3
SELECT * FROM (
  SELECT d.customer_id, d.order_id, d.order_date, d.net_revenue_inr,
         ROW_NUMBER() OVER (PARTITION BY customer_id ORDER BY order_date DESC, order_id DESC) AS rn
  FROM delivered d) t WHERE rn = 1;
-- G4.4 ROW_NUMBER numbers each customer's rows newest-first; keeping rn = 1
--   gives exactly one latest row per customer. A tie-breaker (event_id /
--   order_id) makes the choice deterministic when timestamps are equal.

-- G5. Pareto analysis of campaigns
WITH c AS (                                             -- G5.1
  SELECT campaign_name, SUM(net_revenue_inr) AS revenue FROM delivered GROUP BY campaign_name),
r AS (
  SELECT campaign_name, revenue,
         RANK() OVER (ORDER BY revenue DESC) AS revenue_rank,                            -- G5.2
         SUM(revenue) OVER (ORDER BY revenue DESC
                            ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS cum_revenue, -- G5.3
         SUM(revenue) OVER () AS total_revenue
  FROM c)
SELECT revenue_rank, campaign_name, ROUND(revenue, 2) AS revenue, ROUND(cum_revenue, 2) AS cum_revenue,
       ROUND(cum_revenue * 100.0 / total_revenue, 2) AS cum_pct,                         -- G5.4
       CASE WHEN cum_revenue - revenue < 0.8 * total_revenue THEN 'Top 80%' ELSE 'Tail' END AS pareto_group  -- G5.5
FROM r ORDER BY revenue_rank;
-- G5.5 rule: a campaign is in the top-80% group if the revenue BEFORE it was
--   still under 80%, i.e. it is needed to reach the 80% line.
-- G5.6 Pareto shows how concentrated revenue is. If few campaigns drive
--   most revenue, protect and scale them first and review the tail; here the
--   curve is flat: 11 of 14 campaigns are needed to reach 80% (the top
--   campaign gives only 9.6%), so revenue is NOT concentrated. Budget
--   decisions should rest on ROAS (G6.5), not on revenue share alone.

-- G6. Segment and period analysis
-- G6.1 Monthly revenue by category (long format; see F6.9 for pivot)
WITH mc AS (
  SELECT DATE_TRUNC('month', order_date)::date AS month, product_category,
         SUM(net_revenue_inr) AS revenue
  FROM delivered GROUP BY 1, 2)
SELECT month, product_category, ROUND(revenue, 2) AS revenue,
       ROUND(revenue * 100.0 / SUM(revenue) OVER (PARTITION BY month), 1) AS share_of_month_pct
FROM mc ORDER BY month, product_category;
-- G6.2
SELECT channel, ROUND(SUM(net_revenue_inr), 2) AS revenue,
       ROUND(SUM(net_revenue_inr) * 100.0 / SUM(SUM(net_revenue_inr)) OVER (), 2) AS pct_of_total
FROM delivered GROUP BY channel ORDER BY revenue DESC;
-- G6.3 Unusual frequency: more than 2 standard deviations above channel mean
WITH f AS (
  SELECT ca.channel, cu.customer_id, COUNT(co.order_id) AS orders
  FROM customers cu
  JOIN campaigns ca ON ca.campaign_id = cu.acquired_campaign_id
  JOIN clean_orders co ON co.customer_id = cu.customer_id
  GROUP BY ca.channel, cu.customer_id),
s AS (
  SELECT f.*, AVG(orders) OVER (PARTITION BY channel) AS ch_avg,
         STDDEV_SAMP(orders) OVER (PARTITION BY channel) AS ch_sd
  FROM f)
SELECT channel, customer_id, orders, ROUND(ch_avg, 2) AS channel_avg
FROM s WHERE orders > ch_avg + 2 * ch_sd ORDER BY channel, orders DESC;
-- G6.4 CPC vs channel average (campaign CPC > 1.2 x channel average CPC)
WITH c AS (
  SELECT ca.channel, ca.campaign_name, SUM(a.spend_inr) / NULLIF(SUM(a.clicks), 0) AS cpc
  FROM ad_spend a JOIN campaigns ca ON ca.campaign_id = a.campaign_id
  GROUP BY ca.channel, ca.campaign_name)
SELECT channel, campaign_name, ROUND(cpc, 2) AS cpc,
       ROUND(AVG(cpc) OVER (PARTITION BY channel), 2) AS channel_avg_cpc,
       CASE WHEN cpc > 1.2 * AVG(cpc) OVER (PARTITION BY channel) THEN 'High CPC' ELSE 'Normal' END AS cpc_flag
FROM c ORDER BY channel, cpc DESC;
-- Result: no campaign exceeds 1.2x its channel average; CPC is very
-- consistent within each channel (e.g. Google Ads 14.37-14.43).
-- G6.5 High spend / low revenue flag: spend above campaign median AND ROAS < 0.5
WITH sp AS (SELECT campaign_id, SUM(spend_inr) AS spend FROM ad_spend GROUP BY campaign_id),
     rv AS (SELECT campaign_id, SUM(net_revenue_inr) AS revenue FROM delivered GROUP BY campaign_id),
     j  AS (SELECT ca.campaign_name, ca.channel, sp.spend, COALESCE(rv.revenue, 0) AS revenue
            FROM campaigns ca JOIN sp USING (campaign_id) LEFT JOIN rv USING (campaign_id))
SELECT campaign_name, channel, ROUND(spend, 2) AS spend, ROUND(revenue, 2) AS revenue,
       ROUND(revenue / NULLIF(spend, 0), 2) AS roas,
       CASE WHEN spend > (SELECT PERCENTILE_CONT(0.5) WITHIN GROUP (ORDER BY spend) FROM j)
             AND revenue / NULLIF(spend, 0) < 0.5 THEN 'FLAG: high spend, low revenue' ELSE '' END AS flag
FROM j ORDER BY roas NULLS LAST;
-- Result: 5 campaigns flagged - all Influencer and Meta Ads campaigns (ROAS 0.24-0.40).
-- G6.6 An anomaly is a data point that looks unusual statistically (e.g. a
--   high CPC). A proven business problem needs evidence of cause and impact:
--   the anomaly could be a tracking error, a deliberate brand campaign, or
--   seasonality. Anomalies are leads to investigate, not conclusions.

-- =====================================================================
-- SECTION H. VALIDATION, DEBUGGING AND PERFORMANCE
-- =====================================================================

-- H1. Query validation (expected result for each noted; all verified)
SELECT order_id, COUNT(*) FROM clean_orders GROUP BY order_id HAVING COUNT(*) > 1;  -- H1.1: 0 rows
SELECT COUNT(*) AS null_customer_ids FROM clean_orders WHERE customer_id IS NULL;     -- H1.2: 0
SELECT * FROM clean_orders WHERE net_revenue_inr < 0;                                 -- H1.3: 0 rows
SELECT * FROM clean_orders WHERE quantity < 0;                                        -- H1.4: 0 rows
SELECT * FROM clean_orders WHERE order_status = 'Delivered' AND net_revenue_inr IS NULL; -- H1.5: 0 rows
SELECT COUNT(*) AS missing_customers FROM clean_orders co                             -- H1.6: 0
WHERE NOT EXISTS (SELECT 1 FROM customers c WHERE c.customer_id = co.customer_id);
-- H1.7
SELECT (SELECT SUM(net_revenue_inr) FROM clean_orders) AS total_revenue,
       (SELECT SUM(r) FROM (SELECT SUM(net_revenue_inr) AS r FROM clean_orders GROUP BY customer_id) c) AS sum_of_customer_revenue,
       (SELECT SUM(net_revenue_inr) FROM clean_orders)
     - (SELECT SUM(r) FROM (SELECT SUM(net_revenue_inr) AS r FROM clean_orders GROUP BY customer_id) c) AS difference; -- 0
-- H1.8
SELECT (SELECT SUM(net_revenue_inr) FROM clean_orders WHERE order_status = 'Delivered') AS overall_delivered,
       (SELECT SUM(r) FROM (SELECT SUM(net_revenue_inr) AS r FROM delivered GROUP BY channel) c) AS sum_of_channels; -- equal

-- H2. Query debugging
-- Query 1. Error: aggregate in WHERE ("aggregate functions are not allowed
--   in WHERE"). WHERE runs before GROUP BY, so SUM() does not exist yet.
--   Fix: move the condition to HAVING.
SELECT product_category, SUM(net_revenue_inr) AS revenue
FROM clean_orders GROUP BY product_category
HAVING SUM(net_revenue_inr) > 10000;
-- Query 2. Error: "= NULL" is never true (NULL compared with anything is
--   NULL/unknown), so it returns 0 rows silently. Fix: IS NULL.
SELECT * FROM customers WHERE city IS NULL;
-- Query 3. Error: clicks and impressions are integers, so SUM/SUM is
--   integer division and truncates to 0 before * 100. Fix: force decimal,
--   and guard the denominator.
SELECT ROUND(SUM(clicks) * 100.0 / NULLIF(SUM(impressions), 0), 2) AS ctr FROM ad_spend;
-- Query 4. With PARTITION BY but no ORDER BY the frame is the whole
--   partition, so every row shows the customer's TOTAL, not a running total.
--   Fix: add ORDER BY (and an explicit frame).
SELECT customer_id, order_date,
       SUM(net_revenue_inr) OVER (PARTITION BY customer_id ORDER BY order_date, order_id
                                  ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW) AS running_revenue
FROM clean_orders;

-- H3. Execution plans and indexes (test environment = copies in temp tables)
CREATE TEMP TABLE t_orders AS SELECT * FROM clean_orders;
CREATE TEMP TABLE t_customers AS SELECT * FROM customers;
ANALYZE t_orders; ANALYZE t_customers;
-- H3.1
EXPLAIN
SELECT c.city, SUM(o.net_revenue_inr) FROM t_customers c JOIN t_orders o ON o.customer_id = c.customer_id
WHERE o.customer_id = 1459 GROUP BY c.city;
-- H3.2
EXPLAIN ANALYZE
SELECT c.city, SUM(o.net_revenue_inr) FROM t_customers c JOIN t_orders o ON o.customer_id = c.customer_id
WHERE o.customer_id = 1459 GROUP BY c.city;
-- H3.5 Index the foreign key / frequently filtered column
CREATE INDEX idx_t_orders_customer ON t_orders (customer_id);
CREATE INDEX idx_t_customers_id ON t_customers (customer_id);
ANALYZE t_orders; ANALYZE t_customers;
-- H3.6 Same query after indexing
EXPLAIN ANALYZE
SELECT c.city, SUM(o.net_revenue_inr) FROM t_customers c JOIN t_orders o ON o.customer_id = c.customer_id
WHERE o.customer_id = 1459 GROUP BY c.city;
-- H3.3 Main steps before the index: Seq Scan on t_orders (Filter on customer_id),
--   Seq Scan on t_customers, join (Nested Loop), then Aggregate on city.
--   After the index: Index Scan / Bitmap Index Scan on both tables replaces
--   the sequential scans. Measured: estimated cost 556.21 -> 16.68 and
--   execution time 0.915 ms -> 0.057 ms (customer 1459, 2 orders).
-- H3.4 A sequential scan reads every row of the table; an index scan uses
--   the B-tree to jump to matching rows. Index scans win for selective
--   filters; seq scans win when most of the table is needed.
-- H3.7 Every index takes disk space and must be updated on every
--   INSERT/UPDATE/DELETE, slowing writes. The planner also ignores
--   indexes on low-selectivity columns (e.g. gender), so they cost without benefit.

-- H4. AI-Assisted SQL Validation
-- >>> ANSH: this section must record YOUR OWN session with the approved
-- >>> GenAI assistant. Paste its real first draft below each "ORIGINAL AI
-- >>> DRAFT" line. Do not submit invented drafts.
--
-- Query A: G1.5 top three customers by revenue within each channel
-- ORIGINAL AI DRAFT: <paste here>
-- Review checklist: Delivered filter present? Window ORDER BY uses
--   SUM(net_revenue_inr), not the raw column? Rank filtered in an outer
--   query (window results cannot be filtered in WHERE/HAVING)? RANK vs
--   ROW_NUMBER on ties (customers tie in groups of 6 here)?
-- Sample test: three customers checked independently (Python/pandas on the
--   raw CSVs, applying the same cleaning rules) vs SQL output:
--   customer 2641 (Meta Ads):   3198.00 + 3996.00 + 5196.00 = 12390.00 | SQL 12390.00 OK
--   customer 1459 (Affiliate):  5756.40 + 4077.45 = 9833.85            | SQL 9833.85  OK
--   customer 742  (Google Ads): 1359.15 + 6396.00 = 7755.15            | SQL 7755.15  OK
-- CORRECTED QUERY: G1.5 above.
--
-- Query B: G2.3 order value increased vs previous Delivered order
-- ORIGINAL AI DRAFT: <paste here>
-- Review checklist: PARTITION BY customer_id present (otherwise LAG compares
--   with another customer's order)? ORDER BY order_date with order_id
--   tie-breaker? Filter applied in an outer query, not WHERE on the alias?
--   Delivered filter present?
-- Sample test (independent pandas check):
--   customer 2641: 3198.00 -> 3996.00 (up) -> 5196.00 (up) = 2 increases | SQL OK
--   customer 32: 349.00 -> 672.30 (up) -> 1438.20 (up) = 2 increases     | SQL OK
--   customer 742: 1359.15 -> 6396.00 = 1 increase                         | SQL OK
--   Whole dataset: pandas 1,038 increases = SQL 1,038.
-- CORRECTED QUERY: G2.3 above.
-- Errors found / corrections: <write what was wrong in YOUR AI draft>
