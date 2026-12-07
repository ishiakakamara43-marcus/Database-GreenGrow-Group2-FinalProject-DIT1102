-- =============================================================================
-- GreenGrow - All-in-One Farm Management System
-- Complete PostgreSQL Database Schema (complete_project_database.sql)
-- =============================================================================
-- Target RDBMS : PostgreSQL (tested for PostgreSQL 12+ and psycopg2)
-- Database Name: greengrow (configured via config.ini or GREENGROW_DB_NAME)
--
-- Usage:
--   1. Create an empty database named `greengrow` in pgAdmin or psql:
--        CREATE DATABASE greengrow;
--   2. Connect to `greengrow` and run this script via psql, pgAdmin Query Tool,
--      or the in-app ConnectionDialog (`Database.run_script()`).
--   3. Optionally run `database/sample_data.sql` afterwards to load fictional
--      demo records.
--
-- Notes:
--   - All identifiers are unquoted lowercase snake_case to match the Python
--     application (`Repository`, `Store`, `Dashboard`, `ReportBuilder`, and
--     `sample_data.sql`) exactly.
--   - No psql-specific meta-commands (\c, \i, etc.) or CREATE DATABASE
--     statements are included so this file runs cleanly both in psql/pgAdmin
--     and via psycopg2's `cur.execute()` in `app/data/database.py`.
--   - All statements are idempotent (IF NOT EXISTS).
-- =============================================================================


-- =============================================================================
-- 1. EXTENSIONS & CUSTOM TYPES
-- =============================================================================
-- No external PostgreSQL extensions are required:
--   - Primary keys use standard integer SERIAL sequences (`RETURNING id`).
--   - Search is executed in memory by `Repository.search()`.
--
-- No custom PostgreSQL ENUM types are required:
--   - Constrained choice columns use VARCHAR / CHAR(1) with explicit CHECK
--     constraints so psycopg2 maps directly to Python `str` values and the
--     script remains safely re-runnable.


-- =============================================================================
-- 2. INDEPENDENT PARENT TABLES (No Foreign-Key Dependencies)
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Table: farmers
-- Model: Farmer (app/models/people.py, subclass of Person -> Entity)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS farmers (
    id        SERIAL PRIMARY KEY,
    full_name VARCHAR(120) NOT NULL,
    phone     VARCHAR(30),
    email     VARCHAR(120),
    farm_name VARCHAR(120) NOT NULL,
    location  VARCHAR(120) NOT NULL
);

-- -----------------------------------------------------------------------------
-- Table: workers
-- Model: Worker (app/models/people.py, subclass of Person, Notifiable -> Entity)
-- Referenced by: tasks.worker_id (ON DELETE SET NULL)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS workers (
    id         SERIAL PRIMARY KEY,
    full_name  VARCHAR(120) NOT NULL,
    phone      VARCHAR(30),
    email      VARCHAR(120),
    job_title  VARCHAR(80)  NOT NULL,
    daily_wage NUMERIC(10,2) NOT NULL DEFAULT 0,
    status     VARCHAR(20)  NOT NULL DEFAULT 'Active',

    CONSTRAINT chk_workers_daily_wage CHECK (daily_wage >= 0),
    CONSTRAINT chk_workers_status     CHECK (status IN ('Active', 'On leave'))
);

-- -----------------------------------------------------------------------------
-- Table: greenhouses
-- Model: Greenhouse (app/models/farm.py, subclass of Plot -> Entity)
-- Referenced by: climate_readings.greenhouse_id (ON DELETE CASCADE)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS greenhouses (
    id         SERIAL PRIMARY KEY,
    code       VARCHAR(20)   NOT NULL,
    name       VARCHAR(120)  NOT NULL,
    area_sqm   NUMERIC(10,2) NOT NULL,
    status     VARCHAR(20)   NOT NULL DEFAULT 'Active',
    crop_focus VARCHAR(80),

    CONSTRAINT uq_greenhouses_code      UNIQUE (code),
    CONSTRAINT chk_greenhouses_area_sqm CHECK (area_sqm > 0),
    CONSTRAINT chk_greenhouses_status   CHECK (status IN ('Active', 'Preparing', 'Maintenance'))
);

-- -----------------------------------------------------------------------------
-- Table: farm_fields
-- Model: FarmField (app/models/farm.py, subclass of Plot -> Entity)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS farm_fields (
    id        SERIAL PRIMARY KEY,
    code      VARCHAR(20)   NOT NULL,
    name      VARCHAR(120)  NOT NULL,
    area_sqm  NUMERIC(10,2) NOT NULL,
    status    VARCHAR(20)   NOT NULL DEFAULT 'Active',
    soil_type VARCHAR(20)   NOT NULL DEFAULT 'Loam',

    CONSTRAINT uq_farm_fields_code       UNIQUE (code),
    CONSTRAINT chk_farm_fields_area_sqm  CHECK (area_sqm > 0),
    CONSTRAINT chk_farm_fields_status    CHECK (status IN ('Active', 'Fallow', 'Preparing')),
    CONSTRAINT chk_farm_fields_soil_type CHECK (soil_type IN ('Loam', 'Clay', 'Sandy', 'Silt'))
);

-- -----------------------------------------------------------------------------
-- Table: crops
-- Model: Crop (app/models/farm.py, subclass of Entity)
-- Referenced by: harvests.crop_id (ON DELETE CASCADE)
-- Note: `location` intentionally holds a greenhouse or field code/label
--       (e.g., 'GH-01', 'Field-01') rather than a single-table FK.
--       `progress_percent()` and `days_to_harvest()` are computed in Python.
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS crops (
    id                SERIAL PRIMARY KEY,
    name              VARCHAR(80)   NOT NULL,
    variety           VARCHAR(80),
    location          VARCHAR(40)   NOT NULL,
    planted_on        DATE          NOT NULL,
    expected_harvest  DATE          NOT NULL,
    stage             VARCHAR(20)   NOT NULL DEFAULT 'Growing',
    health            VARCHAR(20)   NOT NULL DEFAULT 'Healthy',
    expected_yield_kg NUMERIC(10,2) NOT NULL DEFAULT 0,

    CONSTRAINT chk_crops_expected_yield_kg    CHECK (expected_yield_kg >= 0),
    CONSTRAINT chk_crops_harvest_after_plant  CHECK (expected_harvest >= planted_on),
    CONSTRAINT chk_crops_stage                CHECK (stage IN ('Seedling', 'Growing', 'Flowering', 'Fruiting', 'Harvest-ready', 'Harvested')),
    CONSTRAINT chk_crops_health               CHECK (health IN ('Healthy', 'Good', 'Growing', 'Needs attention', 'At risk'))
);

-- -----------------------------------------------------------------------------
-- Table: expenses
-- Model: Expense (app/models/farm.py, subclass of Entity)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS expenses (
    id          SERIAL PRIMARY KEY,
    description VARCHAR(160)  NOT NULL,
    category    VARCHAR(30)   NOT NULL DEFAULT 'Other',
    amount      NUMERIC(12,2) NOT NULL,
    spent_on    DATE          NOT NULL,

    CONSTRAINT chk_expenses_amount CHECK (amount > 0)
);


-- =============================================================================
-- 3. DEPENDENT CHILD TABLES (With Foreign Keys)
-- =============================================================================

-- -----------------------------------------------------------------------------
-- Table: tasks
-- Model: Task (app/models/farm.py, subclass of Entity)
-- Relationships:
--   - Many-to-one (optional) -> workers(id) with ON DELETE SET NULL
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS tasks (
    id        SERIAL PRIMARY KEY,
    title     VARCHAR(160) NOT NULL,
    category  VARCHAR(30)  NOT NULL DEFAULT 'Other',
    location  VARCHAR(60)  NOT NULL,
    due_date  DATE         NOT NULL,
    status    VARCHAR(20)  NOT NULL DEFAULT 'Pending',
    worker_id INTEGER,

    CONSTRAINT chk_tasks_status    CHECK (status IN ('Pending', 'Scheduled', 'Done')),
    CONSTRAINT fk_tasks_worker_id  FOREIGN KEY (worker_id) REFERENCES workers (id) ON DELETE SET NULL
);

-- -----------------------------------------------------------------------------
-- Table: harvests
-- Model: Harvest (app/models/farm.py, subclass of Entity)
-- Relationships:
--   - Many-to-one (required) -> crops(id) with ON DELETE CASCADE
-- Note: `revenue` (`quantity_kg * price_per_kg`) is computed in Python
--       (`Harvest.calc_revenue()`), not stored as a table column.
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS harvests (
    id           SERIAL PRIMARY KEY,
    crop_id      INTEGER       NOT NULL,
    harvested_on DATE          NOT NULL,
    quantity_kg  NUMERIC(10,2) NOT NULL,
    price_per_kg NUMERIC(10,2) NOT NULL DEFAULT 0,
    grade        CHAR(1)       NOT NULL DEFAULT 'A',

    CONSTRAINT chk_harvests_quantity_kg  CHECK (quantity_kg >= 0),
    CONSTRAINT chk_harvests_price_per_kg CHECK (price_per_kg >= 0),
    CONSTRAINT chk_harvests_grade        CHECK (grade IN ('A', 'B', 'C')),
    CONSTRAINT fk_harvests_crop_id       FOREIGN KEY (crop_id) REFERENCES crops (id) ON DELETE CASCADE
);

-- -----------------------------------------------------------------------------
-- Table: climate_readings
-- Model: ClimateReading (app/models/farm.py, subclass of Entity)
-- Relationships:
--   - Many-to-one (required) -> greenhouses(id) with ON DELETE CASCADE
-- Note: `recorded_at` uses TIMESTAMP (without time zone) to match PyQt6
--       `QDateTimeEdit.dateTime().toPyDateTime()` naive datetimes.
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS climate_readings (
    id                SERIAL PRIMARY KEY,
    greenhouse_id     INTEGER       NOT NULL,
    recorded_at       TIMESTAMP     NOT NULL,
    temperature_c     NUMERIC(5,2)  NOT NULL,
    humidity_pct      NUMERIC(5,2)  NOT NULL,
    co2_ppm           NUMERIC(8,2)  NOT NULL DEFAULT 400,
    light_lux         NUMERIC(10,2) NOT NULL DEFAULT 0,
    soil_moisture_pct NUMERIC(5,2)  NOT NULL DEFAULT 0,
    ph                NUMERIC(4,2)  NOT NULL DEFAULT 6.5,
    ec_ms_cm          NUMERIC(5,2)  NOT NULL DEFAULT 0,

    CONSTRAINT chk_climate_readings_humidity_pct      CHECK (humidity_pct BETWEEN 0 AND 100),
    CONSTRAINT chk_climate_readings_co2_ppm           CHECK (co2_ppm >= 0),
    CONSTRAINT chk_climate_readings_light_lux         CHECK (light_lux >= 0),
    CONSTRAINT chk_climate_readings_soil_moisture_pct CHECK (soil_moisture_pct BETWEEN 0 AND 100),
    CONSTRAINT chk_climate_readings_ph                CHECK (ph BETWEEN 0 AND 14),
    CONSTRAINT chk_climate_readings_ec_ms_cm          CHECK (ec_ms_cm >= 0),
    CONSTRAINT fk_climate_readings_greenhouse_id      FOREIGN KEY (greenhouse_id) REFERENCES greenhouses (id) ON DELETE CASCADE
);


-- =============================================================================
-- 4. INDEXES
-- =============================================================================
-- Preserved original indexes from database/schema.sql:
CREATE INDEX IF NOT EXISTS idx_tasks_due               ON tasks (due_date);
CREATE INDEX IF NOT EXISTS idx_harvest_crop            ON harvests (crop_id);
CREATE INDEX IF NOT EXISTS idx_climate_time            ON climate_readings (greenhouse_id, recorded_at);

-- Supporting foreign-key and dashboard-sorting indexes:
CREATE INDEX IF NOT EXISTS idx_tasks_worker            ON tasks (worker_id);
CREATE INDEX IF NOT EXISTS idx_crops_expected_harvest  ON crops (expected_harvest);
CREATE INDEX IF NOT EXISTS idx_harvests_harvested_on   ON harvests (harvested_on);
CREATE INDEX IF NOT EXISTS idx_expenses_spent_on       ON expenses (spent_on);
