-- =====================================================================
-- Module 06 | 04 Fan-out tests, reconciliation, repeatable DQ checks
-- Student: Ansh Devendra Rai
-- Every check returns a status of PASS / FAIL so it can be re-run after each load.
-- =====================================================================

-- T1. Dimension keys are unique (a non-unique key would fan out the fact)
SELECT 'dim_route' AS dim, COUNT(*) AS rows, COUNT(DISTINCT route_id) AS distinct_keys,
       CASE WHEN COUNT(*) = COUNT(DISTINCT route_id) THEN 'PASS' ELSE 'FAIL' END AS status FROM dw.dim_route
UNION ALL SELECT 'dim_vehicle', COUNT(*), COUNT(DISTINCT vehicle_id), CASE WHEN COUNT(*) = COUNT(DISTINCT vehicle_id) THEN 'PASS' ELSE 'FAIL' END FROM dw.dim_vehicle
UNION ALL SELECT 'dim_driver',  COUNT(*), COUNT(DISTINCT driver_id),  CASE WHEN COUNT(*) = COUNT(DISTINCT driver_id) THEN 'PASS' ELSE 'FAIL' END FROM dw.dim_driver
UNION ALL SELECT 'dim_stop',    COUNT(*), COUNT(DISTINCT stop_id),    CASE WHEN COUNT(*) = COUNT(DISTINCT stop_id) THEN 'PASS' ELSE 'FAIL' END FROM dw.dim_stop
UNION ALL SELECT 'dim_date',    COUNT(*), COUNT(DISTINCT full_date),  CASE WHEN COUNT(*) = COUNT(DISTINCT full_date) THEN 'PASS' ELSE 'FAIL' END FROM dw.dim_date;

-- T2. Fan-out test: fact rows and passenger total before vs after joining ALL dimensions
WITH before AS (SELECT COUNT(*) AS n, SUM(passenger_count) AS pax FROM dw.fact_trip),
after AS (
  SELECT COUNT(*) AS n, SUM(f.passenger_count) AS pax
  FROM dw.fact_trip f
  JOIN dw.dim_date sd ON sd.date_key = f.service_date_key
  JOIN dw.dim_date dd ON dd.date_key = f.departure_date_key
  JOIN dw.dim_route r ON r.route_key = f.route_key
  JOIN dw.dim_vehicle v ON v.vehicle_key = f.vehicle_key
  JOIN dw.dim_driver d ON d.driver_key = f.driver_key
  JOIN dw.dim_origin_stop o ON o.origin_stop_key = f.origin_stop_key
  JOIN dw.dim_destination_stop ds ON ds.destination_stop_key = f.destination_stop_key)
SELECT before.n AS rows_before, after.n AS rows_after, before.pax AS pax_before, after.pax AS pax_after,
       CASE WHEN before.n = after.n AND before.pax = after.pax THEN 'PASS' ELSE 'FAIL' END AS status
FROM before, after;
-- Counter-example (what fan-out looks like): joining stops on area instead of stop_id
SELECT COUNT(*) AS rows_with_bad_join_key
FROM dw.fact_trip f JOIN dw.dim_stop s1 ON s1.stop_key = f.origin_stop_key
JOIN dw.dim_stop s2 ON s2.area = s1.area;

-- T3. Reconciliation raw -> clean -> fact (rows and passengers)
WITH raw AS (
  SELECT COUNT(*) AS n,
         SUM(CASE WHEN passenger_count ~ '^\d+$' THEN passenger_count::int END) AS pax_numeric_nonneg
  FROM stg.trips_raw),
dedup AS (SELECT COUNT(*) AS n, SUM(passenger_count_num) FILTER (WHERE passenger_count_num >= 0) AS pax
          FROM cln.trips_ranked WHERE rn = 1),
clean AS (SELECT COUNT(*) AS n, SUM(passenger_count) AS pax FROM cln.trips_clean),
fact AS (SELECT COUNT(*) AS n, SUM(passenger_count) AS pax FROM dw.fact_trip)
SELECT '1 raw rows' AS stage, raw.n AS rows, raw.pax_numeric_nonneg AS passengers FROM raw
UNION ALL SELECT '2 after de-duplication (-72 surplus copies)', dedup.n, dedup.pax FROM dedup
UNION ALL SELECT '3 clean (impossible >150% capacity counts nulled)', clean.n, clean.pax FROM clean
UNION ALL SELECT '4 fact (date/orphan-key rejects excluded)', fact.n, fact.pax FROM fact
ORDER BY stage;

-- Explain the passenger differences step by step
SELECT
  (SELECT SUM(passenger_count_num) FROM cln.trips_ranked WHERE rn > 1 AND passenger_count_num >= 0)      AS pax_in_duplicate_copies,
  (SELECT SUM(passenger_count_num) FROM cln.trips_typed WHERE f_passengers_impossible)                   AS pax_in_impossible_values_raw,
  (SELECT SUM(passenger_count) FROM cln.trips_clean WHERE reject_from_fact)                               AS pax_in_rejected_trips,
  (SELECT COUNT(*) FROM cln.trips_clean WHERE NOT reject_from_fact AND passenger_count IS NULL)           AS fact_rows_missing_pax_measure,
  (SELECT SUM(passenger_count) FROM dw.fact_trip WHERE trip_status = 'Cancelled')                         AS pax_reported_on_cancelled_trips;

-- T4. Repeatable checks (re-run after every load)
SELECT 'fact: duplicate trip_id' AS check_name, COUNT(*) - COUNT(DISTINCT trip_id) AS issues FROM dw.fact_trip
UNION ALL SELECT 'fact: missing route_key', COUNT(*) FILTER (WHERE route_key IS NULL) FROM dw.fact_trip
UNION ALL SELECT 'fact: orphan route_key', COUNT(*) FROM dw.fact_trip f LEFT JOIN dw.dim_route r USING (route_key) WHERE r.route_key IS NULL
UNION ALL SELECT 'fact: orphan vehicle_key', COUNT(*) FROM dw.fact_trip f LEFT JOIN dw.dim_vehicle v USING (vehicle_key) WHERE v.vehicle_key IS NULL
UNION ALL SELECT 'fact: orphan driver_key', COUNT(*) FROM dw.fact_trip f LEFT JOIN dw.dim_driver d USING (driver_key) WHERE d.driver_key IS NULL
UNION ALL SELECT 'fact: orphan origin stop', COUNT(*) FROM dw.fact_trip f LEFT JOIN dw.dim_stop s ON s.stop_key = f.origin_stop_key WHERE s.stop_key IS NULL
UNION ALL SELECT 'fact: orphan destination stop', COUNT(*) FROM dw.fact_trip f LEFT JOIN dw.dim_stop s ON s.stop_key = f.destination_stop_key WHERE s.stop_key IS NULL
UNION ALL SELECT 'fact: orphan service date', COUNT(*) FROM dw.fact_trip f LEFT JOIN dw.dim_date d ON d.date_key = f.service_date_key WHERE d.date_key IS NULL
UNION ALL SELECT 'raw: duplicate business keys', COUNT(*) - COUNT(DISTINCT trip_id) FROM stg.trips_raw
UNION ALL SELECT 'raw: orphan route keys', COUNT(*) FROM stg.trips_raw t LEFT JOIN stg.routes r USING (route_id) WHERE r.route_id IS NULL
UNION ALL SELECT 'raw: missing driver keys', COUNT(*) FROM stg.trips_raw WHERE driver_id IS NULL
UNION ALL SELECT 'reconcile: unique raw trips = clean rows',
       ABS((SELECT COUNT(DISTINCT trip_id) FROM stg.trips_raw) - (SELECT COUNT(*) FROM cln.trips_clean))
UNION ALL SELECT 'reconcile: clean = fact + rejected',
       ABS((SELECT COUNT(*) FROM cln.trips_clean) - (SELECT COUNT(*) FROM dw.fact_trip) - (SELECT COUNT(*) FROM cln.trips_clean WHERE reject_from_fact));
-- fact checks and reconcile checks should show 0; raw checks document known source issues.

-- T5. Analytical sample queries on the star
SELECT r.route_name, COUNT(*) AS trips, SUM(f.passenger_count) AS passengers,
       ROUND(AVG(f.arrival_delay_min), 1) AS avg_arrival_delay_min,
       ROUND(AVG(f.passenger_count::numeric / v.nominal_capacity) * 100, 1) AS avg_load_factor_pct   -- non-additive: averaged, never summed
FROM dw.fact_trip f JOIN dw.dim_route r USING (route_key) JOIN dw.dim_vehicle v USING (vehicle_key)
WHERE f.trip_status = 'Completed'
GROUP BY r.route_name ORDER BY passengers DESC;
-- Partition-pruning style query: date-filtered on the partition column
EXPLAIN SELECT SUM(passenger_count) FROM dw.fact_trip
WHERE service_date_key BETWEEN 20250301 AND 20250331;
