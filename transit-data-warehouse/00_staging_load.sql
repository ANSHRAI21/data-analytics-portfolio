-- =====================================================================
-- Module 06 | 00 Staging load (PostgreSQL)
-- Student: Ansh Devendra Rai
-- Every sheet of Module06_Assessment_Dataset.xlsx is loaded AS TEXT into
-- schema stg, so the raw values are preserved exactly (nothing is
-- converted or overwritten on load). Typing/cleaning happens in 02_cleaning.sql.
-- Load method: export each sheet to CSV and import with DBeaver
-- (Import Data > CSV) or psql \copy as below.
-- =====================================================================
DROP SCHEMA IF EXISTS stg CASCADE;  CREATE SCHEMA stg;
CREATE TABLE stg.trips_raw ("trip_id" TEXT, "service_date" TEXT, "route_id" TEXT, "vehicle_id" TEXT, "driver_id" TEXT, "origin_stop_id" TEXT, "destination_stop_id" TEXT, "scheduled_departure" TEXT, "actual_departure" TEXT, "scheduled_arrival" TEXT, "actual_arrival" TEXT, "distance_km" TEXT, "passenger_count" TEXT, "trip_status" TEXT);
CREATE TABLE stg.routes ("route_id" TEXT, "route_name" TEXT, "route_type" TEXT, "route_status" TEXT, "planned_route_km" TEXT);
CREATE TABLE stg.vehicles ("vehicle_id" TEXT, "fleet_number" TEXT, "vehicle_type" TEXT, "nominal_capacity" TEXT, "vehicle_status" TEXT, "commission_date" TEXT);
CREATE TABLE stg.drivers ("driver_id" TEXT, "driver_name" TEXT, "shift_type" TEXT, "employment_status" TEXT);
CREATE TABLE stg.stops ("stop_id" TEXT, "stop_name" TEXT, "area" TEXT);
CREATE TABLE stg.service_calendar ("service_date" TEXT, "day_name" TEXT, "month" TEXT, "quarter" TEXT, "is_weekend" TEXT);
-- psql equivalent of the DBeaver import (run from the folder holding the CSVs):
\copy stg.trips_raw FROM 'trips_raw.csv' CSV HEADER
\copy stg.routes FROM 'routes.csv' CSV HEADER
\copy stg.vehicles FROM 'vehicles.csv' CSV HEADER
\copy stg.drivers FROM 'drivers.csv' CSV HEADER
\copy stg.stops FROM 'stops.csv' CSV HEADER
\copy stg.service_calendar FROM 'service_calendar.csv' CSV HEADER
