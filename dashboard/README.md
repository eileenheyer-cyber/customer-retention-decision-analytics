# Dashboard

**Status: Planned.** No dashboard has been built yet.

The decision dashboard will be a **Streamlit** app. It reuses the project's Python scoring and profit logic, so visitors can change assumptions (incentive cost, customer value) and immediately see the targeting decision and expected profit update. The plan is to deploy it on Streamlit Community Cloud and link it from the main README.

## What Belongs Here

- The Streamlit app code (e.g., `app.py` and any page modules).
- A small, customer-level results file the app reads (scores, uplift, value estimates). The deployed app cannot reach the local PostgreSQL database, so it works from an export, never from raw logs.
- Brief documentation of the app's views and how they map to the decision framework (e.g., targeting recommendation, experiment results, sensitivity analysis).

## What Should Not Be Stored Here

- Raw or large intermediate data. That belongs in `data/` and is not committed.
- Credentials or database connection strings. Use Streamlit secrets or environment variables.
