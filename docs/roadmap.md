# Project Roadmap

**Status: Planned / In Progress.** This roadmap tracks progress across project phases. Only the items explicitly checked below have been completed; everything else is planned work.

---

## Scope and Timeline

**Definition of done.** The project counts as complete when all must-haves exist. Nice-to-haves are added only after that.

**Must-have**

1. Cleaned data and leakage-safe customer features (Phase 3)
2. EDA with documented key findings (Phase 4)
3. Churn models: logistic regression (baseline), random forest and XGBoost, tracked in MLflow and evaluated with calibration and an out-of-time check (Phase 5)
4. Simulated A/B test and its analysis (Phases 2 and 6)
5. Two-model uplift approach validated with a Qini curve (Phase 7)
6. Profit-based targeting rule compared against "target all high-risk customers", with sensitivity analysis (Phase 8)
7. README with headline result, final report and limitations (Phase 10)

**Nice-to-have**

- Extended hyperparameter tuning, SHAP explanations
- Advanced uplift methods
- Decision dashboard (Phase 9): Streamlit app, deployed on Streamlit Community Cloud. Static charts in the README cover the must-have.
- Blog post and LinkedIn post

**Time box.** About 140–180 hours including a 20% buffer, at roughly 35 hours a week. Start date: 2026-12-10.

| Checkpoint | Must-haves done |
|---|---|
| 2026-12-16 | 1–2: data ready, EDA finished |
| 2026-12-23 | 3: churn model |
| 2027-01-03 | 4–5: experiment and uplift |
| 2027-01-10 | 6–7: profit rule, README, report |
| **2027-01-17** | **Buffer week. Target completion date.** |

If a checkpoint slips, cut nice-to-haves first and move the dates; the must-have list stays the same.

---

## Phase 1: Project Definition

- [x] Define the central business question
- [x] Document the business problem and targeting logic (sure things, persuadables, lost causes, sleeping dogs)
- [x] Write the project proposal
- [x] Set up repository structure and folder-level documentation
- [x] Define planned technology stack

## Phase 2: Dataset and Experiment Simulation

- [x] Select dataset (KKBox Churn Prediction Challenge, WSDM Cup 2018)
- [x] Download the data with a reproducible script
- [ ] Define the retention offer mechanic to be simulated
- [ ] Simulate randomized treatment/control assignment
- [ ] Simulate post-treatment outcomes consistent with the experiment design

## Phase 3: Data Preparation

- [x] Load raw KKBox data into PostgreSQL
- [ ] Write SQL extraction/transformation scripts
- [x] Define observation, prediction, and outcome windows (D-001)
- [x] Clean and validate data quality (`stg` layer)
- [ ] Document data dictionary

## Phase 4: EDA and Churn Definition

- [ ] Explore customer distributions and segment characteristics
- [x] Finalize the operational churn definition (D-006, D-007)
- [ ] Analyze class balance and baseline churn rate
- [ ] Document key EDA findings

## Phase 5: Churn Modeling

- [ ] Engineer customer-level features (leakage-checked)
- [ ] Build train/validation/test splits
- [ ] Train baseline logistic regression model
- [ ] Set up MLflow experiment tracking (parameters, metrics, artifacts)
- [ ] Train and compare random forest and XGBoost models
- [ ] Evaluate models using ROC-AUC, PR-AUC, recall, precision, F1, log loss, and calibration
- [ ] Select and document final churn model

## Phase 6: Experiment Analysis

- [ ] Confirm randomization balance in simulated experiment data
- [ ] Test primary metric (retention rate) and report effect size with confidence interval
- [ ] Analyze secondary and guardrail metrics
- [ ] Document A/B test conclusions

## Phase 7: Uplift Modeling

- [ ] Analyze heterogeneous treatment effects across segments
- [ ] Build uplift model (two-model or class-transformation approach)
- [ ] Validate uplift model using appropriate uplift-specific metrics (e.g., Qini curve)
- [ ] Document uplift modeling findings and limitations

## Phase 8: Profit Optimization

- [ ] Define customer value estimation approach
- [ ] Define incentive cost assumptions
- [ ] Calculate expected incremental profit per customer
- [ ] Propose profit-based targeting threshold
- [ ] Run sensitivity analysis on value and cost assumptions

## Phase 9: Dashboard

- [ ] Design dashboard layout and key views
- [x] Choose dashboard tool: Streamlit
- [ ] Export customer-level results file for the app
- [ ] Build Streamlit targeting decision app with what-if inputs (cost, value)
- [ ] Deploy to Streamlit Community Cloud and link from README
- [ ] Review dashboard for business clarity and usability

## Phase 10: Documentation and Final Review

- [ ] Write final report and business recommendations
- [ ] Review all documentation for consistency and accuracy
- [ ] Reconfirm and restate methodological limitations
- [ ] Final repository cleanup and polish