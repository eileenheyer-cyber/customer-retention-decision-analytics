# SQL

**Status: In Progress.** The `raw` and `stg` layers are built. The customer features in `mart` come next.

## Scripts

Run in this order from the repository root. Each `stg` script ends with a check table in which every row must show `ok = t`.

| Script | Builds |
|---|---|
| `01_create_raw_tables.sql` | Empty `raw` tables that mirror the CSV files |
| `02_load_raw_data.sql` | Loads the CSV files into `raw` |
| `03_stg_tables/01_stg_members.sql` | `stg.members`: one row per user |
| `03_stg_tables/02_stg_transactions.sql` | `stg.transactions`: one row per payment or cancellation, with the order of same-day payments (`txn_seq`) |
| `03_stg_tables/03_stg_labels.sql` | `stg.labels`: one row per user and cohort, with the feature cutoff |
| `03_stg_tables/04_stg_user_logs_monthly.sql` | `stg.user_logs_monthly`: listening per user and month, full history |
| `03_stg_tables/05_stg_user_logs_daily.sql` | `stg.user_logs_daily`: listening per user and day, November 2016 to February 2017 |
| `templates/data_overview.sql` | Reusable overview checks for a new dataset |

## What Belongs Here

- SQL scripts for creating database schemas/tables in PostgreSQL.
- Data extraction and transformation queries used to build the customer-level analytical dataset.
- Queries used to validate data quality (e.g., null checks, duplicate checks, referential integrity).
- Queries supporting exploratory analysis, where SQL is a more natural fit than Python.

## What Should Not Be Stored Here

- Database credentials, connection strings, or `.env` files (see repository `.gitignore`).
- Local database files (e.g., `.db`, `.sqlite` files) — these should never be committed.
- Large query result exports — save summarized outputs in `reports/` instead, not raw query dumps.

## Naming Conventions

- Prefix scripts by purpose and order of execution, e.g., `01_create_schema.sql`, `02_load_raw_data.sql`, `03_build_customer_features.sql`.
- Use lowercase, underscore-separated names.
- Group related queries into clearly named subfolders if the number of scripts grows large (e.g., `sql/etl/`, `sql/validation/`).