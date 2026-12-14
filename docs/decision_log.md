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

---

## D-004: Missing plan details and placeholder dates in `transactions`

**Date:** 2026-12-11 · **Status:** Accepted (to be reviewed after Check 5, see Consequences)

**Context.** The data quality check of `raw.transactions` (21,547,746 rows, no NULLs) found zero values that are patterns, not random errors:

| Pattern | Rows | Labelled users affected (train / test) | Churn affected vs unaffected (train) | (test) |
|---|---|---|---|---|
| `payment_plan_days = 0` | 870,124 (4.04%) | 31.0% / 30.5% | 4.03% vs 7.45% | 6.79% vs 9.96% |
| `plan_list_price = 0` but the customer paid | 857,268 (3.98%) | 30.9% / 30.3% | 4.03% vs 7.45% | 6.79% vs 9.96% |
| Paid 0 with a real list price (free month) | 555,600 (2.58%) | 4.6% / 4.6% | 7.00% vs 6.36% | 11.02% vs 8.90% |
| `membership_expire_date` before 2000 | 1,778 (0.01%) | 153 / 282 users | 22.22% vs 6.39% | 55.67% vs 8.98% |

Every 0-day row also has `plan_list_price = 0`, and the first two patterns mark almost the same users with identical churn rates. Almost every 0-day transaction is therefore a real payment whose plan length and list price were not recorded, not a cancellation. The 857,268 list-price-0 payments also explain almost all 857,422 rows that seem to pay above the list price; only 154 rows are real overpayments.

**Options considered.**

- *A: keep the zeros as values.* Simple, but a 0-day plan and a list price of 0 are not real. A discount feature (list price minus amount paid) would show a fake negative discount of about −149 NTD for 4% of rows.
- *B: drop the rows or the users.* Affects 31% of labelled users, who churn about 45% less than the rest: dropping them would remove a large, informative group and bias the sample.
- *C: set to missing and flag.* Plan length and list price become missing where they were not recorded, and a flag keeps the pattern available to the model.

**Decision.** Option C, applied the same way to both label sets:

- Where `payment_plan_days = 0`, or `plan_list_price = 0` with `actual_amount_paid > 0`: `payment_plan_days` and `plan_list_price` are set to missing, and `plan_details_missing` = 1.
- Discount features are computed only where the list price is known.
- `membership_expire_date` before 2000 is set to missing, and `expire_date_placeholder` = 1.
- Free months (paid 0 with a real list price) and the 154 overpayments are kept as they are.

**Why.** It invents no values, keeps every customer scoreable, and stops the zeros from producing fake plan and discount signal. The flags keep the information: missing plan details are strongly linked to lower churn, consistently in both months.

**Limitations.**

- Why the plan details are missing is not documented. *Hypothesis:* one payment channel or billing system does not record them; to be checked with `payment_method_id`. If the flag mainly stands for a payment channel, it is a proxy for that channel rather than a data error.
- The users with placeholder expiry dates churn far more than average (22.22% and 55.67%, groups of 153 and 282, 95% CI about ±6 percentage points). Because the label is built from expiry dates, their labels may be affected; this is followed up in the label alignment check.

**Consequences.** The `stg` SQL applies these rules and adds both flags. The rule is reviewed after Check 5 (expiry before transaction date and `is_cancel`), which may refine how 0-day rows relate to cancellations. Evidence: `eda/02_data_quality.ipynb`, Check 2.

---

## D-005: Order of same-day transactions

**Date:** 2026-12-11 · **Status:** Accepted (to be confirmed by the label alignment check)

**Context.** `raw.transactions` has 256,003 user-days with more than one row. Features such as the last expiry date, days until expiry and the last plan depend on which row counts as a user's last one. The data quality check found that the order almost always matters:

| Same-day group | User-days | Different plans | Expiry dates differ |
|---|---|---|---|
| Payment + cancellation | 176,160 | 79.3% | 92.3% |
| Payments only | 79,109 | 27.3% | 99.9% |
| Cancellations only | 734 | 13.8% | 52.5% |

A user's last expiry must be the expiry of their latest transaction, not the maximum expiry date, because a cancellation moves the date earlier (Check 5).

The organisers' label code (`data/raw/WSDMChurnLabeller.scala`, lines 101–133) defines an order for same-day rows:

1. Earlier transaction date first.
2. Same day, different plan: rows are ordered by a text "plan signature" (`plan_list_price`, `payment_plan_days` and `payment_method_id` joined as text), largest first.
3. Same plan, payment and cancellation: payment first, cancellation last.
4. Same plan, two cancellations: the earliest expiry ends up last.
5. Same plan, two payments: the latest expiry ends up last.

Rule 2 has no business meaning, but it decides most payment-plus-cancellation days, because 79.3% of them involve different plans.

**Options considered.**

- *A: a business-logic order* (for example: payment before cancellation regardless of plan). Easier to explain, but for about 140,000 user-days it can pick a different last row than the one the label was built from.
- *B: the organisers' order, exactly.* Includes the technical plan-signature rule, but features and label agree on which row is a user's last.
- *C: aggregate same-day rows into one* (for example the earliest expiry of the day). Loses the payment-versus-cancellation information and still differs from the label.

**Decision.** Option B. Every "last transaction" feature ranks a user's rows in the organisers' order and takes the last one. In SQL: `transaction_date` descending, then the plan signature ascending (text comparison with `COLLATE "C"`, matching Java's string comparison for digits), then `is_cancel` descending, then for cancellations the expiry ascending and for payments the expiry descending. Exact duplicates are removed first (Check 3).

**Why.** The goal is not the most intuitive order but the same order as the label. A feature that disagrees with the label about a user's last expiry would introduce noise exactly where churn is decided.

**Limitations.** The plan-signature rule cannot be explained in business terms; it is documented as a technical convention inherited from the label code. Its exact equivalence depends on how the organisers' input file stored the values (as text, read from CSV); the label alignment check measures whether the reproduction matches.

**Consequences.** The `stg` or feature SQL implements the order once (a reusable SQL template, since several features need it). The label alignment check (Check 7) tests the rule by rebuilding the labels from the raw data. Evidence: `eda/02_data_quality.ipynb`, Check 6.

**Implementation (2026-12-13).** The order is implemented once, in `stg.transactions`, as the column `txn_seq` (1 = a user's oldest row). It is calculated from the raw values, because the cleaning in D-004 sets some plan details and expiry dates to missing, and the order needs the original values: 5,806 of the 256,003 same-day groups contain a row with missing plan details. The last transaction before a cutoff is the row with the highest `txn_seq` among rows dated up to the cutoff. In a test against the rule used in Check 7, the last transaction was the same for every user at both cutoffs (2,330,992 and 2,363,626 users).

---

## D-006: Which labelled users the model is for

**Date:** 2026-12-12 · **Status:** Accepted

**Context.** The model should answer: *whose membership is about to end, and should they get an offer?* The published label code selects users whose last expiry, as known before the label month, falls in the label month. Rebuilding that selection from the full payment history before the cutoff matches 97.55% of test users but only 88.78% of training users. The 111,454 training users who do not match (11.2%) fall into different groups:

| Training users, by payments up to 2017-01-31 | Users | Share | Churn |
|---|---:|---:|---:|
| 1. Last expiry in February 2017 (match) | 881,477 | 88.78% | 5.75% |
| 2. Had a February expiry, extended beyond February by a later transaction | 88,648 | 8.93% | 3.27% |
| 3. Had a February expiry, extended beyond February on the same day | 1,954 | 0.20% | 67.86% |
| 4. Last expiry after February, never a February expiry | 18 | 0.00% | 27.78% |
| 5. Last expiry before February | 18,737 | 1.89% | 42.17% |
| 6. No payment before the cutoff | 2,097 | 0.21% | 31.62% |

In the test cohort, 23,777 labelled users (2.4%) do not match; they churn at 45.72%, against 8.07% for those who do.

**Options considered.**

- *A: keep all labelled users.* Uses all data, but group 2 has already renewed at the cutoff, so the outcome is visible in the features and there is nothing to predict. It also mixes populations: such cases are about 9% of training and at most 2.4% of test.
- *B: only users whose last expiry before the cutoff falls in the label month.* One clear population that matches the business question, at the cost of fewer users.
- *C: keep all users and add a flag for the group.* The model could separate the groups, but performance would still be reported partly on users for whom no retention decision is needed.

**Decision.** Option B. A user is eligible (`is_eligible = 1`) when the expiry of their last transaction up to the cutoff, in the D-005 order, falls in the label month. The same rule applies to both cohorts. Other users stay in the data with `is_eligible = 0`, and are used for neither training nor the main evaluation.

**Why.** The rule defines who the model is for; it does not remove rows for being messy. It uses only information known at the cutoff, never the label, so a company could apply it every month. Users who extended early need no offer now and become eligible in the month of their new expiry. Users whose membership has already ended are a win-back problem, which needs its own offer and model.

**Limitations.**

- Training loses 11.2% of its users and about 20% of its churners; the test set loses 2.4% of its users and about 12% of its churners. Results describe eligible users only.
- Why `train` contains the extra users is not documented. *Hypothesis:* it was built with a different rule, one that does not require the February expiry to be the user's last.
- The same rule also selects 32,736 users in the March cohort who have no label. They cannot be evaluated, so test results assume that they behave like the labelled ones.

**Consequences.** `mart.customer_features` gets the column `is_eligible`. As a sensitivity check, the final model is also scored on all labelled test users. This narrows the cohorts in D-001; the windows and cutoffs do not change. Whether `is_churn` follows the same definition in both cohorts is covered in D-007. Evidence: `eda/02_data_quality.ipynb`, Check 7.

---

## D-007: Which churn label the model uses

**Date:** 2026-12-12 · **Status:** Accepted

**Context.** `is_churn` was rebuilt for all eligible users (D-006) with the organisers' published rule: the first payment after the cutoff must come less than 30 days after the expiry, and cancellations before that payment can move the expiry earlier. The result agrees with the official label for 98.3% of training users and 95.2% of test users. Among the churners the agreement is much lower:

| Cohort | Labelled churn | Of these, paid less than 30 days after expiry |
|---|---:|---:|
| Training | 50,676 | 14,460 (28.5%) |
| Test | 76,458 | 36,077 (47.2%) |

Payment timing explains part of the gap, and shows that the two cohorts are labelled differently:

| Payment after the cutoff | Training: users | Training: churn | Test: users | Test: churn |
|---|---:|---:|---:|---:|
| After the expiry, within 30 days | 713,741 | 0.29% | 10,892 | 5.33% |
| On the expiry day, not after | 121,224 | 2.91% | 17,325 | 3.06% |
| Only before the expiry | 10,136 | **88.10%** | 1,964 | **15.38%** |
| No payment in time | 36,376 | 99.46% | 1,549 | 95.35% |

(Test: expiries on 1–2 March only, because for later ones the 30 days run past the end of the data on 2017-03-31.)

Early renewals are mostly labelled churn in training but mostly not in test. These users (about 8,900) are 1% of the eligible training users, but about 18% of the training churners.

**Options considered.**

- *A: the official label only.* The published benchmark, but the known difference between the cohorts stays unmeasured.
- *B: the rebuilt label for both cohorts.* Consistent, but not possible for test: payments in April 2017 are not in the data, so late renewals would look like churn.
- *C: remove the users whose labels disagree.* Uses information from after the cutoff to choose the users, which biases the sample and cannot be repeated at prediction time.
- *D: the official label for the main model, the rebuilt training label as a sensitivity check.*

**Decision.** Option D. The main model is trained and tested on the official `is_churn`. A second model is trained on the rebuilt training label. Both are evaluated on the official test label. The official version stays the main result, whichever scores better.

**Why.** It keeps results comparable with the published benchmark and shows how much the labelling difference matters. Fixing the choice in advance keeps the test set untouched: picking the better version by its test score would be model selection on the test set.

**Limitations.**

- Some labelled churners had already renewed. The model may learn to flag early payers as high risk, and the benefit of a retention offer may be overstated.
- Why other users who paid in time are labelled churn, especially in test, is not explained. Cancellations are much more common among them (39.6% vs 4.4% in training, 17.6% vs 1.2% in test), but most never cancelled. The organisers' exact process is not documented, so this is not investigated further.
- The payment timing in test is measured on two expiry days only and may not represent the whole month.

**Consequences.** `mart.customer_features` keeps the official label and adds `is_churn_rebuilt` for the training cohort. It is a label, never a feature. Evidence: `eda/02_data_quality.ipynb`, Check 7, step 2.

---

## D-008: Summarising `user_logs` instead of copying it

**Date:** 2026-12-13 · **Status:** Accepted (2026-12-14)

**Context.** `raw.user_logs` has 392,106,543 rows (43 GB) and no index, so every query reads the whole table. Features need two kinds of information: long-term trends over the full history, and exact windows such as the last 7, 30 or 90 days before a cutoff.

**Options considered.**

- *A: a cleaned copy of all rows.* Keeps every detail, but needs a second table of similar size, and every feature query stays slow.
- *B: one row per user and month.* Small and fast, but a window such as "last 7 days" cannot be calculated from it.
- *C: monthly rows for the full history, plus daily rows for the last months before the cutoffs.*

**Decision.** Option C, for labelled users only (users in `train` or `train_v2`):

- `stg.user_logs_monthly`: one row per user and month, January 2015 to February 2017.
- `stg.user_logs_daily`: one row per user and day, 2016-11-01 to 2017-02-28. This covers at least 90 days before both cutoffs.

Impossible listening times are set to missing in both tables; the day still counts as a listening day (DQ-011, DQ-012).

**Why.** Each feature can be built from a much smaller table. Both cutoffs fall on the last day of a month, so a monthly row never mixes days before and after a cutoff.

**Limitations.**

- Users without a label are left out. The 32,736 unlabelled March users from D-006 therefore cannot be scored without rebuilding the tables.
- Extreme daily play counts (DQ-013) can be capped exactly only in the daily table. In the monthly table, `max_daily_plays` shows which months contain such a day.
- Exact windows longer than about 90 days are not possible; longer periods use whole months.

**Consequences.** The daily table contains February 2017, which is after the training cutoff. Every feature query must filter `log_date <= feature_cutoff`.
