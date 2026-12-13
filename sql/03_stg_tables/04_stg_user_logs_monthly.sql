-- ============================================================================
-- STG.USER_LOGS_MONTHLY: listening per user and month, full history
-- ============================================================================
-- File:      sql/03_stg_tables/04_stg_user_logs_monthly.sql
-- One row:   one user in one calendar month with at least one listening day
-- Rules:     DQ-011 negative listening time, DQ-012 more than 24 hours a day
--            (DQ-xxx: issue log in eda/02_data_quality.ipynb)
--            D-008 summary instead of a full copy (docs/decision_log.md)
-- Use for:   long-term trends and the last listening day
-- Needs:     stg.labels (03_stg_labels.sql)
-- Runtime:   about 8 to 15 minutes (estimate; reads the 43 GB raw table twice)
--
-- Run from the repository root:
--   psql -h localhost -U kkbox_loader -d kkbox_retention -f sql/03_stg_tables/04_stg_user_logs_monthly.sql
--
-- The table is dropped and rebuilt, so the script is safe to re-run.
-- ============================================================================

\set ON_ERROR_STOP on
\timing on

-- ---- 1. Build -------------------------------------------------------------
\echo 'Building stg.user_logs_monthly (reads 43 GB, this takes a while) ...'

BEGIN;

-- More memory and more parallel workers for the large scan and GROUP BY.
-- SET LOCAL applies to this transaction only.
SET LOCAL work_mem = '256MB';
SET LOCAL maintenance_work_mem = '1GB';
SET LOCAL max_parallel_workers_per_gather = 4;

DROP TABLE IF EXISTS stg.user_logs_monthly;

CREATE TABLE stg.user_logs_monthly AS
WITH monthly AS (
    SELECT
        msno,
        date / 100                                            AS yyyymm,   -- 20170131 -> 201701

        -- raw.user_logs has one row per user and day, so rows = listening days.
        COUNT(*)                                              AS active_days,
        MIN(date)                                             AS first_date,
        MAX(date)                                             AS last_date,

        -- DQ-011, DQ-012: FILTER leaves out impossible times (below 0 or above 24 hours).
        -- Their play counts are valid, so the day still counts in every other column.
        COUNT(*) FILTER (WHERE total_secs BETWEEN 0 AND 86400)        AS valid_secs_days,
        SUM(total_secs) FILTER (WHERE total_secs BETWEEN 0 AND 86400) AS total_secs,

        SUM(num_25)                                           AS num_25,
        SUM(num_50)                                           AS num_50,
        SUM(num_75)                                           AS num_75,
        SUM(num_985)                                          AS num_985,
        SUM(num_100)                                          AS num_100,
        SUM(num_unq)                                          AS sum_daily_unq,

        -- DQ-013: extreme days are capped later, when features are built. A monthly sum
        -- cannot be capped by day afterwards, so this column shows which months have one.
        MAX(num_25 + num_50 + num_75 + num_985 + num_100)     AS max_daily_plays
    FROM raw.user_logs
    WHERE msno IN (SELECT msno FROM stg.labels)               -- labelled users only
    GROUP BY msno, date / 100
)
SELECT
    msno,

    -- Dates are converted after the GROUP BY: far fewer rows than in raw.
    TO_DATE(yyyymm::text, 'YYYYMM')                           AS log_month,       -- first day of the month
    TO_DATE(first_date::text, 'YYYYMMDD')                     AS first_active_date,
    TO_DATE(last_date::text, 'YYYYMMDD')                      AS last_active_date,
    active_days::int                                          AS active_days,

    -- Average time per day = total_secs / valid_secs_days, not / active_days.
    valid_secs_days::int                                      AS valid_secs_days,
    total_secs,                                               -- NULL if no day has a valid time
    num_25,
    num_50,
    num_75,
    num_985,
    num_100,
    sum_daily_unq,                                            -- a song played on 2 days counts twice
    max_daily_plays
FROM monthly;

-- Guarantees one row per user and month, and speeds up lookups by user.
ALTER TABLE stg.user_logs_monthly ADD PRIMARY KEY (msno, log_month);

COMMIT;

ANALYZE stg.user_logs_monthly;

-- ---- 2. Check: every row must show ok = t ----------------------------------
-- Both cutoffs (2017-01-31 and 2017-02-28) are the last day of a month. A monthly row
-- therefore never mixes days before and after a cutoff.
\echo 'Checking stg.user_logs_monthly (reads raw once more) ...'
BEGIN;
SET LOCAL max_parallel_workers_per_gather = 4;
WITH r AS (                                   -- what raw says the result should be
    SELECT
        COUNT(*)                                              AS user_days,
        COUNT(*) FILTER (WHERE total_secs < 0)                AS secs_negative,
        COUNT(*) FILTER (WHERE total_secs > 86400)            AS secs_above_24h,
        SUM((num_25 + num_50 + num_75 + num_985 + num_100)::bigint) AS plays
    FROM raw.user_logs
    WHERE msno IN (SELECT msno FROM stg.labels)
),
s AS (                                        -- what stg actually contains
    SELECT
        SUM(active_days)                                      AS user_days,
        SUM(active_days - valid_secs_days)                    AS secs_removed,
        SUM(num_25 + num_50 + num_75 + num_985 + num_100)     AS plays,
        -- More listening days than days in the month would mean duplicate user-days in raw.
        COUNT(*) FILTER (WHERE active_days > last_active_date - first_active_date + 1)
                                                              AS impossible_months
    FROM stg.user_logs_monthly
)
SELECT
    c.check_name,
    c.expected,
    c.actual,
    c.expected = c.actual                                     AS ok
FROM r
CROSS JOIN s                                  -- r and s have one row each
CROSS JOIN LATERAL (VALUES                    -- turn the columns into one row per check
    (1, 'user-days',                  r.user_days,                        s.user_days),
    (2, 'invalid times removed',      r.secs_negative + r.secs_above_24h, s.secs_removed),
    (3, 'total song plays',           r.plays,                            s.plays),
    (4, 'months with too many days',  0,                                  s.impossible_months)
) AS c (check_no, check_name, expected, actual)
ORDER BY c.check_no;
COMMIT;
