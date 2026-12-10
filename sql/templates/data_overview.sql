-- =============================================================================
-- Data overview: reusable query templates (PostgreSQL)
-- =============================================================================
-- Used by Step 1 of docs/ml_workflow.md. Each template answers one checklist
-- question and works on any dataset loaded into PostgreSQL.
--
-- How to use: copy one template into a notebook cell and replace every
-- {placeholder} by hand. Table and column names cannot be passed as query
-- parameters, so they are filled in manually, never built from user input.
--
-- Placeholders
--   {schema}        schema that holds the tables, e.g. raw
--   {table}         table to check, e.g. members
--   {key}           single-column key, e.g. msno
--   {key_cols}      comma-separated key columns, e.g. msno, transaction_date
--   {key_is_null}   NULL test for every key column,
--                   e.g. msno IS NULL OR transaction_date IS NULL
--   {date_expr}     expression that yields a DATE:
--                     native DATE column:      transaction_date
--                     YYYYMMDD integer column: to_date(transaction_date::text, 'YYYYMMDD')
--   {left_table}    table whose keys are looked up (e.g. the label table)
--   {right_table}   table they are looked up in (e.g. a feature table)
--   {label_col}     0/1 target column, e.g. is_churn
--   {table_a}, {table_b}   two tables to compare, e.g. two releases of the same table
--   {cutoff}        last date allowed for features, e.g. 2017-02-28
--
-- Large tables: T1 and T2 read only the system catalog and return instantly.
-- All other templates scan the table. On very large tables, run them once and
-- record the result in the data dictionary instead of re-running them.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- T1. Inventory: what tables exist and how big are they?
-- -----------------------------------------------------------------------------
-- Reads PostgreSQL's statistics instead of the tables, so it is fast even for
-- tables with hundreds of millions of rows. Row counts are estimates; run
-- ANALYZE first if the tables were loaded recently.
SELECT
    s.relname                                       AS table_name,
    s.n_live_tup                                    AS est_rows,      -- estimated row count
    pg_size_pretty(pg_total_relation_size(s.relid)) AS size_on_disk,  -- incl. indexes
    (SELECT COUNT(*)                                                  -- number of columns
       FROM information_schema.columns c
      WHERE c.table_schema = s.schemaname
        AND c.table_name   = s.relname)             AS n_columns
FROM pg_stat_user_tables s                          -- one row per user table
WHERE s.schemaname = '{schema}'
ORDER BY pg_total_relation_size(s.relid) DESC;      -- biggest tables first


-- -----------------------------------------------------------------------------
-- T2. Schema: what columns and types does each table have?
-- -----------------------------------------------------------------------------
-- One row per column. Look for dates stored as text or integers, IDs stored
-- as numbers, and categories stored as numeric codes.
SELECT
    table_name,
    ordinal_position AS pos,            -- column order within the table
    column_name,
    data_type,                          -- storage type in PostgreSQL
    is_nullable                         -- YES = NULLs are allowed
FROM information_schema.columns
WHERE table_schema = '{schema}'
ORDER BY table_name, ordinal_position;


-- -----------------------------------------------------------------------------
-- T3a. Grain: does the candidate key identify exactly one row?
-- -----------------------------------------------------------------------------
-- Expected result for a valid key: rows_with_null_key = 0 and duplicated_keys = 0.
-- GROUP BY ... HAVING COUNT(*) > 1 keeps only the key values that occur more
-- than once; the outer COUNT(*) counts how many such values there are.
-- Works for one key column or several ({key_cols}).
SELECT
    COUNT(*)                                     AS n_rows,              -- all rows
    COUNT(*) FILTER (WHERE {key_is_null})        AS rows_with_null_key,  -- rows missing part of the key
    (SELECT COUNT(*)
       FROM (SELECT {key_cols}
               FROM {schema}.{table}
              WHERE NOT ({key_is_null})                                  -- NULL keys are reported above
              GROUP BY {key_cols}
             HAVING COUNT(*) > 1) AS dup)        AS duplicated_keys      -- key values seen more than once
FROM {schema}.{table};


-- -----------------------------------------------------------------------------
-- T3b. Grain: show examples of duplicated keys
-- -----------------------------------------------------------------------------
-- Run this only if T3a found duplicates. Looking at the full rows shows whether
-- they are exact copies (a loading problem) or genuinely different records
-- (the grain is finer than assumed).
WITH dup_keys AS (                                -- key values that occur more than once
    SELECT {key_cols}
    FROM {schema}.{table}
    WHERE NOT ({key_is_null})
    GROUP BY {key_cols}
    HAVING COUNT(*) > 1
    LIMIT 5                                       -- a handful of examples is enough
)
SELECT t.*                                        -- every row for those keys
FROM {schema}.{table} t
JOIN dup_keys d USING ({key_cols})                -- USING joins on the columns with these names
ORDER BY {key_cols};


-- -----------------------------------------------------------------------------
-- T4. Time coverage: first date, last date and missing dates
-- -----------------------------------------------------------------------------
-- The CTE converts the date once, so the outer query works on a real DATE.
-- Note: to_date() raises an error on malformed integers (e.g. 0). If that
-- happens, the column has invalid values: a finding for Step 2 (data quality).
WITH dated AS (
    SELECT {date_expr} AS dt
    FROM {schema}.{table}
)
SELECT
    COUNT(*)                            AS n_rows,
    MIN(dt)                             AS first_date,
    MAX(dt)                             AS last_date,
    COUNT(*) FILTER (WHERE dt IS NULL)  AS missing_dates
FROM dated;


-- -----------------------------------------------------------------------------
-- T5. Time coverage: rows per month
-- -----------------------------------------------------------------------------
-- Reveals gaps, partial months and sudden jumps that MIN/MAX alone hide.
-- date_trunc('month', ...) cuts each date to the first day of its month.
SELECT
    date_trunc('month', {date_expr})::date AS month,     -- plain date, no time part
    COUNT(*)                               AS n_rows
FROM {schema}.{table}
GROUP BY month
ORDER BY month;                                          -- oldest first, read as a timeline


-- -----------------------------------------------------------------------------
-- T6a. Relationships: what share of keys in one table is found in another?
-- -----------------------------------------------------------------------------
-- Typical use: label table on the left, feature table on the right, to see how
-- many labelled entities have data. DISTINCT on both sides makes this a
-- key-level comparison, so repeated rows on either side do not inflate it.
WITH left_keys AS (
    SELECT DISTINCT {key} FROM {schema}.{left_table}  WHERE {key} IS NOT NULL
),
right_keys AS (
    SELECT DISTINCT {key} FROM {schema}.{right_table} WHERE {key} IS NOT NULL
)
SELECT
    COUNT(*)                                                AS left_keys,       -- all keys on the left
    COUNT(r.{key})                                          AS found_in_right,  -- NULL when no match, so not counted
    ROUND(100.0 * COUNT(r.{key}) / NULLIF(COUNT(*), 0), 1)  AS coverage_pct     -- NULLIF avoids division by zero
FROM left_keys l
LEFT JOIN right_keys r                                      -- keep every left key, match if possible
       ON r.{key} = l.{key};


-- -----------------------------------------------------------------------------
-- T6b. Relationships: how many rows per key (fan-out)?
-- -----------------------------------------------------------------------------
-- Shows what a join on {key} does to the row count: a median of 12 means each
-- key brings about 12 rows, so the table must be aggregated before joining.
WITH per_key AS (
    SELECT {key}, COUNT(*) AS n
    FROM {schema}.{table}
    WHERE {key} IS NOT NULL
    GROUP BY {key}
)
SELECT
    COUNT(*)                                            AS n_keys,
    MIN(n)                                              AS min_rows,
    percentile_cont(0.5) WITHIN GROUP (ORDER BY n)      AS median_rows,  -- middle value of n
    ROUND(AVG(n), 1)                                    AS avg_rows,
    MAX(n)                                              AS max_rows
FROM per_key;


-- -----------------------------------------------------------------------------
-- T7a. Labels: size and base rate of a 0/1 target
-- -----------------------------------------------------------------------------
-- AVG of a 0/1 column equals the share of 1s. AVG skips NULLs, so missing
-- labels are counted separately.
SELECT
    COUNT(*)                                    AS n_labelled,
    SUM({label_col})                            AS n_positive,
    ROUND(100.0 * AVG({label_col}), 1)          AS base_rate_pct,
    COUNT(*) FILTER (WHERE {label_col} IS NULL) AS missing_labels
FROM {schema}.{table};


-- -----------------------------------------------------------------------------
-- T7b. Labels: overlap between two label sets
-- -----------------------------------------------------------------------------
-- FULL OUTER JOIN keeps keys from both sides, so one query shows keys only in
-- A, only in B, and in both.
WITH a AS (SELECT DISTINCT {key} FROM {schema}.{table_a} WHERE {key} IS NOT NULL),
     b AS (SELECT DISTINCT {key} FROM {schema}.{table_b} WHERE {key} IS NOT NULL)
SELECT
    COUNT(*) FILTER (WHERE b.{key} IS NULL)                         AS only_in_a,
    COUNT(*) FILTER (WHERE a.{key} IS NULL)                         AS only_in_b,
    COUNT(*) FILTER (WHERE a.{key} IS NOT NULL AND b.{key} IS NOT NULL) AS in_both
FROM a
FULL OUTER JOIN b
       ON b.{key} = a.{key};


-- -----------------------------------------------------------------------------
-- T8a. Releases: are rows of table A exact copies of rows in table B?
-- -----------------------------------------------------------------------------
-- INTERSECT ALL returns rows that appear in both, matching every column, and
-- keeps repeats so duplicates are counted correctly. Both tables must have the
-- same columns in the same order (check with T2). Add a WHERE clause to the
-- first SELECT to compare only part of table A, e.g. rows before the cutoff.
WITH shared_rows AS (
    SELECT * FROM {schema}.{table_a}
    INTERSECT ALL
    SELECT * FROM {schema}.{table_b}
)
SELECT
    (SELECT COUNT(*) FROM {schema}.{table_a}) AS rows_in_a,
    (SELECT COUNT(*) FROM shared_rows)        AS also_in_b;


-- -----------------------------------------------------------------------------
-- T8b. Leakage: how many rows are dated after the feature cutoff?
-- -----------------------------------------------------------------------------
-- Rows after {cutoff} must not feed features. A non-zero count means the table
-- needs a date filter in feature SQL, or must be excluded (record it in the
-- decision log).
WITH dated AS (
    SELECT {date_expr} AS dt
    FROM {schema}.{table}
)
SELECT
    COUNT(*)                                          AS n_rows,
    COUNT(*) FILTER (WHERE dt <= DATE '{cutoff}')     AS rows_up_to_cutoff,
    COUNT(*) FILTER (WHERE dt >  DATE '{cutoff}')     AS rows_after_cutoff
FROM dated;
