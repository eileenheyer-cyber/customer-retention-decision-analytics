# Decision Log

Key analytical decisions, the options considered, and why one was chosen. Newest entries at the bottom.

---

## D-001: Observation, outcome and validation windows

**Date:** 2026-12-09 · **Status:** Accepted

**Context.** The churn label in KKBox is defined per subscription expiry month: a user churns if they do not renew within 30 days of their subscription expiring. Two labelled sets exist: `train` (expiries in February 2017) and `train_v2` (expiries in March 2017). Features must use only information available *before* the outcome period, or the model will learn from the answer.

**Decision.**

| Window | Definition | Source tables |
|---|---|---|
| Outcome (primary) | Users whose subscription expires in March 2017; churn = no renewal within 30 days | `raw.train_v2` |
| Observation (features) | All activity up to and including **2017-02-28** | `raw.members`, `raw.transactions`, `raw.user_logs` |
| Out-of-time validation | Users expiring in February 2017, with features up to **2017-01-31** | `raw.train` + the same feature tables |

**Why.**

- `transactions_v2` covers March 2017 and contains the renewal payments that *define* the March label. Using it for features would leak the outcome. The cutoff at 2017-02-28 excludes it. This is a known leakage issue in the original Kaggle competition.
- The large history tables (`transactions`, `user_logs`) end on 2017-02-28, so the cutoff uses all available history without exceeding it.
- An out-of-time check (train on one month, evaluate on a later one) tests whether the model holds up over time, which a random split of a single month cannot show.

**Alternatives considered.**

- *Use `transactions_v2` / `user_logs_v2` for features:* rejected because of label leakage.
- *Random train/test split on `train_v2` only:* kept for model selection inside the March cohort, but not sufficient alone, because it does not test stability over time.

**Consequences.** Feature SQL must take the cutoff date as a parameter, so the same code builds both the March set (cutoff 2017-02-28) and the February set (cutoff 2017-01-31). About 11% of `train_v2` users have no member profile; how to handle them is a separate decision.

---

## D-002: Pre-cutoff rows in `transactions_v2`

**Date:** 2026-12-09 · **Status:** Accepted

**Context.** D-001 excludes `transactions_v2` from features because its March 2017 rows contain the renewals that define the label. During the data overview it turned out that `transactions_v2` also holds 361,187 rows dated **before** the 2017-03-01 cutoff, and these are not copies of rows in `transactions`:

| Check | Result |
|---|---|
| Exact match against `transactions` (all 9 columns) | 0 of 361,187 rows |
| Loose match (same user and same transaction date) | 7,249 of 338,868 user-days (2.1%) |
| Labelled users (`train_v2`) with pre-cutoff payments only in v2 | 90,043 of 970,960 (9.3%) |
| Churn rate of those users vs. all other labelled users | 16.0% vs. 8.3% |

So `transactions` is not the complete pre-cutoff payment history. These rows predate the cutoff, so by date they are allowed as features. However, being in this group is strongly linked to the outcome (almost twice the churn rate), and the dataset does not document why these rows were released only with v2. They may reflect real behaviour, or they may have been selected because of activity around the outcome month, which would leak future information.

**Options considered.**

- *A: `transactions` only.* Leakage-safe and consistent with the February out-of-time set. Payment history is incomplete for 9.3% of labelled users.
- *B: add v2's pre-cutoff rows.* More complete history, with a risk of selection bias that cannot be ruled out from the data.
- *C: A as the main approach, B as a sensitivity check.*

**Decision.** Option C. The main feature set is built from `transactions` only. In the modeling phase, the same models are also trained with v2's pre-cutoff rows added, and both versions are compared in MLflow.

**Why.** When a data source is linked to the label and its origin is undocumented, the conservative choice protects the model's validity. The sensitivity check measures the cost of that choice instead of assuming it. If version B performs clearly better, that suggests leakage more than genuine signal, and it will be reported as such.

**Consequences.** The feature SQL takes a switch to include or exclude v2's pre-cutoff rows. The 7,249 user-days that share user and date but differ in values are examined in the data quality notebook. Evidence: `eda/01_data_overview.ipynb`, section on `transactions_v2`.
