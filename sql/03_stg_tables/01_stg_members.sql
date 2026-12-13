-- ============================================================================
-- STG.MEMBERS: cleaned user profiles
-- ============================================================================
-- File:      sql/03_stg_tables/01_stg_members.sql
-- One row:   one user
-- Rules:     DQ-001 empty profile, DQ-002 implausible age
--            (DQ-xxx: issue log in eda/02_data_quality.ipynb, D-xxx: docs/decision_log.md)
-- Not here:  Anything that depends on the feature cutoff (tenure, rare cities,
--            registrations after the cutoff) is handled in mart.
-- Runtime:   about 1 minute
--
-- Run from the repository root:
--   psql -h localhost -U kkbox_loader -d kkbox_retention -f sql/03_stg_tables/01_stg_members.sql
--
-- The table is dropped and rebuilt, so the script is safe to re-run.
-- ============================================================================

\set ON_ERROR_STOP on
\timing on

-- ---- 1. Build -------------------------------------------------------------
\echo 'Building stg.members ...'

-- One transaction: if any step fails, the previous version of the table stays in place.
BEGIN;

DROP TABLE IF EXISTS stg.members;

CREATE TABLE stg.members AS
SELECT
    msno,
    city,

    -- DQ-001, DQ-002: keep plausible ages only. CASE without ELSE returns NULL,
    -- so the placeholder 0 and impossible values (-3152, 2016) both become missing.
    CASE WHEN bd BETWEEN 10 AND 80 THEN bd END              AS age,

    -- DQ-001: missing gender becomes its own category, because being missing is a signal.
    COALESCE(gender, 'unknown')                             AS gender,

    registered_via,

    -- Convert the YYYYMMDD integer to a real date, so that date arithmetic works.
    TO_DATE(registration_init_time::text, 'YYYYMMDD')       AS registration_date,

    -- DQ-001: 1 = the user filled in neither age nor gender.
    -- Uses the raw values, because after cleaning a placeholder age (0) and an
    -- impossible age (2016) can no longer be told apart.
    (bd = 0 AND gender IS NULL)::int                        AS empty_profile
FROM raw.members;

-- Guarantees one row per user, and creates the index that later joins on msno use.
ALTER TABLE stg.members ADD PRIMARY KEY (msno);

COMMIT;

-- Refresh table statistics so the query planner knows the new table.
ANALYZE stg.members;

-- ---- 2. Check: every row must show ok = t ----------------------------------
-- The expected values are counted from raw, so the check still works if the data is reloaded.
\echo 'Checking stg.members ...'
WITH r AS (                                   -- what raw says the result should be
    SELECT
        COUNT(*)                                             AS n_rows,
        COUNT(*) FILTER (WHERE bd NOT BETWEEN 10 AND 80)     AS age_missing,
        COUNT(*) FILTER (WHERE gender IS NULL)               AS gender_unknown,
        COUNT(*) FILTER (WHERE bd = 0 AND gender IS NULL)    AS empty_profile
    FROM raw.members
),
s AS (                                        -- what stg actually contains
    SELECT
        COUNT(*)                                             AS n_rows,
        COUNT(*) FILTER (WHERE age IS NULL)                  AS age_missing,
        COUNT(*) FILTER (WHERE gender = 'unknown')           AS gender_unknown,
        SUM(empty_profile)                                   AS empty_profile
    FROM stg.members
)
SELECT
    c.check_name,
    c.expected,
    c.actual,
    c.expected = c.actual                                    AS ok
FROM r
CROSS JOIN s                                  -- r and s have one row each
CROSS JOIN LATERAL (VALUES                    -- turn the columns into one row per check
    (1, 'rows',           r.n_rows,         s.n_rows),
    (2, 'age missing',    r.age_missing,    s.age_missing),
    (3, 'gender unknown', r.gender_unknown, s.gender_unknown),
    (4, 'empty profile',  r.empty_profile,  s.empty_profile)
) AS c (check_no, check_name, expected, actual)
ORDER BY c.check_no;
