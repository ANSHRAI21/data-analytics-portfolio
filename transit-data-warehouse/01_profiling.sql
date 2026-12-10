-- =====================================================================
-- Module 06 | 01 Profiling and quality assessment (PostgreSQL)
-- Student: Ansh Devendra Rai
-- Source: stg.* (raw text copies of every sheet; never modified)
-- Results of each query are recorded in DQ_Log.xlsx and the summary note.
-- =====================================================================
SET search_path TO stg;

-- P0. Row and column counts of every sheet/table
SELECT 'trips_raw' AS tbl, COUNT(*) AS row_count FROM trips_raw
UNION ALL SELECT 'routes', COUNT(*) FROM routes
UNION ALL SELECT 'vehicles', COUNT(*) FROM vehicles
UNION ALL SELECT 'drivers', COUNT(*) FROM drivers
UNION ALL SELECT 'stops', COUNT(*) FROM stops
UNION ALL SELECT 'service_calendar', COUNT(*) FROM service_calendar;
SELECT table_name, COUNT(*) AS column_count, string_agg(column_name || ':' || data_type, ', ' ORDER BY ordinal_position) AS columns
FROM information_schema.columns WHERE table_schema = 'stg' GROUP BY table_name;
-- Data types after import: all TEXT by design (staging). Intended grain of
-- trips_raw = one row per scheduled trip (trip_id), but duplicates exist.

-- P1. Completeness: NULL/blank count and % for every trip field
SELECT f.field,
       COUNT(*) FILTER (WHERE f.val IS NULL OR TRIM(f.val) = '')                           AS null_or_blank,
       ROUND(100.0 * COUNT(*) FILTER (WHERE f.val IS NULL OR TRIM(f.val) = '') / COUNT(*), 2) AS pct
FROM trips_raw t
CROSS JOIN LATERAL (VALUES
  ('trip_id', t.trip_id), ('service_date', t.service_date), ('route_id', t.route_id),
  ('vehicle_id', t.vehicle_id), ('driver_id', t.driver_id), ('origin_stop_id', t.origin_stop_id),
  ('destination_stop_id', t.destination_stop_id), ('scheduled_departure', t.scheduled_departure),
  ('actual_departure', t.actual_departure), ('scheduled_arrival', t.scheduled_arrival),
  ('actual_arrival', t.actual_arrival), ('distance_km', t.distance_km),
  ('passenger_count', t.passenger_count), ('trip_status', t.trip_status)) AS f(field, val)
GROUP BY f.field ORDER BY null_or_blank DESC;

-- P2. Uniqueness of trip_id: duplicate groups, exact vs conflicting
WITH g AS (
  SELECT trip_id, COUNT(*) AS copies, COUNT(DISTINCT t.*) AS distinct_versions
  FROM trips_raw t GROUP BY trip_id HAVING COUNT(*) > 1)
SELECT CASE WHEN distinct_versions = 1 THEN 'exact duplicate' ELSE 'same key, conflicting values' END AS dup_type,
       COUNT(*) AS duplicate_groups, SUM(copies) AS rows_involved, SUM(copies) - COUNT(*) AS surplus_rows
FROM g GROUP BY 1;
-- Which columns conflict?
SELECT a.trip_id, a.trip_status AS status_a, b.trip_status AS status_b
FROM trips_raw a JOIN trips_raw b ON a.trip_id = b.trip_id AND a.ctid < b.ctid
WHERE ROW(a.*) IS DISTINCT FROM ROW(b.*);

-- P3. Validity
SELECT
  COUNT(*) FILTER (WHERE service_date IS NOT NULL AND service_date !~ '^\d{4}-\d{2}-\d{2}$')        AS bad_service_date_format,
  COUNT(*) FILTER (WHERE service_date IS NULL)                                                     AS missing_service_date,
  COUNT(*) FILTER (WHERE scheduled_departure !~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$')                AS bad_sched_dep,
  COUNT(*) FILTER (WHERE actual_departure IS NOT NULL AND actual_departure !~ '^\d{4}-\d{2}-\d{2} \d{2}:\d{2}$') AS bad_actual_dep,
  COUNT(*) FILTER (WHERE passenger_count !~ '^-?\d+$')                                             AS non_numeric_passengers,
  COUNT(*) FILTER (WHERE passenger_count ~ '^-\d+$')                                               AS negative_passengers,
  COUNT(*) FILTER (WHERE distance_km !~ '^-?\d+(\.\d+)?$')                                         AS non_numeric_distance,
  COUNT(*) FILTER (WHERE distance_km ~ '^-?\d+(\.\d+)?$' AND distance_km::numeric <= 0)            AS non_positive_distance,
  COUNT(*) FILTER (WHERE trip_status IS NULL OR trip_status NOT IN ('Completed','Cancelled','Short Turn','In Progress')) AS non_canonical_status,
  COUNT(*) FILTER (WHERE origin_stop_id = destination_stop_id)                                     AS origin_equals_destination
FROM trips_raw;
SELECT service_date, COUNT(*) FROM trips_raw WHERE service_date IS NULL OR service_date !~ '^\d{4}-\d{2}-\d{2}$' GROUP BY 1;
SELECT trip_status, COUNT(*) FROM trips_raw GROUP BY 1 ORDER BY 2 DESC;
-- impossible timestamps
SELECT COUNT(*) FILTER (WHERE scheduled_arrival::timestamp <= scheduled_departure::timestamp) AS sched_arrival_not_after_dep,
       COUNT(*) FILTER (WHERE actual_arrival::timestamp <= actual_departure::timestamp)       AS actual_arrival_not_after_dep,
       COUNT(*) FILTER (WHERE service_date ~ '^\d{4}-\d{2}-\d{2}$' AND LEFT(scheduled_departure, 10) <> service_date) AS dep_not_on_service_date
FROM trips_raw;

-- P4. Referential integrity: missing keys and orphan keys
SELECT 'route_id' AS fk, COUNT(*) FILTER (WHERE t.route_id IS NULL) AS missing,
       COUNT(*) FILTER (WHERE t.route_id IS NOT NULL AND r.route_id IS NULL) AS orphan,
       string_agg(DISTINCT CASE WHEN t.route_id IS NOT NULL AND r.route_id IS NULL THEN t.route_id END, ',') AS orphan_values
FROM trips_raw t LEFT JOIN routes r USING (route_id)
UNION ALL
SELECT 'vehicle_id', COUNT(*) FILTER (WHERE t.vehicle_id IS NULL), COUNT(*) FILTER (WHERE t.vehicle_id IS NOT NULL AND v.vehicle_id IS NULL),
       string_agg(DISTINCT CASE WHEN t.vehicle_id IS NOT NULL AND v.vehicle_id IS NULL THEN t.vehicle_id END, ',')
FROM trips_raw t LEFT JOIN vehicles v USING (vehicle_id)
UNION ALL
SELECT 'driver_id', COUNT(*) FILTER (WHERE t.driver_id IS NULL), COUNT(*) FILTER (WHERE t.driver_id IS NOT NULL AND d.driver_id IS NULL),
       string_agg(DISTINCT CASE WHEN t.driver_id IS NOT NULL AND d.driver_id IS NULL THEN t.driver_id END, ',')
FROM trips_raw t LEFT JOIN drivers d USING (driver_id)
UNION ALL
SELECT 'origin_stop_id', COUNT(*) FILTER (WHERE t.origin_stop_id IS NULL), COUNT(*) FILTER (WHERE t.origin_stop_id IS NOT NULL AND s.stop_id IS NULL),
       string_agg(DISTINCT CASE WHEN t.origin_stop_id IS NOT NULL AND s.stop_id IS NULL THEN t.origin_stop_id END, ',')
FROM trips_raw t LEFT JOIN stops s ON s.stop_id = t.origin_stop_id
UNION ALL
SELECT 'destination_stop_id', COUNT(*) FILTER (WHERE t.destination_stop_id IS NULL), COUNT(*) FILTER (WHERE t.destination_stop_id IS NOT NULL AND s.stop_id IS NULL),
       string_agg(DISTINCT CASE WHEN t.destination_stop_id IS NOT NULL AND s.stop_id IS NULL THEN t.destination_stop_id END, ',')
FROM trips_raw t LEFT JOIN stops s ON s.stop_id = t.destination_stop_id;

-- P5. Freshness
SELECT MIN(service_date) AS first_date, MAX(service_date) AS latest_date,
       (SELECT MAX(service_date) FROM service_calendar) AS calendar_end,
       CURRENT_DATE - MAX(service_date)::date AS days_since_latest
FROM trips_raw WHERE service_date ~ '^\d{4}-\d{2}-\d{2}$';
-- Comment: the latest trip is 2025-06-29, far older than today. That is NOT a
-- freshness failure: this is a historical H1-2025 extract whose README declares
-- 2025-01-01 to 2025-06-29. Freshness is judged against the expected load window
-- (and the service_calendar end), not against the current date.

-- P6. Outliers
-- (a) passengers above nominal vehicle capacity, banded by load factor
SELECT CASE WHEN t.passenger_count::int <= v.nominal_capacity::int THEN '0. within capacity'
            WHEN t.passenger_count::int <= 1.5 * v.nominal_capacity::int THEN '1. up to 150% (plausible event-day crush load)'
            ELSE '2. above 150% (physically implausible - error)' END AS load_band,
       COUNT(*) AS trips, MAX(t.passenger_count::int) AS max_passengers
FROM trips_raw t JOIN vehicles v USING (vehicle_id)
WHERE t.passenger_count ~ '^\d+$' GROUP BY 1 ORDER BY 1;
-- (b) delays
SELECT MAX(EXTRACT(EPOCH FROM actual_departure::timestamp - scheduled_departure::timestamp) / 60) AS max_departure_delay_min,
       MAX(EXTRACT(EPOCH FROM actual_arrival::timestamp - scheduled_arrival::timestamp) / 60)     AS max_arrival_delay_min,
       percentile_cont(0.99) WITHIN GROUP (ORDER BY EXTRACT(EPOCH FROM actual_arrival::timestamp - scheduled_arrival::timestamp) / 60) AS p99_arrival_delay
FROM trips_raw WHERE actual_departure IS NOT NULL;
-- (c) distance vs planned route length
SELECT COUNT(*) FILTER (WHERE t.distance_km::numeric > 1.5 * r.planned_route_km::numeric) AS trips_over_150pct_route_length,
       MAX(t.distance_km::numeric) AS max_km
FROM trips_raw t JOIN routes r USING (route_id) WHERE t.distance_km ~ '^\d+(\.\d+)?$';
-- (d) cancelled trips that still report passengers/arrival (semantic check)
SELECT COUNT(*) AS cancelled_with_actual_arrival,
       SUM(passenger_count::int) FILTER (WHERE passenger_count ~ '^\d+$') AS passengers_on_cancelled
FROM trips_raw WHERE trip_status = 'Cancelled' AND actual_arrival IS NOT NULL;
