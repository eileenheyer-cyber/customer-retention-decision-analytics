# Data Quality & Profiling Report
## KKBox Churn Prediction: Data Audit

**Project:** Customer Retention Decision Analytics (KKBox Churn Prediction Challenge, WSDM Cup 2018)
**Report version:** 0.9
**Author:** Yuanyuan Zhang
**Date:** 2026-12-12
**Status:** Profiling complete; cleaning rules still to be implemented in `stg`
**Data snapshot:** Kaggle competition files, loaded into PostgreSQL (`kkbox_retention`, schema `raw`) on 2026-10-13

---

## 1. Executive Summary

This report assesses whether the KKBox data can support a churn model and the retention decision built on it. It covers structure, completeness, uniqueness, validity, consistency, referential integrity, temporal integrity and leakage, and the integrity of the churn label itself.

**The data can be used, but not at face value.** No key or date is missing and every table has its expected grain. Most suspicious values turned out to be hidden missing values or real business events rather than errors, and each has a treatment. The main risk was the label: 11% of training users do not fit the organisers' own selection rule. These users are now explained and left out of the model (D-006). Among the remaining users, the two label files treat early renewals differently; the effect is measured with a sensitivity check (D-007).

### Overall Assessment

| Dimension | Status | Summary |
|---|---|---|
| Completeness | Warning | No technical NULLs in transactions or listening logs, but hidden missing values are large: 48% of labelled users have an empty profile (`bd = 0`, no gender), 11% have no profile, and 31% have transactions without recorded plan details. |
| Uniqueness | Pass | All user-level keys are unique. Exact duplicate transactions: 3,339 rows (0.015%). |
| Validity | Pass | Impossible values are rare and handled: ages outside 10–80 (0.09% of training users), placeholder expiry dates (1,778 rows), impossible listening times (about 1 row in 2,000). |
| Consistency | Warning | Same-day transactions need a fixed order (94.5% of 256,003 groups are order-sensitive). `transactions_v2` holds pre-cutoff payments missing from `transactions`. |
| Referential integrity | Warning | 11.7% (training) and 11.3% (test) of labelled users have no member profile; 99.7–99.8% have payment history before their cutoff. |
| Temporal integrity | Pass | Feature tables end exactly at the feature cutoff; outcome-month data is excluded from features. `members` is a later snapshot (stated limitation). |
| ML readiness | Warning | The organisers' rule for selecting users reproduces 97.6% of the test cohort and 88.8% of the training cohort. The model uses only the users who fit the rule (D-006). The churn label agrees with the published rule for 98.3% (training) and 95.2% (test) of them, but many labelled churners had paid in time (D-007). |

**Key findings**

1. **11% of training users are not about to expire** (`train`). The published recipe selects users whose last expiry falls in the label month. It matches 97.6% of the March (test) cohort but only 88.8% of the February (training) cohort. Of the 111,454 other training users, 81% had already extended their membership before the cutoff and 17% had already expired. The model covers only users whose membership is about to end (D-006).
2. **The two churn labels are not fully consistent** (`train`, `train_v2`). Users who renewed early, before their expiry date, are labelled churn in 88.1% of cases in training but 15.4% in test. They make up about 18% of the training churners. The official label is kept, and a rebuilt training label is used as a sensitivity check (D-007).
3. **Missing values are informative, not random** (`members`, `transactions`). Empty profiles churn at about half the rate of complete ones, and users with unrecorded plan details churn about 45% less. Both are kept as flags instead of being dropped or imputed.
4. **"Impossible" values were mostly misread semantics** (`transactions`). 96.8% of rows with an expiry before the transaction date are cancellations, and almost all "payments above list price" are a missing list price (only 154 real cases). This changes how features are built: a user's last expiry is the expiry of their latest transaction, not the maximum date.

**Recommendation:** Proceed after remediation. The cleaning rules are defined (Section 14) and are implemented in the `stg` layer before modelling.

---

## 2. Scope and Dataset Inventory

| Dataset | Rows | Columns | Intended Grain | Primary / Candidate Key | Role (D-001, D-002) |
|---|---:|---:|---|---|---|
| `train` | 992,931 | 2 | One row per user, February 2017 cohort | `msno` | Training labels |
| `train_v2` | 970,960 | 2 | One row per user, March 2017 cohort | `msno` | Test labels |
| `members` | 6,769,473 | 6 | One row per member | `msno` | Features |
| `transactions` | 21,547,746 | 9 | One row per payment event | None unique (`msno` + `transaction_date` repeats) | Features |
| `transactions_v2` | 1,431,009 | 9 | One row per payment event | None unique | Sensitivity check only |
| `user_logs` | 392,106,543 | 9 | One row per user and day | `msno` + `date` | Features (aggregated in SQL) |
| `user_logs_v2` | 18,396,362 | 9 | One row per user and day | `msno` + `date` | Not used (outcome month) |

The competition has no songs table and no labelled submission set; only the tables above are in scope.

### Data lineage

- **Source:** Kaggle, KKBox's Churn Prediction Challenge (data cannot be redistributed; download with `scripts/download_data.sh`)
- **Raw data location:** `data/raw/` (git-ignored), loaded unchanged into PostgreSQL schema `raw`
- **Label definition:** organisers' code `data/raw/WSDMChurnLabeller.scala`
- **Profiling environment:** PostgreSQL (all aggregation in SQL; `user_logs` never loaded into pandas), Python with pandas and SQLAlchemy
- **Evidence:** `eda/01_data_overview.ipynb` (structure, grain, coverage) and `eda/02_data_quality.ipynb` (Checks 1–7)

---

## 3. Profiling Methodology

1. **Structural profiling:** row counts, column types and candidate keys (notebook 01).
2. **Statistical profiling:** missing rates, category shares, percentiles and extremes.
3. **Rule-based validation:** domain rules such as valid age range, expiry after transaction, listening time at most 24 hours a day.
4. **Relational validation:** coverage of labelled users in the feature tables, and grain checks before joins.
5. **Temporal validation:** date coverage against the feature cutoffs, and leakage checks.
6. **Label integrity:** rebuilding the labelled population from the organisers' recipe.

Three principles guided the checks:

- **Measure on the labelled population, per cohort.** A problem in 5% of a table can affect 0% or 30% of the users the model learns from. Every issue is sized for the training cohort (February, cutoff 2017-01-31) and the test cohort (March, cutoff 2017-02-28).
- **Size each issue as share × churn difference.** A problem is treated in proportion to how many labelled users it affects and how differently they churn.
- **Large tables are explored on a random user sample.** `user_logs` is profiled on the users whose hashed `msno` starts with `a` (about 1/64 of users, 6.1M rows, all rows per user). Exact counts are recorded when the `stg` layer processes the full table.

---

## 4. Schema and Data Type Validation

### 4.1 Schema overview

| Dataset | Column | Observed Type | Expected Type | Validation | Notes |
|---|---|---|---|---|---|
| all | `msno` | text | String identifier | Pass | Hashed 44-character ID; join key only |
| `members` | `registration_init_time` | integer (`YYYYMMDD`) | Date | Pass | Converted to `DATE` in `stg`; no invalid values |
| `members` | `bd` | integer | Age in years | Warning | `0` is a placeholder; values from −3,152 to 2,016 (DQ-001, DQ-002) |
| `transactions` | `transaction_date` | integer (`YYYYMMDD`) | Date | Pass | No missing or invalid values |
| `transactions` | `membership_expire_date` | integer (`YYYYMMDD`) | Date | Warning | 1,778 placeholder dates before 2000 (DQ-009) |
| `user_logs` | `date` | integer (`YYYYMMDD`) | Date | Pass | No missing or invalid values |
| `user_logs` | `total_secs` | double precision | Seconds, 0–86,400 | Warning | Negative and above-24-hour values (DQ-011, DQ-012) |
| `train`, `train_v2` | `is_churn` | smallint | Binary 0/1 | Pass | Only 0 and 1, no NULLs; churn rates 6.39% and 8.99% |

### 4.2 Schema checks

- [x] Expected columns are present in every table.
- [x] No unexpected columns.
- [x] Identifier columns are text, not numeric. Code columns (`city`, `registered_via`, `payment_method_id`) are numeric but are used as categories only.
- [x] Date fields share one format (`YYYYMMDD` integers) and are converted to `DATE` in `stg`.
- [x] Numeric ranges checked (Section 7).
- [x] Target column is binary: only 0 and 1 (929,460 / 63,471 in training, 883,630 / 87,330 in test).

---

## 5. Completeness: Missing Values

### 5.1 Missing-value summary

All 46 raw columns are nullable, but technical NULLs are rare. The real completeness problems are placeholders that look like values.

| Dataset | Column | Missing (incl. placeholders) | Scope | Severity | Recommended Action |
|---|---|---:|---|---|---|
| `members` | `bd`, `gender` (empty profile) | 47.9% / 47.6% | Labelled users, train / test | High | `bd` → NULL, gender "unknown", flag `empty_profile` |
| `members` | whole profile | 11.7% / 11.3% | Labelled users without a profile | Medium | Profile features missing, flag `has_profile` |
| `transactions` | `payment_plan_days`, `plan_list_price` | 870,124 rows (4.04%); 31.0% / 30.5% of labelled users | Rows / users | High | → NULL, flag `plan_details_missing` |
| `transactions` | `membership_expire_date` | 1,778 rows (0.01%) | Rows | Medium | → NULL, flag `expire_date_placeholder` |
| `user_logs` | `total_secs` (invalid values) | 0.048% of rows | 1/64 user sample | Low | → NULL, keep the row |
| `transactions`, `user_logs` | any column | 0 NULLs | All rows / sample | — | None |

### 5.2 Missingness analysis

Missing values in this data are **not missing at random**:

- **Empty profiles** churn at 4.66% vs 8.74% for complete profiles (training) and come with `city = 1` in 92.5% of cases. They probably reflect how users registered (registration channel 7, 55% of users, also churns at about 3%; to be confirmed in EDA). Treated as informative missingness (MAR or MNAR).
- **Unrecorded plan details** affect users who churn at 4.03% vs 7.45%. *Hypothesis:* one payment channel does not record plan details; to be checked with `payment_method_id`.
- **Missing profiles** (no `members` row) churn at 5.02% vs 6.39% overall.

### 5.3 Completeness checks

- [x] Missing values quantified by column, including hidden placeholders.
- [x] No missing identifiers (`msno`) in any table.
- [x] Missingness compared across churners and non-churners.
- [x] Treatments documented (D-003, D-004).
- [x] No missing value is converted into a misleading default; placeholders are turned into NULL plus a flag.

---

## 6. Uniqueness and Duplicate Records

### 6.1 Key uniqueness

| Dataset | Candidate Key | Duplicate Key Count | Duplicate Rate | Action |
|---|---|---:|---:|---|
| `members` | `msno` | 0 | 0% | None |
| `train` | `msno` | 0 | 0% | None |
| `train_v2` | `msno` | 0 | 0% | None |
| `user_logs` | `msno` + `date` | 0 | 0% | None (1/64 user sample; full check in `stg`) |
| `user_logs_v2` | `msno` + `date` | 0 | 0% | None |
| `transactions` | `msno` + `transaction_date` | 256,003 user-days | 1.2% of rows | Legitimate repeated events; fixed ordering rule (D-005) |

### 6.2 Duplicate analysis

- **Exact duplicate rows:** 3,339 extra copies in 3,222 sets in `transactions` (0.015%), affecting 2,792 training and 2,630 test users. Without a transaction ID, copies cannot be told apart from two identical real payments; the effect is at most one extra transaction for 0.3% of users. Treatment: keep one row per set. `transactions_v2` has no exact duplicates.
- **Repeated business keys:** the 256,003 same-day groups are mostly a payment plus a cancellation (69%) or several payments (31%). They are real events, not duplicates.
- **Legitimate repetition:** several transactions per user and one log row per user and day are the expected grain.

---

## 7. Validity and Domain Rules

### 7.1 Rule-based checks

| Field | Rule | Invalid Count | Severity | Action |
|---|---|---:|---|---|
| `is_churn` | 0 or 1 | 0 | Critical | None needed |
| date fields | Valid `YYYYMMDD` date, not missing | 0 (notebook 01) | High | None |
| `members.bd` | Age 10–80 (range set on training data) | 866 training users (0.09%) | Low | → NULL |
| `members` category codes | Known codes only | 0 among labelled users | Medium | None |
| `transactions.membership_expire_date` | On or after 2000-01-01 | 1,778 rows | Medium | → NULL plus flag |
| `transactions.membership_expire_date` | Not before the transaction date, unless a cancellation | 4,930 non-cancellations (0.02%) | Low | Keep; stated as unexplained |
| `transactions.actual_amount_paid` | Not above the list price | 154 real cases (857,422 apparent) | Low | Keep; apparent cases are a missing list price (DQ-006) |
| `user_logs.total_secs` | 0–86,400 seconds | 909 negative, 2,048 above 24 h (sample) | Low | → NULL |
| `user_logs.num_*`, `num_unq` | Non-negative; unique songs ≤ total plays | 0 | Medium | None |

### 7.2 Outlier review

- [x] Numeric distributions inspected (percentiles and extremes).
- [x] Extreme values reviewed against domain logic. The minimum `total_secs`, −9,223,372,036,854,596, is −2⁶³ (the smallest 64-bit integer) divided by 1,000: a system value, probably an overflow in milliseconds converted to seconds, not a measurement.
- [x] Encoding errors identified: placeholders (`bd = 0`, expiry `1970-01-01`), overflow values, missing list prices stored as `0`.
- [x] Valid rare observations kept: up to 8,725 plays a day (p99.9: 357) is extreme but not impossible, so it is capped in feature engineering with a threshold learned on training data, not deleted.

---

## 8. Consistency and Standardization

| Check | Result | Notes |
|---|---|---|
| Date formats standardized | Pass | All dates are `YYYYMMDD` integers; converted to `DATE` in `stg` |
| Categorical labels normalized | Pass | `gender` only `male`, `female` or missing; numeric codes are anonymised labels without published meaning |
| Identifier formats consistent | Pass | `msno` is the same hashed ID in every table |
| Units and scales documented | Pass | Prices in NTD, listening time in seconds (`docs/data_dictionary.md`) |
| Conflicting attributes for the same entity | Warning | 7,249 user-days appear in both `transactions` and `transactions_v2` with different values; v2 is kept out of the main features (D-002) |
| Event semantics | Warning | `is_cancel = 1` ends access immediately in about 70% of cancellations and at the end of the paid period in about 30% |

---

## 9. Referential Integrity

Coverage was measured from the labelled users, the population the model learns from.

| Child Dataset | Child Key | Parent Dataset | Parent Key | Coverage | Missing |
|---|---|---|---|---:|---:|
| `train` | `msno` | `members` | `msno` | 88.3% | 115,770 users |
| `train_v2` | `msno` | `members` | `msno` | 88.7% | 109,993 users |
| `train` | `msno` | `transactions` (before cutoff) | `msno` | 99.8% | 2,097 users |
| `train_v2` | `msno` | `transactions` (before cutoff) | `msno` | 99.7% | 2,527 users |

Missing profiles are handled as missing features with a flag (D-003). Orphan rates in the other direction (transaction or log rows whose user has no profile) are not needed for the user-level model and are recorded when the `stg` layer is built.

### Referential integrity checks

- [x] Foreign-key-like relationships identified (`msno` in every table).
- [x] Coverage of labelled users measured.
- [x] Users without a profile or payment history investigated and treated.
- [x] Join behavior documented (Section 10).

---

## 10. Grain and Join-Cardinality Audit

| Dataset | Grain | Key | Join to labels | Fan-out |
|---|---|---|---|---:|
| `train`, `train_v2` | One row per user | `msno` | Base of the feature table | 1.0 |
| `members` | One row per member | `msno` | Direct one-to-one join | 1.0 |
| `transactions` | One row per payment event | No unique key | Aggregated to one row per user before joining | 1.0 after aggregation |
| `user_logs` | One row per user and day | `msno` + `date` | Aggregated in SQL to one row per user before joining | 1.0 after aggregation |

The modelling table (`mart`) has one row per **user and cohort**: 881,701 users appear in both cohorts and get one row each, with features up to that cohort's cutoff.

- [x] Grain documented for every table.
- [x] Join keys validated (`msno` unique in `members`, `train`, `train_v2`).
- [x] Aggregation before joining defined for the event tables.
- [ ] Row counts before and after joins verified on the built feature table (when `mart` is built).

---

## 11. Temporal Integrity and Leakage Audit

### Leakage checks

- [x] Feature windows end at the cohort's cutoff (2017-01-31 for training, 2017-02-28 for test).
- [x] Outcome-month data is excluded from features: `user_logs_v2` and the March rows of `transactions_v2` contain the renewals that define the label (D-001).
- [x] Pre-cutoff rows of `transactions_v2` are excluded from the main features, because they are linked to the outcome (users with them churn at 16.0% vs 8.3%). Label reconstruction confirms the organisers did not use them (adding them lowers the match from 86.04% to 85.71%). Tested as a sensitivity check (D-002).
- [x] Target construction documented from the organisers' code.
- [x] Training precedes test in time (out-of-time validation, D-001).
- [x] User overlap reviewed: 90.8% of test users also appear in training; results are also reported for new users.
- [x] **Known limitation:** `members` is a snapshot from about April 2017. Profile fields, including profile completeness, may reflect the state after the cutoff. Registration dates after the cutoff are handled in D-003; reliance on the `empty_profile` flag is checked in modelling.

### Temporal coverage

| Dataset | Minimum Date | Maximum Date | Gaps / Anomalies | Notes |
|---|---|---|---|---|
| `transactions` | 2015-01-01 | 2017-02-28 | None | Ends exactly at the test cutoff; volume grows from 0.58M to about 1.0M payments a month |
| `user_logs` | 2015-01-01 | 2017-02-28 | None | Ends exactly at the test cutoff |
| `transactions_v2` | 2015-01-01 | 2017-03-31 | 74.8% of rows in March 2017; dip in January 2016 | Not in main features |
| `user_logs_v2` | 2017-03-01 | 2017-03-31 | None | Outcome month only; not used |
| `members.registration_init_time` | 2004-03-26 | 2017-04-29 | Dates after both cutoffs | Later snapshot (D-003) |
| `train` target | Expiries in February 2017 | | | Renewal window to end of March |
| `train_v2` target | Expiries in March 2017 | | | Renewal window to end of April |

---

## 12. Machine-Learning Readiness

| Check | Status | Evidence / Notes |
|---|---|---|
| Target is binary and valid | Pass | Only 0 and 1 in both label tables |
| Target distribution measured | Pass | 6.39% (training) and 8.99% (test): strong imbalance, rising base rate (calibration checked on the test month) |
| Target reproducible from the source | Warning | Selection of users: test cohort 97.6%, training cohort 88.8%; only matching users are modelled (D-006). Churn label: agrees with the published rule for 98.3% (training) and 95.2% (test) of eligible users, with a known gap for early renewals (DQ-019, D-007) |
| Feature availability at prediction time verified | Pass | All features use data up to the cohort's cutoff |
| Missing-value strategy defined | Pass | NULL plus flag, never silent defaults (D-003, D-004) |
| Categorical encoding strategy defined | Pass | Anonymised codes used as categories; rare categories grouped into "other" with a threshold from training data |
| Train/validation split respects time | Pass | Train on February, test on March (D-001) |
| Evaluation metrics confirmed | Pass | ROC-AUC, PR-AUC, log loss and calibration; out-of-time check on March |
| Reproducible preprocessing pipeline | In progress | Cleaning rules defined here; implemented in the `stg` SQL layer next |

Thresholds learned from data (age range, rare-category cutoff, outlier caps) are computed on the training cohort only and applied unchanged to the test cohort.

---

## 13. Data Quality KPIs

| KPI | Definition and scope | Result |
|---|---|---:|
| Technical completeness | Rows without NULL / all rows, `transactions` | 100% |
| Hidden missingness | Labelled users with an empty profile / labelled users, training | 47.9% |
| Key uniqueness | Unique `msno` / rows, `members`, `train`, `train_v2` | 100% |
| Exact duplicate rate | Extra identical rows / rows, `transactions` | 0.015% |
| Validity, listening time | Rows with 0 ≤ `total_secs` ≤ 86,400 / rows, `user_logs` 1/64 sample | 99.95% |
| Validity, expiry dates | Rows with expiry on or after 2000 / rows, `transactions` | 99.99% |
| Profile coverage | Labelled users with a `members` row / labelled users, training | 88.3% |
| Payment-history coverage | Labelled users with a payment before the cutoff / labelled users, training | 99.8% |
| Cohort reproducibility | Labelled users selected by the published recipe / labelled users, test / training | 97.6% / 88.8% |

A single overall score would hide the most important result: the rare invalid values barely matter, while the hidden missingness and the mixed training cohort matter a lot.

---

## 14. Findings and Remediation Log

| ID | Finding | Dataset / Column | Severity | Impact | Fix | Where | Status |
|---|---|---|---|---|---|---|---|
| DQ-001 | Empty profile: `bd = 0` and no gender (92.5% also have `city = 1`) | `members` | High | 48% of labelled users; churn 4.66% vs 8.74% | `bd` → NULL, gender "unknown", flag `empty_profile` | `stg` | Decided |
| DQ-002 | Age outside 10–80 | `members.bd` | Low | 866 training users (0.09%) | → NULL | `stg` | Decided |
| DQ-003 | No member profile | `members` | Medium | 11.7% / 11.3% of labelled users | Missing features, flag `has_profile` (D-003) | features | Decided |
| DQ-004 | Registration after the cutoff | `members.registration_init_time` | Low | 975 / 1,057 users | Tenure missing, flag `reg_after_cutoff` (D-003) | features | Decided |
| DQ-005 | Rare categories (cities 19, 20) | `members.city` | Low | <0.1% each | Group into "other" | features | Decided |
| DQ-006 | Plan details not recorded (0-day plan, list price 0 with payment) | `transactions` | High | 31% of labelled users; churn 4.03% vs 7.45%; fake negative discounts | → NULL, flag `plan_details_missing` (D-004) | `stg` | Decided |
| DQ-007 | Real overpayments | `transactions.actual_amount_paid` | Low | 154 rows | Keep | — | Decided |
| DQ-008 | Free months (paid 0, real list price) | `transactions.actual_amount_paid` | Low | 4.6% of users; churn 7.00% vs 6.36% | Keep; candidate feature | — | Decided |
| DQ-009 | Placeholder expiry dates (before 2000) | `transactions.membership_expire_date` | Medium | 153 / 282 users; churn 22.22% / 55.67% | → NULL, flag `expire_date_placeholder` (D-004) | `stg` | Decided |
| DQ-010 | Exact duplicate rows | `transactions` | Low | 3,339 rows (0.015%) | Keep one per set | `stg` | Decided |
| DQ-011 | Negative listening time (min −2⁶³ / 1,000) | `user_logs.total_secs` | Low | 0.015% of rows (sample) | → NULL, keep row | `stg` | Decided |
| DQ-012 | Listening time above 24 hours | `user_logs.total_secs` | Low | 0.033% of rows (sample) | → NULL, keep row | `stg` | Decided |
| DQ-013 | Extreme play counts | `user_logs.num_*` | Low | Max 8,725 a day | Cap with training threshold | features | Decided |
| DQ-014 | Expiry before transaction date = cancellations | `transactions` | High | 151,882 rows; wrong last-expiry features if misread | Last expiry = expiry of latest transaction | features | Decided |
| DQ-015 | Non-cancellations with expiry on or before the transaction date | `transactions` | Low | 20,986 rows (0.1%) | Keep; stated as unexplained | — | Decided |
| DQ-016 | Several transactions on the same day | `transactions` | High | 256,003 user-days; order changes the last expiry in 94.5% | Organisers' ordering rule (D-005) | features | Decided |
| DQ-017 | Training users who do not fit the published selection rule | `train` | Critical | 111,454 users (11.2%): 90,602 extended before the cutoff, 18,737 already expired, 2,097 without payments, 18 other | Model only users whose last expiry falls in the label month, flag `is_eligible` (D-006) | `mart` | Decided |
| DQ-018 | Test users who do not fit the rule, and users who fit it but have no label | `train_v2` | Medium | 23,777 users (2.4%), churn 45.72%; 32,736 users without a label | Same rule (D-006); results on all labelled test users as a sensitivity check; unlabelled users stated as a limitation | `mart` | Decided |
| DQ-019 | Churn label differs from the published rule; early renewals are labelled differently in the two cohorts | `train`, `train_v2` (`is_churn`) | Critical | 14,460 of 50,676 training churners (28.5%) and 36,077 of 76,458 test churners (47.2%) had paid in time; churn of early payers 88.1% vs 15.4% | Keep the official label; rebuilt training label as a sensitivity check; unexplained part stated as a limitation (D-007) | labels | Accepted |

### Severity definitions

- **Critical:** may invalidate labels, create leakage, or materially corrupt the analytical dataset.
- **High:** may substantially bias features, joins, or model evaluation.
- **Medium:** affects selected fields or subsets; requires documented treatment.
- **Low:** minor issue with limited analytical impact.

---

## 15. Acceptance Criteria

The data may proceed to feature engineering when:

- [x] Critical issues are resolved or explicitly accepted. *DQ-017 decided (D-006), DQ-019 accepted with a sensitivity check (D-007).*
- [x] Target definition and prediction horizon are documented.
- [x] Dataset grain and candidate keys are verified.
- [x] Join cardinality is defined (aggregation before joining).
- [x] Temporal leakage checks pass.
- [x] Missingness and invalid-value handling are documented.
- [x] Profiling code is reproducible (notebooks 01 and 02, run top to bottom with saved outputs).
- [x] Raw data remains unchanged (`raw` schema is never modified).
- [ ] Cleaned and derived datasets can be regenerated. *`stg` SQL to be written.*

**Decision:** Approved with conditions: implement the `stg` cleaning rules before modelling.

---

## 16. Reproducing the Profiling

All checks run in PostgreSQL from the notebooks; only aggregated results reach pandas. Example from Check 2, sizing suspicious transaction values in one scan:

```sql
SELECT
    COUNT(*)                                                     AS total_rows,
    COUNT(*) FILTER (WHERE payment_plan_days = 0)                AS plan_days_zero,
    COUNT(*) FILTER (WHERE plan_list_price = 0)                  AS list_price_zero,
    COUNT(*) FILTER (WHERE actual_amount_paid > plan_list_price) AS paid_above_list,
    COUNT(*) FILTER (WHERE membership_expire_date < 20000101)    AS expire_before_2000
FROM raw.transactions;
```

To reproduce: download the data (`scripts/download_data.sh`), load it (`sql/01_create_raw_tables.sql`, `sql/02_load_raw_data.sql`), then run `eda/01_data_overview.ipynb` and `eda/02_data_quality.ipynb`.

---

## 17. Related Files

| File | Content |
|---|---|
| `eda/01_data_overview.ipynb` | Tables, grain, coverage, label sets |
| `eda/02_data_quality.ipynb` | Checks 1–7 with findings and the issue log |
| `docs/decision_log.md` | D-001 to D-007: windows, `transactions_v2`, late registrations, missing plan details, same-day order, eligible users, churn label |
| `docs/data_dictionary.md` | Column definitions and value ranges |
| `docs/ml_workflow.md` | Data quality checklist (Step 2) |

---

## 18. Conclusion

The KKBox data is reliable enough for feature engineering once the cleaning rules in Section 14 are applied. Structure, keys and time coverage are sound, and invalid values are rare. The work changed how features will be built: placeholders become flagged missing values, a user's last expiry follows their latest transaction in the organisers' order, and data that touches the outcome month stays out of the features.

The most important finding concerns the training cohort: 11% of its users were not about to expire at the cutoff, mostly because they had already extended their membership. The model therefore covers only users whose last known expiry falls in the label month, in both cohorts (D-006). The churn label itself is usable but not fully consistent: the training label mostly treats early renewals as churn, the test label mostly does not, and some labelled churners who paid in time cannot be explained. The out-of-time test therefore partly measures this difference as well as model quality. A second model trained on a rebuilt training label shows how much it matters (D-007).

**Final assessment:** Approved with conditions.

**Next step:** Implement the cleaning rules in the `stg` SQL layer.
