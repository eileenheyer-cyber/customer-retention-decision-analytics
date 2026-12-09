# Working on this project

Portfolio project: customer retention decision analytics on the real KKBox churn dataset (WSDM Cup 2018), with a simulated retention offer on top. See [README.md](README.md) and [docs/roadmap.md](docs/roadmap.md).

## Goals (check every step against all three)

1. **Senior data scientist standard.** Start from the business decision. Record every non-trivial choice and its trade-offs in [docs/decision_log.md](docs/decision_log.md). Guard against leakage with time-based windows. Report uncertainty (confidence intervals, calibration, sensitivity analysis). State limitations plainly.
2. **Reusable assets.** The second time something is done, extract it: Python helpers into `src/`, SQL patterns into templates in `sql/`, repeated workflows into Claude skills. Notebooks follow one template: purpose, inputs, steps, findings, next step.
3. **Recruiter-ready GitHub repo.** The README top should make sense in 30 seconds (business question, headline result, key chart, stack). Commit notebooks with their outputs. Keep `requirements.txt` current. Use meaningful commit messages. Leave no empty placeholders in the final repo.
4. **Finish the must-haves first.** The must-have list and checkpoint dates are in the "Scope and Timeline" section of [docs/roadmap.md](docs/roadmap.md). Don't start nice-to-haves until all must-haves are done. If behind schedule, cut scope, not quality.

## Data rules

- PostgreSQL database `kkbox_retention`, schemas `raw` → `stg` → `mart`.
- `raw.user_logs` (~392M rows) is aggregated in SQL only, never loaded into pandas. The other tables can go into pandas (load only the columns you need).
- Features use data up to the observation cutoff only. `transactions_v2` contains the renewal payments for the March 2017 label, so it must not feed features for that label.

## Working style

The author is learning by doing. When a tool or technique is new to them, go one step at a time with explanations and let them run it. Once they know it, Claude can take over repeated work.
