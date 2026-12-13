-- ============================================================================
-- STG.LABELS: churn labels of both cohorts
-- ============================================================================
-- File:      sql/03_stg_tables/03_stg_labels.sql
-- One row:   one user in one cohort (most users appear in both)
-- Rules:     D-001 cohorts and cutoffs, D-007 official churn label
--            (D-xxx: docs/decision_log.md)
-- Not here:  is_eligible (D-006) and is_churn_rebuilt (D-007) need the payment
--            history and are added in mart.
-- Runtime:   under 1 minute
--
-- Run from the repository root:
--   psql -h localhost -U kkbox_loader -d kkbox_retention -f sql/03_stg_tables/03_stg_labels.sql
--
-- The table is dropped and rebuilt, so the script is safe to re-run.
-- ============================================================================

\set ON_ERROR_STOP on
\timing on

-- ---- 1. Build -------------------------------------------------------------
\echo 'Building stg.labels ...'

-- One transaction: if any step fails, the previous version of the table stays in place.
BEGIN;

DROP TABLE IF EXISTS stg.labels;

-- Both label files go into one table, with each cohort's dates stored next to its users.
-- Feature SQL joins this table and filters on feature_cutoff, so the same code
-- builds both cohorts and no cutoff date is typed in twice.
CREATE TABLE stg.labels AS
SELECT
    msno,
    'train'                  AS cohort,              -- model fitting
    DATE '2017-01-31'        AS feature_cutoff,      -- last day that features may use
    DATE '2017-02-01'        AS label_month,         -- memberships expiring in this month
    is_churn
FROM raw.train
UNION ALL                                            -- ALL: users in both cohorts stay twice
SELECT
    msno,
    'test',                                          -- out-of-time test
    DATE '2017-02-28',
    DATE '2017-03-01',
    is_churn
FROM raw.train_v2;

-- Guarantees that a user appears at most once per cohort.
ALTER TABLE stg.labels ADD PRIMARY KEY (msno, cohort);

-- Guarantees that the label is never missing and only 0 or 1.
ALTER TABLE stg.labels ALTER COLUMN is_churn SET NOT NULL;
ALTER TABLE stg.labels ADD CHECK (is_churn IN (0, 1));

COMMIT;

-- Refresh table statistics so the query planner knows the new table.
ANALYZE stg.labels;

-- ---- 2. Check: every row must show ok = t ----------------------------------
\echo 'Checking stg.labels ...'
WITH r AS (                                          -- what raw says the result should be
    SELECT 'train' AS cohort, COUNT(*) AS users, SUM(is_churn) AS churners FROM raw.train
    UNION ALL
    SELECT 'test',            COUNT(*),          SUM(is_churn)             FROM raw.train_v2
),
s AS (                                               -- what stg actually contains
    SELECT cohort, COUNT(*) AS users, SUM(is_churn) AS churners
    FROM stg.labels
    GROUP BY cohort
)
SELECT
    r.cohort,
    r.users                                               AS users_expected,
    s.users                                               AS users_actual,
    r.churners                                            AS churners_expected,
    s.churners                                            AS churners_actual,
    ROUND(100.0 * s.churners / s.users, 2)                AS churn_rate_pct,
    -- IS NOT DISTINCT FROM also works with NULL: a cohort missing in stg gives f, not an empty cell
    (r.users, r.churners) IS NOT DISTINCT FROM (s.users, s.churners) AS ok
FROM r
LEFT JOIN s USING (cohort)
ORDER BY r.cohort DESC;                              -- train first
