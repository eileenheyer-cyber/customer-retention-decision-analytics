-- ============================================================================
-- STG.USER_LOGS_DAILY: listening per user and day, last months only
-- ============================================================================
-- File:      sql/03_stg_tables/05_stg_user_logs_daily.sql
-- One row:   one user on one listening day, 2016-11-01 to 2017-02-28
-- Rules:     DQ-011 negative listening time, DQ-012 more than 24 hours a day
--            (DQ-xxx: issue log in eda/02_data_quality.ipynb)
--            D-008 summary instead of a full copy (docs/decision_log.md)
-- Use for:   features on the last 7, 30 or 90 days before a cutoff
-- Needs:     stg.labels (03_stg_labels.sql)
--            stg.user_logs_monthly (04_stg_user_logs_monthly.sql), for the check
-- Runtime:   about 6 to 12 minutes (estimate; reads the 43 GB raw table once)
--
-- LEAKAGE:   The table contains February 2017, which is after the training cutoff.
--            Every query must filter log_date <= feature_cutoff (from stg.labels).
--
-- Run from the repository root:
--   psql -h localhost -U kkbox_loader -d kkbox_retention -f sql/03_stg_tables/05_stg_user_logs_daily.sql
--
-- The table is dropped and rebuilt, so the script is safe to re-run.
-- ============================================================================

\set ON_ERROR_STOP on
\timing on

-- ---- 1. Build -------------------------------------------------------------
\echo 'Building stg.user_logs_daily (reads 43 GB, this takes a while) ...'

BEGIN;

-- More memory and more parallel workers for the large scan and the index build.
-- SET LOCAL applies to this transaction only.
SET LOCAL work_mem = '256MB';
SET LOCAL maintenance_work_mem = '1GB';
SET LOCAL max_parallel_workers_per_gather = 4;

DROP TABLE IF EXISTS stg.user_logs_daily;

CREATE TABLE stg.user_logs_daily AS
SELECT
    msno,

    -- Same result as TO_DATE, but built from numbers instead of text, which is
    -- faster on this many rows: 20170131 -> year 2017, month 1, day 31.
    MAKE_DATE(date / 10000, date / 100 % 100, date % 100)     AS log_date,

    -- DQ-011, DQ-012: impossible times become NULL. The row stays, because its
    -- play counts are valid and the day still counts as a listening day.
    CASE WHEN total_secs BETWEEN 0 AND 86400 THEN total_secs END AS total_secs,

    num_25,
    num_50,
    num_75,
    num_985,
    num_100,
    num_unq
FROM raw.user_logs
WHERE date >= 20161101                                        -- at least 90 days before both cutoffs
  AND msno IN (SELECT msno FROM stg.labels);                  -- labelled users only

-- Guarantees one row per user and day, and speeds up lookups by user.
ALTER TABLE stg.user_logs_daily ADD PRIMARY KEY (msno, log_date);

COMMIT;

ANALYZE stg.user_logs_daily;

-- ---- 2. Check: every row must show ok = t ----------------------------------
-- Compares with the same months in stg.user_logs_monthly. That table was already
-- checked against raw, so raw (43 GB) does not have to be read again.
\echo 'Checking stg.user_logs_daily ...'
WITH m AS (                                   -- expected: the same months, from the monthly table
    SELECT
        SUM(active_days)                                      AS user_days,
        SUM(active_days - valid_secs_days)                    AS secs_missing,
        SUM(num_25 + num_50 + num_75 + num_985 + num_100)     AS plays
    FROM stg.user_logs_monthly
    WHERE log_month >= DATE '2016-11-01'
),
d AS (                                        -- what the daily table actually contains
    SELECT
        COUNT(*)                                              AS user_days,
        COUNT(*) FILTER (WHERE total_secs IS NULL)            AS secs_missing,
        SUM((num_25 + num_50 + num_75 + num_985 + num_100)::bigint) AS plays
    FROM stg.user_logs_daily
)
SELECT
    c.check_name,
    c.expected,
    c.actual,
    c.expected = c.actual                                     AS ok
FROM m
CROSS JOIN d                                  -- m and d have one row each
CROSS JOIN LATERAL (VALUES                    -- turn the columns into one row per check
    (1, 'user-days',              m.user_days,    d.user_days),
    (2, 'listening time missing', m.secs_missing, d.secs_missing),
    (3, 'total song plays',       m.plays,        d.plays)
) AS c (check_no, check_name, expected, actual)
ORDER BY c.check_no;
