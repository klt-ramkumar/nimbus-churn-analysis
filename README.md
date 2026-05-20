# NimbusAI — Churn & Retention Analysis
### RoaDo Data Analyst Intern Challenge — Option A

---

## Overview

Analysis of customer churn and retention for NimbusAI, a B2B SaaS platform with 1,200+ customers. This project combines **PostgreSQL** and **MongoDB** data sources to identify early warning signals and actionable retention opportunities.

**Key findings:**
- Only 24.6% of users complete full onboarding — invite-teammate dropoff predicts churn (p < 0.05)
- Customers raising 4+ support tickets in 30 days downgrade within the following month
- Free tier avg LTV ($1,833) > Enterprise ($1,681) — high-value customers are downgrading to free

---

## Repository Structure

```
nimbus-churn-analysis/
├── nimbus_core.sql           # PostgreSQL database dump (7 tables)
├── nimbus_events.js          # MongoDB export script (3 collections)
├── nps_survey_responses.json # MongoDB collection — NPS data (faster import)
├── onboarding_events.json    # MongoDB collection — onboarding data (faster import)
├── user_activity_logs.json   # MongoDB collection — activity logs (faster import)
├── queries.sql               # Task 1 — 5 SQL queries (PostgreSQL)
├── test_mano.js                # Task 2 — 4 MongoDB aggregation pipelines
├── analysis.ipynb            # Task 3 — Python notebook (cleaning + stats + segmentation)
├── dashboard.html            # Task 4 — Interactive dashboard (open in browser)
├── roado_presentation.pptx  # Task 5 — 9-slide presentation
└── README.md
```

---

## Prerequisites

Make sure you have these installed:

| Tool | Version | Download |
|------|---------|----------|
| PostgreSQL | 16+ | https://www.postgresql.org/download |
| MongoDB | 8.0+ | https://www.mongodb.com/try/download/community |
| mongosh | 2.0+ | https://www.mongodb.com/try/download/shell |
| MongoDB Database Tools | latest | https://www.mongodb.com/try/download/database-tools |
| Python | 3.10+ | https://www.python.org/downloads |
| Jupyter | latest | `pip install jupyter` |

---

## Setup Instructions

### Step 1 — Clone the repository

```bash
git clone https://github.com/yourusername/nimbus-churn-analysis.git
cd nimbus-churn-analysis
```

---

### Step 2 — Set up PostgreSQL

**2a. Create the database in pgAdmin or terminal:**

```bash
psql -U postgres -c "CREATE DATABASE nimbus_core;"
```

**2b. Fix the known syntax error in the SQL file before importing:**

Open `nimbus_core.sql` in VS Code, press `Ctrl + G` → go to line **11630** and change the trailing comma to a semicolon:

```sql
-- Change this:
(1840, 1200, 3, 'active', 'monthly', '2024-11-25 00:00:00', NULL, 19.0, 0, NULL, NULL),

-- To this:
(1840, 1200, 3, 'active', 'monthly', '2024-11-25 00:00:00', NULL, 19.0, 0, NULL, NULL);
```

**2c. Import the fixed SQL file:**

```bash
psql -U postgres -d nimbus_core -h 127.0.0.1 -f "nimbus_core.sql"
```

**2d. Verify — should show 7 tables:**

```sql
SELECT table_name FROM information_schema.tables WHERE table_schema = 'nimbus';
```

Expected tables: `plans`, `customers`, `team_members`, `subscriptions`, `billing_invoices`, `support_tickets`, `feature_flags`

---

### Step 3 — Set up MongoDB

**3a. Start MongoDB service:**

```bash
net start MongoDB
```

**3b. Import collections using mongoimport (faster than the JS file):**

```bash
mongoimport --db nimbus_events --collection user_activity_logs --file "user_activity_logs.json"

mongoimport --db nimbus_events --collection nps_survey_responses --file "nps_survey_responses.json"

mongoimport --db nimbus_events --collection onboarding_events --file "onboarding_events.json"
```

**3c. Verify — should show these counts:**

```javascript
mongosh
use nimbus_events
db.user_activity_logs.countDocuments()    // 51,485
db.nps_survey_responses.countDocuments()  // 3,000
db.onboarding_events.countDocuments()     // 8,000
```

---

### Step 4 — Install Python libraries

```bash
pip install psycopg2-binary pymongo pandas numpy scipy matplotlib seaborn jupyter openpyxl
```

---

## Running the Analysis

### SQL Queries (Task 1)

Open `queries.sql` in VS Code with PostgreSQL extension connected to `nimbus_core`, then run each query individually:

```sql
SET search_path TO nimbus;
-- Then highlight and run each query (Q1 through Q5)
```

**Or run from terminal:**

```bash
psql -U postgres -d nimbus_core -h 127.0.0.1 -f "queries.sql"
```

| Query | What it answers |
|-------|----------------|
| Q1 | Active customers, avg MRR, ticket rate per plan |
| Q2 | Customer LTV ranking with % diff from tier average |
| Q3 | Customers who downgraded after raising 3+ tickets |
| Q4 | Month-over-month churn rate with spike detection |
| Q5 | Duplicate customer account detection |

---

### MongoDB Queries (Task 2)

```bash
mongosh nimbus_events "test_mano.js"
```

| Query | What it answers |
|-------|----------------|
| Q1 | Avg sessions per user per week + percentiles |
| Q2 | Feature DAU + 7-day retention rate |
| Q3 | Onboarding funnel dropoff rates |
| Q4 | Top 20 upsell targets by engagement score |

---

### Python Analysis (Task 3)

**Open Jupyter:**

```bash
jupyter notebook
```

Navigate to `analysis.ipynb` and run cells in order with `Shift + Enter`.

**Important:** Update the database credentials in the connection cells if needed:

```python
# PostgreSQL
pg_conn = psycopg2.connect(
    host="127.0.0.1",
    port=5432,
    database="nimbus_core",
    user="postgres",
    password="your_password"  # ← update this
)

# MongoDB
mongo_client = MongoClient("mongodb://localhost:27017/")
```

The notebook covers:
- Section 1: Database connections
- Section 2: Pull PostgreSQL data
- Section 3: Pull MongoDB data
- Section 4: Data cleaning (all issues documented)
- Section 5: Merge both databases
- Section 6: Hypothesis test (chi-square)
- Section 7: Customer risk segmentation
- Section 8: Visualizations
- Section 9: Save results

---

### Dashboard (Task 4)

Simply open `dashboard.html` in any browser — no server needed:

```bash
# Windows
start dashboard.html

# Mac
open dashboard.html
```

Features:
- 6 interactive charts combining SQL + MongoDB data
- Filter by plan tier and risk segment
- Metric cards update with filters

---

## Known Data Quality Issues (Intentional)

These are intentional issues in the dataset — all handled in the analysis:

| Issue | Location | Fix Applied |
|-------|----------|-------------|
| Syntax error (comma vs semicolon) | nimbus_core.sql line 11630 | Fixed before import |
| Mixed field names (customer_id vs customerId) | MongoDB collections | `$ifNull` normalization |
| Mixed timestamp formats (3 formats) | MongoDB collections | Custom `parse_timestamp()` function |
| Mixed currencies (USD/GBP/EUR/INR) | billing_invoices table | Normalized to USD with exchange rates |
| Historical dates (data up to Oct 2025) | support_tickets table | Used `MAX(created_at)` instead of `NOW()` |
| NULL values in NPS and satisfaction scores | customers, support_tickets | Kept as NaN — not imputed |
| Duplicate customer accounts | customers table | Detected via Q5 — XenonLogic, BeamSoftware, HiveCloud |

---

## Key Results

| Metric | Value |
|--------|-------|
| Total customers | 1,200 |
| Overall churn rate | 22.2% |
| Onboarding completion rate | 24.6% |
| Highest churn tier | Free (27.8%) |
| Stickiest feature | time_tracking (5.3% retention) |
| High risk customers | 446 (37.2%) |
| Duplicate accounts found | 3 confirmed |

---

## Tech Stack

- **PostgreSQL 16** — structured business data
- **MongoDB 8.3** — user behavior and event data
- **Python** — pandas, numpy, scipy, matplotlib, psycopg2, pymongo
- **Chart.js** — interactive dashboard
- **SQL** — joins, window functions, CTEs, time series
- **MongoDB** — aggregation pipelines, `$percentile`, `$ifNull`

---

## Recommendations

1. **Fix onboarding at invite-teammate step** — email nudge at 24h and 72h post-signup → est. 15% churn reduction
2. **CSM alert at 4+ tickets in 30 days** — proactive outreach before downgrade happens
3. **Upsell top 20 free-tier power users** — personalised upgrade offers → est. $2,000 MRR uplift
