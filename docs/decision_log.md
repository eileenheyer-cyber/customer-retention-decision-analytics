# Decision Log

Key analytical decisions, the options considered, and why one was chosen. Newest entries at the bottom.

---

## D-001: Observation, outcome and validation windows

**Date:** 2026-12-09 · **Status:** Accepted, revised 2026-12-10 (see Revision)

**Context.** The churn label in KKBox is defined per subscription expiry month: a user churns if they do not renew within 30 days of their subscription expiring. Two labelled sets exist: `train` (expiries in February 2017) and `train_v2` (expiries in March 2017). Features must use only information available *before* the outcome period, or the model will learn from the answer.

**Decision.** Train on the earlier cohort, test on the later one, as the model would be used in practice: learn from the past, predict the next month.

| Set | Cohort | Feature cutoff | Label | Use |
|---|---|---|---|---|
| Training | Users whose subscription expires in **February 2017** | **2017-01-31** | `raw.train` | Model fitting and model selection (cross-validation within this cohort) |
| Out-of-time test | Users whose subscription expires in **March 2017** | **2017-02-28** | `raw.train_v2` | Final evaluation, untouched until the model is chosen; also the cohort scored for the retention offer |

In both sets, churn = no renewal within 30 days of expiry, and features come from `raw.members`, `raw.transactions` and `raw.user_logs`, using only data up to and including the set's cutoff.

**Why.**

- `transactions_v2` covers March 2017 and contains the renewal payments that *define* the March label. Using it for features would leak the outcome. The cutoffs exclude it. This is a known leakage issue in the original Kaggle competition.
- The large history tables (`transactions`, `user_logs`) end on 2017-02-28, so the later cutoff uses all available history without exceeding it.
- An out-of-time test (train on one month, evaluate on a later one) shows whether the model holds up on a future period, which a random split of a single month cannot show. Testing on the later month mirrors real use: a deployed model is always trained on the past and applied to the next period.

**Alternatives considered.**

- *Use `transactions_v2` / `user_logs_v2` for features:* rejected because of label leakage.
- *Train on March, test on February (the original version of this decision):* rejected, see Revision.
- *Random train/test split on `train_v2` only:* rejected as the main evaluation, because it does not test stability over time. Random splits are still used for cross-validation inside the training cohort.

**Limitations.**

- *Label timing.* A February customer has up to 30 days after expiry to renew, so some February labels are only final in March. On 2017-02-28, a real company would not yet know every training label. A strictly realistic setup would leave a gap between the training and test months; with only two labelled months in the data this is not possible, and the out-of-time result may be slightly optimistic.
- *Overlapping users.* 881,701 users appear in both cohorts (`docs/data_dictionary.md`), about 91% of the test set. The test set therefore mostly contains users the model has seen in training, with a different month and label. Results are also reported separately for users new to the test month.
- *Different base rates.* The churn rate is 6.39% in the training cohort and 8.99% in the test cohort. A model trained on February will tend to underestimate March churn probabilities, so calibration on the test month is checked explicitly; whether to recalibrate is a modelling decision.

**Table roles.** Resulting use of each raw table (the role of `transactions_v2` is refined in D-002):

| Table | Role |
|---|---|
| `train` | Label for the training set (February 2017 cohort) |
| `train_v2` | Label for the out-of-time test set (March 2017 cohort) |
| `members`, `transactions`, `user_logs` | Features, data up to the set's cutoff only |
| `transactions_v2` | Not used for the main features; pre-cutoff rows only in the D-002 sensitivity check |
| `user_logs_v2` | Not used: covers the outcome month |

**Consequences.** Feature SQL must take the cutoff date as a parameter, so the same code builds both the training set (cutoff 2017-01-31) and the test set (cutoff 2017-02-28). About 11% of labelled users have no member profile (11.7% in `train`, 11.3% in `train_v2`; `01_data_overview.ipynb`); how to handle them is a separate decision.

**Revision (2026-12-10).** The first version trained on the March cohort and used February as the out-of-time set, which tests on an *earlier* month. That contradicts the purpose stated under Why and does not mirror real use. The direction was reversed: train on February, test on March. The windows and cutoffs themselves did not change.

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

The pre-cutoff rows are not spread evenly over time: they grow sharply towards the outcome month (about 1k–11k a month in 2015, 32,871 in January 2017, 128,916 in February 2017). This suggests they were selected for their link to the March cohort rather than being random gaps.

So `transactions` is not the complete pre-cutoff payment history. These rows predate the cutoff, so by date they are allowed as features. However, being in this group is strongly linked to the outcome (almost twice the churn rate), and the dataset does not document why these rows were released only with v2. They may reflect real behaviour, or they may have been selected because of activity around the outcome month, which would leak future information.

**Options considered.**

- *A: `transactions` only.* Leakage-safe and consistent with the February training set, which has no equivalent later release. Payment history is incomplete for 9.3% of labelled users.
- *B: add v2's pre-cutoff rows.* More complete history, with a risk of selection bias that cannot be ruled out from the data.
- *C: A as the main approach, B as a sensitivity check.*

**Decision.** Option C. The main feature set is built from `transactions` only. In the modeling phase, the same models are also trained with v2's pre-cutoff rows added, and both versions are compared in MLflow.

**Why.** When a data source is linked to the label and its origin is undocumented, the conservative choice protects the model's validity. The sensitivity check measures the cost of that choice instead of assuming it. If version B performs clearly better, that suggests leakage more than genuine signal, and it will be reported as such.

**Consequences.** The feature SQL takes a switch to include or exclude v2's pre-cutoff rows. The 7,249 user-days that share user and date but differ in values are examined in the data quality notebook. Evidence: `eda/01_data_overview.ipynb`, section on `transactions_v2`.

---

## D-003: Registration dates after the feature cutoff

**Date:** 2026-12-10 · **Status:** Accepted

**Context.** `members.registration_init_time` runs until 2017-04-29, so the `members` table is a snapshot taken around the end of April 2017, after both cutoffs and the outcome month. Some labelled users have a registration date after their own cutoff:

| Set | Cutoff | Labelled users with a profile | Registered after the cutoff |
|---|---|---|---|
| `train` (training) | 2017-01-31 | 877,161 | 975 (0.11%) |
| `train_v2` (test) | 2017-02-28 | 860,967 | 1,057 (0.12%) |

These users have a subscription expiring in the label month, so they must have registered before it. If the field held the first registration this would be impossible; for these users it probably reflects a later re-registration or account change. Tenure computed as cutoff minus registration date would be negative.

**Options considered.**

- *A: tenure missing plus a flag.* Tenure is left empty when the registration date is after the cutoff, and a flag marks these users.
- *B: clip tenure to 0.* Simple, but presents these users as brand new, which is probably wrong.
- *C: drop the users.* About 0.1% of each set, so the effect on metrics is negligible. But the targeting rule must score every customer in the test cohort, and a deployed model would meet such users again, so a rule would still be needed at scoring time.

**Decision.** Option A, applied the same way in both sets, each with its own cutoff:

- `tenure_days` = cutoff minus registration date when the registration date is on or before the cutoff; otherwise missing.
- `reg_after_cutoff` = 1 when the registration date is after the cutoff, else 0.

**Why.** It invents no value, keeps every customer scoreable, and reuses the missing-value handling that is needed anyway for the about 11% of labelled users without a member profile. The flag keeps the information available: if these users churn differently, the model can use it. Their churn rate was not checked before this decision; the flag makes that check possible during modeling.

**Limitations.** Because `members` is a later snapshot, the profile fields (`city`, `bd`, `gender`, `registered_via`) may show the state after the cutoff rather than at prediction time. This cannot be corrected with the available data and is reported as a limitation of all profile-based features.

**Consequences.** The feature SQL computes `tenure_days` with a `CASE` expression on the set's cutoff and adds the `reg_after_cutoff` flag. Missing tenure (late registration or no profile) is handled in modeling: tree-based models can use missing values directly, and logistic regression needs imputation plus a missing indicator. Evidence: `eda/01_data_overview.ipynb`, section 4.
