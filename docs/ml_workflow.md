# Machine Learning Workflow

How this project goes from a business question to a model-backed decision. The workflow does not depend on the dataset: each step states its goal, what to check and what it must produce, so it can be reused on a new project.

Every step is carried out in a notebook that follows the notebook template (**purpose, inputs, steps, findings, next step**). Every non-trivial choice goes into the [decision log](decision_log.md).

| Step | Name | Question it answers |
|---|---|---|
| 0 | Problem framing | Which decision will the model support, and what does a wrong prediction cost? |
| 1 | Data overview | What data do we have, and can it support the prediction? |
| 2 | Data quality | Can the values be trusted? |
| 3 | Label and windows | What exactly is predicted, for whom, and with which data cutoff? |
| 4 | Feature engineering | Which leakage-safe signals describe each entity at the cutoff? |
| 5 | Splits and baseline | How is performance measured fairly, and what must a model beat? |
| 6 | Modeling | Which model family works best, and are the experiments tracked? |
| 7 | Evaluation | Is the model accurate, calibrated and stable over time? |
| 8 | Decision layer | Which action does the model's output trigger, and is it profitable? |
| 9 | Communication | What is the result, how sure are we, and what are the limitations? |

This document currently specifies Steps 1 and 2 in full. The other steps get the same level of detail as the project reaches them.

---

## Step 1: Data overview

**Goal.** Understand the structure of the data before cleaning or modeling anything: what each table holds, how big it is, what one row stands for, what period it covers, how the tables connect, and which tables are off-limits because they would leak the outcome. The step ends with a short list of findings and the decisions they force.

**Why it matters for ML.** Most serious modeling errors start here: a join that duplicates rows, a label set that overlaps the training data, or a table that quietly contains the outcome. They are cheap to catch now and expensive to discover after a model looks suspiciously good.

**Not part of this step.** Missing-value rates, impossible values, distributions and outliers belong to Step 2 (data quality). The overview describes structure only.

### Checklist

Work through the checks in order: each one depends on the one before. The SQL for each check is in [`sql/templates/data_overview.sql`](../sql/templates/data_overview.sql); the template number is shown in brackets.

**1. Context (no code)**
- [ ] Where does the data come from, and what documentation exists?
- [ ] What is the unit of prediction (customer, account, transaction)?
- [ ] Which table holds the label, and how is it defined in the documentation?

**2. Inventory: what tables exist and how big are they? [T1]**
- [ ] List every table with its estimated row count, disk size and number of columns.
- [ ] Decide for each table whether it can be loaded into pandas or must be aggregated in SQL.

**3. Schema: what columns and types does each table have? [T2]**
- [ ] List columns, data types and nullability.
- [ ] Flag dates stored as text or integers, IDs stored as numbers, and categories stored as numeric codes.
- [ ] Look at the first few rows of each table (`SELECT * ... LIMIT 5`) to see real values: ID format, date format, numeric codes. `LIMIT` is cheap even on very large tables. Without `ORDER BY` the rows are not a random sample, so use them to understand the format, not to draw conclusions.
- [ ] Check whether related tables (for example different releases of the same table) share the same columns.

**4. Grain: what does one row stand for? [T3]**
- [ ] State the expected grain of each table in words (one row per user, per payment, per user and day).
- [ ] Test it: count rows, NULL keys and duplicated keys for the candidate key.
- [ ] If the key is not unique, look at a few duplicated examples before deciding what they mean.
- [ ] Confirm that the label table has exactly one row per unit of prediction.

**5. Time coverage: what period does each table cover? [T4, T5]**
- [ ] First and last date of every date column, and how many dates are missing.
- [ ] Row counts per month, to spot gaps, partial months and sudden jumps.
- [ ] Is there enough history before the planned cutoff for features, and a later period for an out-of-time test?

**6. Relationships: how do the tables join? [T6]**
- [ ] For each join key, what share of labelled units is found in each feature table?
- [ ] How many rows per key does the many side have (fan-out)? Tables with fan-out must be aggregated to the unit of prediction before joining.
- [ ] Which labelled units have no data in a feature table? They will need a missing-data strategy.

**7. Labels: what is being predicted? [T7]**
- [ ] Size of each label set and its base rate (class balance).
- [ ] Overlap between label sets: the same unit labelled in two periods affects how train and test can be split.

**8. Releases and leakage: can every table be used? [T8]**
- [ ] When the data comes in several releases, check whether they overlap or duplicate each other.
- [ ] Flag every table or column dated after the planned cutoff, or derived from the outcome.
- [ ] Record each exclusion as a decision, with the evidence.

### Outputs

- [ ] The overview notebook, run top to bottom with outputs saved, with a **Finding** under every result.
- [ ] A **Key findings** section of 4–8 bullets at the end of the notebook.
- [ ] Exact row counts, grain and date coverage copied into the [data dictionary](data_dictionary.md).
- [ ] A decision log entry for every table, column or row set that is excluded from features.

### Done when

Someone who has never seen the data can read the key findings and answer: what one row means in each table, which period each table covers, how the tables join to the unit of prediction, what the base rate is, and which data is off-limits for features and why.

### Practical notes

- **Large tables.** Use the system catalog for size and row estimates (T1), never `COUNT(*)`. Run any full scan of a very large table once, record the result in the data dictionary, and do not repeat it in every notebook run.
- **Write down what you expect first.** Note the expected result (for example "one row per user") before running a check. A surprise is then visible, rather than quietly accepted.
- **Write the finding straight away.** A result without an interpretation is not finished. Write it in the cell below the query while the result is fresh.

### Running a template from a notebook

The templates use `{placeholders}` for schema, table and column names. Copy a template into a notebook cell and replace the placeholders by hand:

```python
# --- Grain check (template T3a), filled in for the members table ---
# Placeholders replaced by hand: {schema} -> raw, {table} -> members,
# {key_cols} -> msno, {key_is_null} -> msno IS NULL.
grain_sql = """
SELECT
    COUNT(*)                                AS n_rows,              -- all rows
    COUNT(*) FILTER (WHERE msno IS NULL)    AS rows_with_null_key,  -- rows without a key
    (SELECT COUNT(*)                                                -- keys that occur more than once
       FROM (SELECT msno
               FROM raw.members
              WHERE NOT (msno IS NULL)
              GROUP BY msno
             HAVING COUNT(*) > 1) AS dup)   AS duplicated_keys
FROM raw.members;
"""

# Run it with the project's SQLAlchemy engine and show the one-row result
pd.read_sql(grain_sql, engine)
```

Table and column names cannot be passed as query parameters, so they are filled in by hand. Building them into SQL from user input with string formatting would open the door to SQL injection.

---

## Step 2: Data quality

**Goal.** Find out whether the values can be trusted, measure every problem, and decide how each one is treated. The step ends with an issue log in which every problem has a size, a treatment and, where needed, a decision log entry.

**Why it matters for ML.** A model learns from whatever the data says, including its errors. Placeholder values turn into fake signal (an age of 0 becomes a "young customer"), duplicate rows give some customers more weight, and missing values that depend on the outcome can leak it. These problems rarely cause errors; they quietly change what the model learns.

**Not part of this step.** Structure (tables, grain, coverage, table roles) was settled in Step 1. Understanding behaviour and relationships with the label belongs to the later EDA and feature steps. Data quality only asks: is this value correct, and what do we do if it is not?

### Checklist

Measure each problem on the **labelled population**, not only on the whole table: a problem that affects 5% of all rows may affect 0% or 30% of the users the model is trained on.

**1. Missing values**
- [ ] Missing rate per column, overall and per label set.
- [ ] Hidden missing values: placeholders that look like real values (`0`, `-1`, `'unknown'`, an empty string, a default category or date).
- [ ] Is missingness linked to the label? Compare the label rate of rows with and without the value. A strong link means missingness is information (keep it as a flag) or a sign of leakage (investigate before using).

**2. Validity: impossible and implausible values**
- [ ] Ranges: values outside what is possible (negative amounts, ages of 0 or 200).
- [ ] Domains: codes outside the documented set of categories.
- [ ] Logical consistency across columns: an end date before its start date, an amount paid above the list price, a flag that contradicts another column.
- [ ] Dates: invalid or far-future dates, and dates outside the period the table should cover.

**3. Duplicates**
- [ ] Exact duplicate rows (identical in every column): usually a loading or extraction error.
- [ ] Repeated keys found in the Step 1 grain check: look at examples and decide whether they are separate real events, corrections or copies.
- [ ] Define the rule for each case (keep all, keep the latest, aggregate) and the tie-breaker when two rows compete.

**4. Consistency across tables and releases**
- [ ] The same entity or event with different values in two tables or releases.
- [ ] Orphan keys: rows whose key does not exist in the table they should join to.

**5. Outliers**
- [ ] Extreme values per numeric column (percentiles, maximum).
- [ ] Decide per case whether an outlier is an error (fix or set missing) or a real but rare value (keep, cap or transform later). Never delete them silently.

**6. Consistency over time**
- [ ] Sudden drops, spikes or gaps in volume per month (Step 1, T5) that point to collection or extraction problems rather than real behaviour.
- [ ] Changes in how a column is filled over time (a new code, a field that is only filled from a certain date).

**7. Label quality**
- [ ] Can the label definition be reproduced from the raw data, at least on a sample?
- [ ] Labelled entities with no history in the feature tables, and why.

**8. Treatment decision for every issue**
- [ ] For each issue choose one: fix in the `stg` layer, set to missing and flag, exclude rows, or accept and state it as a limitation.
- [ ] Apply every rule in the same way to training and test data, and make sure it would also work at scoring time.
- [ ] Thresholds learned from data (for example a cap at the 99th percentile) are computed on the training set only, then applied to the test set. Computing them on all data leaks information from the test period.

### Outputs

- [ ] The data quality notebook, run top to bottom with outputs saved, with a **Finding** under every result.
- [ ] An **issue log** in the notebook: issue, table and column, rows affected, share of labelled users affected, treatment, decision reference.
- [ ] Cleaning rules implemented in the `stg` SQL, not in notebook code, so every later step uses the same cleaned data.
- [ ] A decision log entry for every treatment that drops data, invents values or has a trade-off.
- [ ] Data dictionary updated with placeholder meanings, valid ranges and known issues per column.

### Done when

Every known issue has a measured size, a treatment and, where it matters, a decision reference, and nothing has been removed or changed without being recorded. Someone reading the issue log can tell exactly how the cleaned data differs from the raw data and why.

### Practical notes

- **Measure first, then decide.** A treatment chosen before the size is known is a guess. Check the share of labelled users affected and their label rate before choosing.
- **Prefer flags over deletion.** Setting a value to missing and adding a flag keeps the row scoreable and lets the model use the information. Delete only clear errors, such as exact duplicate rows.
- **Clean in SQL, explore in notebooks.** Notebooks show the evidence; the `stg` layer applies the rules. A rule that lives only in a notebook will be forgotten in the next step.
- **Large tables.** Check quality on the aggregated `stg` tables or on a user subset where possible (as in the Step 1 grain check), and record full-table results once.
