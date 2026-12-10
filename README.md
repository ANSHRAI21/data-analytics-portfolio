# Data Analytics Portfolio – Ansh Devendra Rai
Projects completed during the IIM SKILLS Data Analytics Master Course 2.0. All datasets are synthetic course datasets (not included in this repo).

| Project | Tools | What it shows |
|---|---|---|
| [SQL Marketing Analytics](sql-marketing-analytics/) | PostgreSQL | data profiling, a clean layer with window functions, reconciliation, channel ROAS/CAC, funnels, cohort retention, query plans |
| [Transit Data Warehouse](transit-data-warehouse/) | PostgreSQL, BigQuery | DQ profiling, exception tables, star schema with role-playing dimensions, fan-out tests, reconciliation |
| [Retail Banking EDA](python-finance-eda/) | Python, Pandas, Seaborn | cleaning 18k transactions, validated merges, pivots, 6 charts, SQL cross-check |
| [Checkout A/B Test](ab-test-statistics/) | Python, SciPy, statsmodels | descriptive stats, two-proportion z-test, confidence interval, ship recommendation |
| [Churn & Revenue ML](churn-ml/) | scikit-learn | chronological split, pipelines, baselines, threshold trade-off, overfitting check |
| [GenAI Product Analytics](genai-product-analytics/) | Python, SQL | session funnel, verification of AI claims, responsible-AI practice |
| [Excel Sales Report](excel-sales-report/) | Excel, Power Query | issue log, multi-criteria price validation, unpivoted targets, reconciliation |

## Highlights
| | |
|---|---|
| ![ROAS](images/01_sql_roas_by_channel.png) | ![Funnel](images/02_sql_funnel_conversion.png) |
| ![Star schema](images/03_dw_star_schema.png) | ![Reconciliation](images/04_dw_reconciliation.png) |
| ![Banking](images/05_python_banking_channels.png) | ![A/B test](images/06_stats_ab_test.png) |
| ![Churn](images/07_ml_churn_threshold.png) | ![Excel](images/08_excel_sales_vs_target.png) |
| ![Weather](images/09_tableau_late_by_weather.png) | ![Ratings](images/10_tableau_rating_vs_delay.png) |
| ![Hospital](images/11_powerbi_appointment_status.png) | ![GenAI funnel](images/12_genai_funnel.png) |

## How to run
1. `pip install -r python-finance-eda/requirements.txt scikit-learn scipy statsmodels`
2. Place each course dataset next to its notebook, then Kernel > Restart & Run All.
3. SQL: run scripts in order (`00_` → `05_`) in PostgreSQL / DBeaver.
