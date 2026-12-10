-- =====================================================================
-- Module 06 | 02 Cleaning, standardisation, de-duplication, exceptions
-- Student: Ansh Devendra Rai
-- Input: stg.trips_raw (unchanged).  Output schema: cln
--   cln.trips_typed      every raw row, typed + flagged (nothing dropped)
--   cln.trips_clean      one survivor per trip_id, with quality flags
--   cln.trip_exceptions  rejected/flagged rows with reason codes
-- Rules are documented in DQ_Log.xlsx (rule ids R01-R14).
-- =====================================================================
DROP SCHEMA IF EXISTS cln CASCADE;  CREATE SCHEMA cln;

-- R01-R06: type and standardise every raw row (raw text kept alongside)
CREATE TABLE cln.trips_typed AS
SELECT
  t.ctid::text                                         AS raw_row_ref,        -- lineage back to the raw row
  TRIM(t.trip_id)                                      AS trip_id,
  t.service_date                                       AS service_date_raw,
  CASE WHEN t.service_date ~ '^\d{4}-\d{2}-\d{2}$'
       THEN t.service_date::date END                   AS service_date,       -- R01: only ISO dates parsed; "2025/31/02" stays NULL
  TRIM(t.route_id) AS route_id, TRIM(t.vehicle_id) AS vehicle_id, NULLIF(TRIM(t.driver_id), '') AS driver_id,
  TRIM(t.origin_stop_id) AS origin_stop_id, TRIM(t.destination_stop_id) AS destination_stop_id,
  t.scheduled_departure::timestamp AS scheduled_departure,                    -- R02: all timestamps verified parseable in P3
  t.actual_departure::timestamp    AS actual_departure,
  t.scheduled_arrival::timestamp   AS scheduled_arrival,
  t.actual_arrival::timestamp      AS actual_arrival,
  t.distance_km     AS distance_km_raw,
  CASE WHEN t.distance_km ~ '^-?\d+(\.\d+)?$' THEN t.distance_km::numeric(6,1) END AS distance_km_num,
  t.passenger_count AS passenger_count_raw,
  CASE WHEN t.passenger_count ~ '^-?\d+$' THEN t.passenger_count::int END          AS passenger_count_num,
  t.trip_status     AS trip_status_raw,
  CASE                                                                         -- R03: defensible aliases only
    WHEN INITCAP(TRIM(t.trip_status)) IN ('Completed', 'Complete') THEN 'Completed'   -- 'completed', 'COMPLETE'
    WHEN INITCAP(TRIM(t.trip_status)) IN ('Cancelled', 'Short Turn', 'In Progress') THEN INITCAP(TRIM(t.trip_status))
    ELSE NULL END                                                              AS trip_status,  -- Delayed/Unknown/blank -> NULL (not guessed)
  -- R04: CASE flags (values are never replaced with invented values)
  (t.service_date IS NULL)                                         AS f_missing_date,
  (t.service_date IS NOT NULL AND t.service_date !~ '^\d{4}-\d{2}-\d{2}$') AS f_bad_date,
  (t.distance_km IS NULL OR t.distance_km !~ '^-?\d+(\.\d+)?$')    AS f_distance_not_numeric,
  (t.distance_km ~ '^-?\d+(\.\d+)?$' AND t.distance_km::numeric <= 0) AS f_distance_not_positive,
  (t.passenger_count IS NULL OR t.passenger_count !~ '^-?\d+$')    AS f_passengers_not_numeric,
  (t.passenger_count ~ '^-\d+$')                                   AS f_passengers_negative,
  (t.passenger_count ~ '^\d+$' AND t.passenger_count::int > 1.5 * v.nominal_capacity::int) AS f_passengers_impossible,  -- R05: >150% capacity
  (t.passenger_count ~ '^\d+$' AND t.passenger_count::int > v.nominal_capacity::int
     AND t.passenger_count::int <= 1.5 * v.nominal_capacity::int) AS f_over_capacity_plausible,
  (t.actual_arrival::timestamp <= t.actual_departure::timestamp
   OR t.scheduled_arrival::timestamp <= t.scheduled_departure::timestamp) AS f_impossible_timestamps,
  (t.origin_stop_id = t.destination_stop_id)                       AS f_origin_equals_destination,
  (INITCAP(TRIM(COALESCE(t.trip_status, ''))) NOT IN ('Completed','Complete','Cancelled','Short Turn','In Progress')) AS f_invalid_status,
  (r.route_id IS NULL)                                             AS f_orphan_route,
  (so.stop_id IS NULL)                                             AS f_orphan_origin_stop,
  (sd.stop_id IS NULL)                                             AS f_orphan_destination_stop,
  (t.driver_id IS NULL)                                            AS f_missing_driver,
  (d.driver_id IS NULL AND t.driver_id IS NOT NULL)                AS f_orphan_driver
FROM stg.trips_raw t
LEFT JOIN stg.vehicles v  ON v.vehicle_id = t.vehicle_id
LEFT JOIN stg.routes r    ON r.route_id = t.route_id
LEFT JOIN stg.stops so    ON so.stop_id = t.origin_stop_id
LEFT JOIN stg.stops sd    ON sd.stop_id = t.destination_stop_id
LEFT JOIN stg.drivers d   ON d.driver_id = t.driver_id;

-- R07: duplicate resolution with ROW_NUMBER() and a documented survivorship rule.
--   Exact duplicates: identical copies, keep one.
--   Conflicting duplicates (5 trip_ids, differ only in trip_status): keep the
--   record whose status is consistent with the observed actual_arrival
--   timestamp, i.e. 'Completed' ranks first; the losing version goes to the
--   exception table as DUP_CONFLICT for operational review.
CREATE TABLE cln.trips_ranked AS
SELECT x.*,
       ROW_NUMBER() OVER (PARTITION BY trip_id
                          ORDER BY CASE trip_status WHEN 'Completed' THEN 1 WHEN 'Short Turn' THEN 2
                                                    WHEN 'In Progress' THEN 3 WHEN 'Cancelled' THEN 4 ELSE 5 END,
                                   raw_row_ref) AS rn,
       COUNT(*) OVER (PARTITION BY trip_id) AS copies,
       COUNT(*) OVER (PARTITION BY trip_id, trip_status_raw) AS same_status_copies
FROM cln.trips_typed x;

-- Exception table (one row per raw row per reason)
CREATE TABLE cln.trip_exceptions (
  raw_row_ref TEXT, trip_id TEXT, reason_code TEXT, action TEXT, raw_value TEXT);

INSERT INTO cln.trip_exceptions
SELECT raw_row_ref, trip_id,
       CASE WHEN copies = same_status_copies THEN 'DUP_EXACT' ELSE 'DUP_CONFLICT' END,
       'Removed (non-survivor copy)', trip_status_raw
FROM cln.trips_ranked WHERE rn > 1;

INSERT INTO cln.trip_exceptions
SELECT raw_row_ref, trip_id, reason, action, raw_value FROM cln.trips_ranked
CROSS JOIN LATERAL (VALUES
  (f_missing_date,  'DATE_MISSING',         'Rejected from fact: no service date key', service_date_raw),
  (f_bad_date,      'DATE_UNPARSEABLE',     'Rejected from fact: raw value preserved', service_date_raw),
  (f_orphan_route,  'FK_ORPHAN_ROUTE',      'Rejected from fact: route not in master', route_id),
  (f_orphan_origin_stop, 'FK_ORPHAN_ORIGIN_STOP', 'Rejected from fact: stop not in master', origin_stop_id),
  (f_missing_driver,'FK_MISSING_DRIVER',    'Kept: mapped to Unknown driver member (-1)', NULL),
  (f_invalid_status,'STATUS_INVALID',       'Kept: status set to Unknown, raw value preserved', trip_status_raw),
  (f_distance_not_numeric, 'DISTANCE_NOT_NUMERIC', 'Kept: distance_km NULL', distance_km_raw),
  (f_distance_not_positive,'DISTANCE_NOT_POSITIVE','Kept: distance_km NULL', distance_km_raw),
  (f_passengers_not_numeric,'PAX_NOT_NUMERIC',   'Kept: passenger_count NULL', passenger_count_raw),
  (f_passengers_negative,   'PAX_NEGATIVE',      'Kept: passenger_count NULL', passenger_count_raw),
  (f_passengers_impossible, 'PAX_ABOVE_150PCT_CAPACITY', 'Kept: passenger_count NULL (error)', passenger_count_raw),
  (f_over_capacity_plausible,'PAX_OVER_CAPACITY_REVIEW', 'Kept as-is: plausible crush load, flagged for review', passenger_count_raw)
) AS e(flag, reason, action, raw_value)
WHERE rn = 1 AND flag;

-- R08-R10: survivor table. Measures that failed validity are NULL (not imputed).
CREATE TABLE cln.trips_clean AS
SELECT trip_id, service_date, route_id, vehicle_id, driver_id, origin_stop_id, destination_stop_id,
       scheduled_departure, actual_departure, scheduled_arrival, actual_arrival,
       CASE WHEN NOT f_distance_not_positive THEN distance_km_num END AS distance_km,
       CASE WHEN NOT f_passengers_negative AND NOT f_passengers_impossible THEN passenger_count_num END AS passenger_count,
       COALESCE(trip_status, 'Unknown') AS trip_status, trip_status_raw,
       (f_missing_date OR f_bad_date OR f_orphan_route OR f_orphan_origin_stop) AS reject_from_fact,
       COALESCE(f_over_capacity_plausible, FALSE) AS over_capacity_review,
       copies > 1 AS had_duplicates
FROM cln.trips_ranked WHERE rn = 1;

-- Exception summary
SELECT reason_code, action, COUNT(*) AS rows_affected
FROM cln.trip_exceptions GROUP BY 1, 2 ORDER BY 3 DESC;

-- Before/after row counts
SELECT (SELECT COUNT(*) FROM stg.trips_raw)                               AS raw_rows,
       (SELECT COUNT(*) FROM cln.trips_clean)                             AS unique_trips,
       (SELECT COUNT(*) FROM cln.trips_clean WHERE reject_from_fact)      AS rejected_from_fact,
       (SELECT COUNT(*) FROM cln.trips_clean WHERE NOT reject_from_fact)  AS fact_eligible;
