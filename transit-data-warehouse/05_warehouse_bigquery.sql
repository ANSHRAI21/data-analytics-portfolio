-- =====================================================================
-- Module 06 | 05 Warehouse fundamentals - BigQuery sandbox
-- Student: Ansh Devendra Rai
-- >>> TO RUN YOURSELF in the BigQuery sandbox (console.cloud.google.com/bigquery).
-- >>> Upload ONLY the approved cleaned extract fact_trip_extract.csv
-- >>> (synthetic, no personal data; produced by the export query at the end
-- >>> of this file). Take screenshots of each result + "Job information" (bytes processed).
-- Dataset assumed: transit_dw ; table: fact_trip_extract
-- =====================================================================

-- BQ1. Load (console): Create table > Upload > CSV > auto-detect schema >
--      Partition by: service_date (DAY)  -> table transit_dw.fact_trip_extract

-- BQ2. Three queries
-- Q1 monthly passengers and trips
SELECT DATE_TRUNC(service_date, MONTH) AS month, COUNT(*) AS trips, SUM(passenger_count) AS passengers
FROM `transit_dw.fact_trip_extract`
GROUP BY month ORDER BY month;

-- Q2 cancellation rate by route (SAFE_DIVIDE avoids divide-by-zero errors)
SELECT route_id,
       ROUND(100 * SAFE_DIVIDE(COUNTIF(trip_status = 'Cancelled'), COUNT(*)), 2) AS cancel_rate_pct
FROM `transit_dw.fact_trip_extract`
GROUP BY route_id ORDER BY cancel_rate_pct DESC;

-- Q3 partition-pruned, cost-aware query: only the needed columns, only March
SELECT route_id, AVG(arrival_delay_min) AS avg_delay_min
FROM `transit_dw.fact_trip_extract`
WHERE service_date BETWEEN '2025-03-01' AND '2025-03-31'   -- filter on the partition column -> pruning
GROUP BY route_id;
-- Compare "bytes processed" for Q3 with and without the WHERE clause; record both.

-- BQ3. Same query in PostgreSQL (run on dw.fact_trip) and BigQuery:
-- PostgreSQL version:
--   SELECT DATE_TRUNC('month', d.full_date)::date AS month, COUNT(*) AS trips, SUM(f.passenger_count) AS passengers
--   FROM dw.fact_trip f JOIN dw.dim_date d ON d.date_key = f.service_date_key
--   GROUP BY 1 ORDER BY 1;
-- Dialect differences encountered:
--  1. DATE_TRUNC argument order/quoting: PostgreSQL DATE_TRUNC('month', col) vs BigQuery DATE_TRUNC(col, MONTH).
--  2. Conditional counts: PostgreSQL COUNT(*) FILTER (WHERE ...) vs BigQuery COUNTIF(...).
--  3. Safe division / casting: PostgreSQL NULLIF(x,0) and x::numeric vs BigQuery SAFE_DIVIDE and SAFE_CAST.
--  4. Identifier quoting: PostgreSQL "double quotes" vs BigQuery `backticks` with project.dataset.table.
--  5. Date parsing: PostgreSQL TO_DATE(s,'YYYY-MM-DD') / s::date vs BigQuery PARSE_DATE('%Y-%m-%d', s) / SAFE.PARSE_DATE.

-- BQ4. Partitioning: a table partitioned by service_date stores each day separately;
-- a WHERE filter on service_date lets BigQuery scan only matching partitions (pruning),
-- which reduces bytes processed and therefore cost. Cost-aware habits: never SELECT *,
-- select only needed columns (BigQuery is columnar and bills by columns read),
-- filter on the partition column, preview with the table "Preview" tab instead of queries.

-- ---------------------------------------------------------------------
-- Export the approved extract from PostgreSQL (run in psql):
-- \copy (SELECT f.trip_id, d.full_date AS service_date, r.route_id, f.trip_status, f.passenger_count, f.distance_km, f.arrival_delay_min FROM dw.fact_trip f JOIN dw.dim_date d ON d.date_key=f.service_date_key JOIN dw.dim_route r USING (route_key)) TO 'fact_trip_extract.csv' CSV HEADER
