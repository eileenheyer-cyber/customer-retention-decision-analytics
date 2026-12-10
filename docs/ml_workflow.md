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

This document currently specifies Step 1 in full. The other steps get the same level of detail as the project reaches them.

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
