-- ============================================================================
-- STG.TRANSACTIONS: cleaned payments and cancellations
-- ============================================================================
-- File:      sql/03_stg_tables/02_stg_transactions.sql
-- One row:   one payment or cancellation
-- Rules:     DQ-006 missing plan details, DQ-009 placeholder expiry dates,
--            DQ-010 exact duplicates, D-005 order of same-day transactions
--            (DQ-xxx: issue log in eda/02_data_quality.ipynb, D-xxx: docs/decision_log.md)
-- Runtime:   about 4 to 7 minutes (removes duplicates from and sorts 21.5M rows)
--
-- Run from the repository root:
--   psql -h localhost -U kkbox_loader -d kkbox_retention -f sql/03_stg_tables/02_stg_transactions.sql
--
-- The table is dropped and rebuilt, so the script is safe to re-run.
-- ============================================================================

\set ON_ERROR_STOP on
\timing on

-- ---- 1. Build -------------------------------------------------------------
\echo 'Building stg.transactions ...'

BEGIN;

-- More memory for the large sort and the index build, so less is written to disk.
-- SET LOCAL applies to this transaction only.
SET LOCAL work_mem = '512MB';
SET LOCAL maintenance_work_mem = '1GB';

DROP TABLE IF EXISTS stg.transactions;

CREATE TABLE stg.transactions AS
WITH deduplicated AS (
    -- DQ-010: DISTINCT compares all 9 columns and keeps one row per set of copies.
    SELECT DISTINCT
        msno, payment_method_id, payment_plan_days, plan_list_price,
        actual_amount_paid, is_auto_renew, transaction_date,
        membership_expire_date, is_cancel
    FROM raw.transactions
),
flagged AS (
    SELECT
        *,

        -- DQ-006: the plan was not recorded. A list price of 0 counts only if the user
        -- paid something. Rows with paid = 0 and a real list price are free months.
        (payment_plan_days = 0
         OR (plan_list_price = 0 AND actual_amount_paid > 0))    AS is_plan_missing,

        -- DQ-009: dates before 2000 (e.g. 19700101) are placeholders.
        (membership_expire_date < 20000101)                      AS is_expiry_placeholder,

        -- D-005: number each user's rows from oldest (1) to latest, in the order the
        -- label was built with. This must use the raw values: the plan signature needs
        -- the zeros that are set to NULL below.
        ROW_NUMBER() OVER (
            PARTITION BY msno
            ORDER BY
                transaction_date,                                -- earlier day first
                (plan_list_price::text || payment_plan_days::text
                 || payment_method_id::text) COLLATE "C" DESC,   -- plan signature: largest first
                is_cancel,                                       -- same plan: payment, then cancellation
                CASE WHEN is_cancel = 1
                     THEN -membership_expire_date                -- cancellations: earliest expiry last
                     ELSE  membership_expire_date END,           -- payments: latest expiry last
                -- Not part of D-005: breaks remaining ties, so every run gives the same numbers.
                plan_list_price, payment_plan_days, actual_amount_paid, is_auto_renew
        )                                                        AS txn_seq
    FROM deduplicated
)
SELECT
    msno,
    txn_seq::int                                                 AS txn_seq,
    TO_DATE(transaction_date::text, 'YYYYMMDD')                  AS transaction_date,

    -- CASE without ELSE returns NULL, so unrecorded values become missing.
    CASE WHEN NOT is_expiry_placeholder
         THEN TO_DATE(membership_expire_date::text, 'YYYYMMDD') END
                                                                 AS membership_expire_date,
    payment_method_id,
    CASE WHEN NOT is_plan_missing THEN payment_plan_days END     AS payment_plan_days,
    CASE WHEN NOT is_plan_missing THEN plan_list_price END       AS plan_list_price,
    actual_amount_paid,
    is_auto_renew,
    is_cancel,
    is_plan_missing::int                                         AS plan_details_missing,
    is_expiry_placeholder::int                                   AS expire_date_placeholder
FROM flagged;

-- The user's latest transaction up to a cutoff is the row with the highest txn_seq among
-- rows with transaction_date <= cutoff. Later rows never change the earlier numbers,
-- so the same column works for every cutoff.
ALTER TABLE stg.transactions ADD PRIMARY KEY (msno, txn_seq);

COMMIT;

ANALYZE stg.transactions;

-- ---- 2. Check: every row must show ok = t ----------------------------------
-- The expected values are counted from raw, after removing exact duplicates.
\echo 'Checking stg.transactions ...'
WITH r AS (                                   -- what raw says the result should be
    SELECT
        COUNT(*)                                             AS n_rows,
        COUNT(*) FILTER (WHERE payment_plan_days = 0
            OR (plan_list_price = 0 AND actual_amount_paid > 0)) AS plan_missing,
        COUNT(*) FILTER (WHERE membership_expire_date < 20000101) AS expiry_missing,
        SUM(actual_amount_paid)                              AS total_paid
    FROM (SELECT DISTINCT * FROM raw.transactions) AS d
),
s AS (                                        -- what stg actually contains
    SELECT
        COUNT(*)                                             AS n_rows,
        COUNT(*) FILTER (WHERE payment_plan_days IS NULL
                           AND plan_list_price IS NULL
                           AND plan_details_missing = 1)     AS plan_missing,
        COUNT(*) FILTER (WHERE membership_expire_date IS NULL
                           AND expire_date_placeholder = 1)  AS expiry_missing,
        SUM(actual_amount_paid)                              AS total_paid
    FROM stg.transactions
)
SELECT
    c.check_name,
    c.expected,
    c.actual,
    c.expected = c.actual                                    AS ok
FROM r
CROSS JOIN s                                  -- r and s have one row each
CROSS JOIN LATERAL (VALUES                    -- turn the columns into one row per check
    (1, 'rows without duplicates', r.n_rows,         s.n_rows),
    (2, 'plan details missing',    r.plan_missing,   s.plan_missing),
    (3, 'expiry date missing',     r.expiry_missing, s.expiry_missing),
    (4, 'total amount paid',       r.total_paid,     s.total_paid)
) AS c (check_no, check_name, expected, actual)
ORDER BY c.check_no;
