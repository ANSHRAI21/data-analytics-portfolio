-- =====================================================================
-- Module 06 | 03 Star schema build + constraints (PostgreSQL)
-- Student: Ansh Devendra Rai
-- Business process: operating scheduled bus trips.
-- Fact grain: ONE ROW PER SCHEDULED TRIP (trip_id). trip_id is the grain key
--   because each scheduled trip is a single operational event; after
--   de-duplication it is unique, so it identifies one fact row.
-- Surrogate integer keys are used for dimensions; natural keys are retained.
-- Unknown member (key -1) is used ONLY where the source value is missing
-- (driver). Orphan keys (R99, S999) are NOT mapped: those trips stay in the
-- exception table until the masters are fixed.
-- =====================================================================
DROP SCHEMA IF EXISTS dw CASCADE;  CREATE SCHEMA dw;

-- ---------- Dimensions ----------
CREATE TABLE dw.dim_date (
  date_key      INT PRIMARY KEY,                 -- yyyymmdd
  full_date     DATE NOT NULL UNIQUE,
  day_name      VARCHAR(10) NOT NULL,
  month_no      SMALLINT NOT NULL CHECK (month_no BETWEEN 1 AND 12),
  quarter_no    SMALLINT NOT NULL CHECK (quarter_no BETWEEN 1 AND 4),
  year_no       SMALLINT NOT NULL,
  is_weekend    BOOLEAN NOT NULL);
-- Continuous calendar for all of 2025 (service_calendar stops at 2025-06-29,
-- but late-evening trips arrive on 2025-06-30, so a continuous range is needed).
INSERT INTO dw.dim_date
SELECT TO_CHAR(d, 'YYYYMMDD')::int, d::date, TRIM(TO_CHAR(d, 'Day')),
       EXTRACT(MONTH FROM d)::smallint, EXTRACT(QUARTER FROM d)::smallint, EXTRACT(YEAR FROM d)::smallint,
       EXTRACT(ISODOW FROM d) IN (6, 7)
FROM generate_series(DATE '2025-01-01', DATE '2025-12-31', INTERVAL '1 day') AS g(d);
-- check: generated attributes agree with the supplied service_calendar (expect 0)
SELECT COUNT(*) AS calendar_mismatches
FROM stg.service_calendar sc JOIN dw.dim_date dd ON dd.full_date = sc.service_date::date
WHERE dd.day_name <> sc.day_name OR dd.month_no <> sc.month::int OR dd.is_weekend <> sc.is_weekend::boolean;

CREATE TABLE dw.dim_route (
  route_key INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  route_id VARCHAR(10) NOT NULL UNIQUE, route_name VARCHAR(50) NOT NULL, route_type VARCHAR(20),
  route_status VARCHAR(10), planned_route_km NUMERIC(5,1) CHECK (planned_route_km > 0));
INSERT INTO dw.dim_route (route_id, route_name, route_type, route_status, planned_route_km)
SELECT route_id, route_name, route_type, route_status, planned_route_km::numeric FROM stg.routes ORDER BY route_id;

CREATE TABLE dw.dim_vehicle (
  vehicle_key INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  vehicle_id VARCHAR(10) NOT NULL UNIQUE, fleet_number VARCHAR(20), vehicle_type VARCHAR(20),
  nominal_capacity INT NOT NULL CHECK (nominal_capacity > 0), vehicle_status VARCHAR(15), commission_date DATE);
INSERT INTO dw.dim_vehicle (vehicle_id, fleet_number, vehicle_type, nominal_capacity, vehicle_status, commission_date)
SELECT vehicle_id, fleet_number, vehicle_type, nominal_capacity::int, vehicle_status, commission_date::timestamp::date
FROM stg.vehicles ORDER BY vehicle_id;

CREATE TABLE dw.dim_driver (
  driver_key INT PRIMARY KEY, driver_id VARCHAR(10) NOT NULL UNIQUE, driver_name VARCHAR(50),
  shift_type VARCHAR(15), employment_status VARCHAR(15));
INSERT INTO dw.dim_driver VALUES (-1, 'UNKNOWN', 'Unknown / not recorded', 'Unknown', 'Unknown');
INSERT INTO dw.dim_driver
SELECT ROW_NUMBER() OVER (ORDER BY driver_id), driver_id, driver_name, shift_type, employment_status FROM stg.drivers;

-- One physical stop dimension, used in two ROLES via views (role-playing)
CREATE TABLE dw.dim_stop (
  stop_key INT GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
  stop_id VARCHAR(10) NOT NULL UNIQUE, stop_name VARCHAR(50) NOT NULL, area VARCHAR(20));
INSERT INTO dw.dim_stop (stop_id, stop_name, area) SELECT stop_id, stop_name, area FROM stg.stops ORDER BY stop_id;
CREATE VIEW dw.dim_origin_stop AS
  SELECT stop_key AS origin_stop_key, stop_id AS origin_stop_id, stop_name AS origin_stop_name, area AS origin_area FROM dw.dim_stop;
CREATE VIEW dw.dim_destination_stop AS
  SELECT stop_key AS destination_stop_key, stop_id AS destination_stop_id, stop_name AS destination_stop_name, area AS destination_area FROM dw.dim_stop;
-- Role-playing dates: service / departure / arrival all reference dw.dim_date.

-- ---------- Fact ----------
CREATE TABLE dw.fact_trip (
  trip_id                 VARCHAR(10) PRIMARY KEY,                      -- grain key (degenerate dimension)
  service_date_key        INT NOT NULL REFERENCES dw.dim_date(date_key),
  departure_date_key      INT NOT NULL REFERENCES dw.dim_date(date_key),
  arrival_date_key        INT REFERENCES dw.dim_date(date_key),
  route_key               INT NOT NULL REFERENCES dw.dim_route(route_key),
  vehicle_key             INT NOT NULL REFERENCES dw.dim_vehicle(vehicle_key),
  driver_key              INT NOT NULL REFERENCES dw.dim_driver(driver_key),
  origin_stop_key         INT NOT NULL REFERENCES dw.dim_stop(stop_key),
  destination_stop_key    INT NOT NULL REFERENCES dw.dim_stop(stop_key),
  trip_status             VARCHAR(12) NOT NULL
                          CHECK (trip_status IN ('Completed','Cancelled','Short Turn','In Progress','Unknown')),
  scheduled_departure     TIMESTAMP NOT NULL,
  actual_departure        TIMESTAMP,
  scheduled_arrival       TIMESTAMP NOT NULL,
  actual_arrival          TIMESTAMP,
  passenger_count         INT CHECK (passenger_count >= 0),            -- additive
  distance_km             NUMERIC(6,1) CHECK (distance_km > 0),        -- additive
  departure_delay_min     NUMERIC(6,1),                                -- non-additive (average, don't sum)
  arrival_delay_min       NUMERIC(6,1),                                -- non-additive
  over_capacity_review    BOOLEAN NOT NULL,
  CHECK (origin_stop_key <> destination_stop_key),
  CHECK (scheduled_arrival > scheduled_departure),
  CHECK (actual_arrival IS NULL OR actual_departure IS NULL OR actual_arrival > actual_departure));

INSERT INTO dw.fact_trip
SELECT c.trip_id,
       TO_CHAR(c.service_date, 'YYYYMMDD')::int,
       TO_CHAR(c.scheduled_departure, 'YYYYMMDD')::int,
       TO_CHAR(c.actual_arrival, 'YYYYMMDD')::int,
       r.route_key, v.vehicle_key, COALESCE(d.driver_key, -1), so.stop_key, sd.stop_key,
       c.trip_status, c.scheduled_departure, c.actual_departure, c.scheduled_arrival, c.actual_arrival,
       c.passenger_count, c.distance_km,
       ROUND(EXTRACT(EPOCH FROM c.actual_departure - c.scheduled_departure) / 60, 1),
       ROUND(EXTRACT(EPOCH FROM c.actual_arrival - c.scheduled_arrival) / 60, 1),
       c.over_capacity_review
FROM cln.trips_clean c
JOIN dw.dim_route r    ON r.route_id = c.route_id
JOIN dw.dim_vehicle v  ON v.vehicle_id = c.vehicle_id
LEFT JOIN dw.dim_driver d ON d.driver_id = c.driver_id
JOIN dw.dim_stop so    ON so.stop_id = c.origin_stop_id
JOIN dw.dim_stop sd    ON sd.stop_id = c.destination_stop_id
WHERE NOT c.reject_from_fact;

CREATE INDEX ix_fact_trip_service_date ON dw.fact_trip (service_date_key);
CREATE INDEX ix_fact_trip_route ON dw.fact_trip (route_key);

-- Constraints that CANNOT be applied to the raw/clean layer until exceptions are resolved:
--  * PRIMARY KEY on stg.trips_raw(trip_id)      - 72 duplicate trip_ids in raw
--  * FOREIGN KEY trips -> routes / stops        - orphan R99 (72 rows) and S999 (54 rows)
--  * NOT NULL on service_date                   - 20 missing + 34 unparseable dates
--  * NOT NULL on driver_id                      - 109 missing (handled with Unknown member in the fact)
--  * CHECK passenger_count >= 0 / distance > 0  - 36 negative, 58 non-positive values in raw
-- They ARE enforced on dw.fact_trip because rejected rows are excluded there.

-- Quick view
SELECT COUNT(*) AS fact_rows, SUM(passenger_count) AS passengers, ROUND(SUM(distance_km), 1) AS km FROM dw.fact_trip;
