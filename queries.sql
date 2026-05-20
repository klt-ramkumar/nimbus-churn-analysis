-- ============================================================
-- RoaDo Data Analyst Challenge — SQL Queries
-- Database: nimbus_core (PostgreSQL)
-- Schema: nimbus
-- Focus Area: Option A — Customer Churn & Retention Analysis
-- ============================================================
-- HOW TO RUN:
-- 1. Open this file in VS Code
-- 2. Make sure you are connected to nimbus_core database
-- 3. Highlight each query individually and run
-- ============================================================

SET search_path TO nimbus;


-- ============================================================
-- Q1: Joins + Aggregation
-- For each subscription plan, calculate:
--   1. Number of active customers
--   2. Average monthly revenue (MRR)
--   3. Support ticket rate (tickets per customer per month)
-- Over the last 6 months of available data
--
-- NOTE: Using MAX(created_at) as reference date instead of NOW()
-- because the dataset dates are historical (up to Oct 2025).
-- Using NOW() would return 0 tickets since all data is in past.
-- This is an intentional data quality issue we handled.
-- ============================================================

WITH

-- Step 1: Get all active customers with their current plan
active_subs AS (
    SELECT
        s.customer_id,
        p.plan_name,
        p.plan_tier,
        s.mrr_usd
    FROM subscriptions s
    JOIN plans p     ON s.plan_id = p.plan_id
    JOIN customers c ON s.customer_id = c.customer_id
    WHERE
        s.status = 'active'
        AND c.is_active = TRUE
),

-- Step 2: Count tickets per active customer in last 6 months
-- Using MAX(created_at) from data as reference point
-- because dataset dates are historical not current
recent_tickets AS (
    SELECT
        t.customer_id,
        COUNT(*) AS ticket_count
    FROM support_tickets t
    JOIN customers c ON t.customer_id = c.customer_id
    WHERE
        t.created_at >= (SELECT MAX(created_at) FROM support_tickets) - INTERVAL '6 months'
        AND c.is_active = TRUE
    GROUP BY t.customer_id
),

-- Step 3: Aggregate at plan level
plan_stats AS (
    SELECT
        a.plan_name,
        a.plan_tier,
        COUNT(DISTINCT a.customer_id)          AS active_customers,
        ROUND(AVG(a.mrr_usd)::NUMERIC, 2)     AS avg_mrr_usd,
        COALESCE(SUM(t.ticket_count), 0)       AS total_tickets
    FROM active_subs a
    -- LEFT JOIN keeps customers with zero tickets
    LEFT JOIN recent_tickets t ON a.customer_id = t.customer_id
    GROUP BY a.plan_name, a.plan_tier
)

SELECT
    plan_name,
    plan_tier,
    active_customers,
    avg_mrr_usd,
    total_tickets,
    -- Ticket rate = total tickets / customers / 6 months
    ROUND(
        total_tickets::NUMERIC
        / NULLIF(active_customers, 0)
        / 6
    , 3) AS ticket_rate_per_customer_per_month
FROM plan_stats
ORDER BY
    CASE plan_tier
        WHEN 'free'         THEN 1
        WHEN 'starter'      THEN 2
        WHEN 'professional' THEN 3
        WHEN 'enterprise'   THEN 4
    END,
    avg_mrr_usd DESC;


-- ============================================================
-- Q2: Window Functions — Customer LTV Ranking
-- Rank customers within each plan tier by lifetime value (LTV).
-- For each customer show:
--   1. Their LTV (total paid invoices ever)
--   2. Their rank within their plan tier
--   3. The average LTV for their tier
--   4. % difference between their LTV and tier average
--
-- Positive % = above tier average (high value customer)
-- Negative % = below tier average (potential churn risk)
--
-- KEY INSIGHT: Free tier avg LTV ($1833) > Enterprise avg LTV ($1681)
-- This suggests high-value customers downgraded to free —
-- a strong early warning signal for churn.
-- ============================================================

WITH customer_ltv AS (
    SELECT
        c.customer_id,
        c.company_name,
        c.industry,
        c.company_size,
        p.plan_name,
        p.plan_tier,
        -- LTV = sum of all PAID invoices only
        -- COALESCE handles customers with no invoices (LTV = 0)
        COALESCE(SUM(b.total_usd), 0) AS lifetime_value_usd
    FROM customers c
    JOIN subscriptions s ON c.customer_id = s.customer_id
    JOIN plans p         ON s.plan_id = p.plan_id
    -- LEFT JOIN keeps customers with zero paid invoices
    LEFT JOIN billing_invoices b
        ON c.customer_id = b.customer_id
        AND b.status = 'paid'
    WHERE
        c.is_active = TRUE
        AND s.status = 'active'
    GROUP BY
        c.customer_id, c.company_name, c.industry,
        c.company_size, p.plan_name, p.plan_tier
)

SELECT
    customer_id,
    company_name,
    industry,
    company_size,
    plan_name,
    plan_tier,
    ROUND(lifetime_value_usd::NUMERIC, 2)           AS lifetime_value_usd,

    -- RANK() partitions by tier so each tier gets its own ranking
    -- Rank 1 = highest LTV customer within that tier
    RANK() OVER (
        PARTITION BY plan_tier
        ORDER BY lifetime_value_usd DESC
    )                                               AS rank_in_tier,

    -- AVG() as window function gives tier average
    -- without collapsing rows (unlike GROUP BY)
    ROUND(AVG(lifetime_value_usd) OVER (
        PARTITION BY plan_tier
    )::NUMERIC, 2)                                  AS tier_avg_ltv_usd,

    -- % difference from tier average
    -- Positive = above average, Negative = below average
    -- Formula: (customer_ltv - tier_avg) / tier_avg * 100
    ROUND(
        (lifetime_value_usd - AVG(lifetime_value_usd) OVER (PARTITION BY plan_tier))
        / NULLIF(AVG(lifetime_value_usd) OVER (PARTITION BY plan_tier), 0)
        * 100
    ::NUMERIC, 1)                                   AS pct_diff_from_tier_avg

FROM customer_ltv
ORDER BY plan_tier, rank_in_tier;


-- ============================================================
-- Q3: CTEs + Subqueries — Downgrade Detection
-- Identify customers who:
--   1. Downgraded their plan in the last 90 days
--   2. Had more than 3 support tickets in 30 days before downgrading
-- Show current and previous plan details + revenue lost
--
-- Downgrade = current mrr_usd < previous mrr_usd
-- Uses LAG() window function to compare consecutive subscriptions
-- KEY INSIGHT: SyncCloud raised 4 tickets then downgraded to Free
-- losing $14.25/month — classic pre-churn behavior
-- ============================================================

WITH subscription_history AS (
    SELECT
        s.customer_id,
        c.company_name,
        c.industry,
        c.company_size,
        c.contact_email,
        p.plan_name,
        p.plan_tier,
        s.mrr_usd,
        s.start_date,
        -- LAG() gets the previous subscription details
        -- PARTITION BY customer ensures we compare within same customer
        LAG(p.plan_name) OVER (
            PARTITION BY s.customer_id
            ORDER BY s.start_date
        ) AS prev_plan_name,
        LAG(p.plan_tier) OVER (
            PARTITION BY s.customer_id
            ORDER BY s.start_date
        ) AS prev_plan_tier,
        LAG(s.mrr_usd) OVER (
            PARTITION BY s.customer_id
            ORDER BY s.start_date
        ) AS prev_mrr_usd
    FROM subscriptions s
    JOIN plans p     ON s.plan_id = p.plan_id
    JOIN customers c ON s.customer_id = c.customer_id
),

-- Downgrade = moving to cheaper plan (lower mrr_usd)
-- Filter for last 90 days only
downgrades AS (
    SELECT *
    FROM subscription_history
    WHERE
        prev_mrr_usd IS NOT NULL
        AND mrr_usd < prev_mrr_usd
        AND start_date >= (SELECT MAX(start_date) FROM subscriptions)
                          - INTERVAL '90 days'
),

-- Count tickets raised in 30 days BEFORE each downgrade date
tickets_before AS (
    SELECT
        d.customer_id,
        d.start_date AS downgrade_date,
        COUNT(t.ticket_id) AS tickets_before_downgrade
    FROM downgrades d
    LEFT JOIN support_tickets t
        ON d.customer_id = t.customer_id
        AND t.created_at BETWEEN
            (d.start_date - INTERVAL '30 days')
            AND d.start_date
    GROUP BY d.customer_id, d.start_date
)

-- Final: only customers with more than 3 tickets before downgrade
SELECT
    d.customer_id,
    d.company_name,
    d.industry,
    d.company_size,
    d.contact_email,
    d.prev_plan_name                                   AS previous_plan,
    d.prev_plan_tier                                   AS previous_tier,
    d.prev_mrr_usd                                     AS previous_mrr_usd,
    d.plan_name                                        AS current_plan,
    d.plan_tier                                        AS current_tier,
    d.mrr_usd                                          AS current_mrr_usd,
    d.start_date                                       AS downgrade_date,
    tb.tickets_before_downgrade,
    ROUND((d.prev_mrr_usd - d.mrr_usd)::NUMERIC, 2)  AS monthly_revenue_lost_usd
FROM downgrades d
JOIN tickets_before tb ON d.customer_id = tb.customer_id
WHERE tb.tickets_before_downgrade > 3
ORDER BY tb.tickets_before_downgrade DESC;


-- ============================================================
-- Q4: Time Series — MoM Growth + Rolling Churn Rate
-- Calculate:
--   1. Month over month growth rate of new subscriptions
--   2. Rolling 3-month average churn rate
-- Broken down by plan tier.
-- Flag any month where churn exceeded 2x the rolling average.
--
-- KEY INSIGHT: Enterprise tier had a massive churn spike
-- in March 2024 (133%) — more customers left than joined!
-- ============================================================

WITH

-- New subscriptions per month per tier
new_subs AS (
    SELECT
        p.plan_tier,
        DATE_TRUNC('month', s.start_date)::DATE AS month,
        COUNT(*) AS new_subscriptions
    FROM subscriptions s
    JOIN plans p ON s.plan_id = p.plan_id
    GROUP BY p.plan_tier, DATE_TRUNC('month', s.start_date)
),

-- Churned subscriptions grouped by end_date month
-- Correct approach: churn happened when subscription ENDED
-- not when it started
churned_subs AS (
    SELECT
        p.plan_tier,
        DATE_TRUNC('month', s.end_date)::DATE AS month,
        COUNT(*) AS churned
    FROM subscriptions s
    JOIN plans p ON s.plan_id = p.plan_id
    WHERE
        s.status IN ('cancelled', 'expired')
        AND s.end_date IS NOT NULL
    GROUP BY p.plan_tier, DATE_TRUNC('month', s.end_date)
),

-- Combine new and churned per month
monthly AS (
    SELECT
        n.plan_tier,
        n.month,
        n.new_subscriptions,
        COALESCE(c.churned, 0) AS churned,
        ROUND(
            COALESCE(c.churned, 0)::NUMERIC
            / NULLIF(n.new_subscriptions, 0) * 100
        , 2) AS churn_rate_pct
    FROM new_subs n
    LEFT JOIN churned_subs c
        ON n.plan_tier = c.plan_tier
        AND n.month = c.month
),

-- Add MoM growth and rolling 3-month average churn
with_mom AS (
    SELECT
        *,
        -- MoM growth: (current - previous) / previous x 100
        -- LAG() gets previous month value within same tier
        ROUND(
            (new_subscriptions - LAG(new_subscriptions) OVER (
                PARTITION BY plan_tier ORDER BY month
            ))::NUMERIC
            / NULLIF(LAG(new_subscriptions) OVER (
                PARTITION BY plan_tier ORDER BY month
            ), 0) * 100
        , 2) AS mom_growth_pct,

        -- Rolling 3-month average churn
        -- ROWS BETWEEN 2 PRECEDING AND CURRENT ROW
        -- = current month + 2 months before it
        ROUND(AVG(churn_rate_pct) OVER (
            PARTITION BY plan_tier
            ORDER BY month
            ROWS BETWEEN 2 PRECEDING AND CURRENT ROW
        )::NUMERIC, 2) AS rolling_3m_avg_churn
    FROM monthly
)

SELECT
    plan_tier,
    month,
    new_subscriptions,
    churned,
    churn_rate_pct,
    mom_growth_pct,
    rolling_3m_avg_churn,
    -- Flag months where churn exceeded 2x rolling average
    CASE
        WHEN churn_rate_pct > rolling_3m_avg_churn * 2
        THEN 'CHURN SPIKE'
        ELSE 'Normal'
    END AS churn_flag
FROM with_mom
ORDER BY plan_tier, month;


-- ============================================================
-- Q5: Advanced — Duplicate Customer Account Detection
-- Detect potential duplicate accounts based on:
--   1. Shared team member emails across accounts (score +3)
--   2. Company name same without spaces (score +2)
--   3. Same corporate email domain (score +1)
--
-- Matching logic:
-- Signal 1: Same team member email in different customer accounts
--           → strongest signal, almost certainly duplicate
-- Signal 2: Company name identical when spaces removed
--           e.g. 'XenonLogic' = 'Xenon Logic'
-- Signal 3: Same corporate email domain
--           (free providers excluded — gmail, yahoo etc.)
--
-- KEY INSIGHT: Found 3 confirmed duplicates — XenonLogic,
-- BeamSoftware and HiveCloud — all created with a space
-- difference in company name. These inflate customer count
-- and split billing history giving incorrect LTV calculations!
-- ============================================================

WITH

-- Signal 1: Shared team members (strongest signal)
-- Same person (email) appears in two different customer accounts
shared_members AS (
    SELECT
        tm1.customer_id                     AS customer_id_1,
        c1.company_name                     AS company_name_1,
        tm2.customer_id                     AS customer_id_2,
        c2.company_name                     AS company_name_2,
        'Shared team member: ' || tm1.email AS match_reason,
        3                                   AS match_score
    FROM team_members tm1
    JOIN team_members tm2
        ON LOWER(tm1.email) = LOWER(tm2.email)
        AND tm1.customer_id < tm2.customer_id
    JOIN customers c1 ON tm1.customer_id = c1.customer_id
    JOIN customers c2 ON tm2.customer_id = c2.customer_id
    WHERE tm1.email IS NOT NULL
),

-- Signal 2: Company name identical when spaces removed
-- Catches: 'XenonLogic' vs 'Xenon Logic', 'HiveCloud' vs 'Hive Cloud'
similar_names AS (
    SELECT
        a.customer_id       AS customer_id_1,
        a.company_name      AS company_name_1,
        b.customer_id       AS customer_id_2,
        b.company_name      AS company_name_2,
        'Similar company name' AS match_reason,
        2                   AS match_score
    FROM customers a
    JOIN customers b
        ON a.customer_id < b.customer_id
        -- Remove spaces and compare lowercase
        AND LOWER(REPLACE(a.company_name, ' ', '')) =
            LOWER(REPLACE(b.company_name, ' ', ''))
),

-- Signal 3: Same corporate email domain
-- Excludes free providers which are not useful signals
same_domain AS (
    SELECT
        a.customer_id                               AS customer_id_1,
        a.company_name                              AS company_name_1,
        b.customer_id                               AS customer_id_2,
        b.company_name                              AS company_name_2,
        'Same email domain: ' ||
        LOWER(SPLIT_PART(a.contact_email, '@', 2))  AS match_reason,
        1                                           AS match_score
    FROM customers a
    JOIN customers b
        ON a.customer_id < b.customer_id
        AND LOWER(SPLIT_PART(a.contact_email, '@', 2)) =
            LOWER(SPLIT_PART(b.contact_email, '@', 2))
        AND LOWER(SPLIT_PART(a.contact_email, '@', 2)) NOT IN (
            'gmail.com', 'yahoo.com', 'hotmail.com',
            'outlook.com', 'protonmail.com', 'startup.co',
            'corp.net', 'company.io', 'enterprise.com',
            'tech.dev'
        )
    WHERE a.contact_email IS NOT NULL
      AND b.contact_email IS NOT NULL
),

-- Combine all three signals
all_pairs AS (
    SELECT * FROM shared_members
    UNION ALL
    SELECT * FROM similar_names
    UNION ALL
    SELECT * FROM same_domain
),

-- Score each customer pair
scored_pairs AS (
    SELECT
        customer_id_1,
        company_name_1,
        customer_id_2,
        company_name_2,
        STRING_AGG(match_reason, ' | ')  AS all_match_reasons,
        SUM(match_score)                 AS total_score
    FROM all_pairs
    GROUP BY customer_id_1, company_name_1, customer_id_2, company_name_2
)

SELECT
    customer_id_1,
    company_name_1,
    customer_id_2,
    company_name_2,
    all_match_reasons,
    total_score,
    CASE
        WHEN total_score >= 5 THEN 'High — very likely duplicate'
        WHEN total_score >= 3 THEN 'Medium — investigate further'
        ELSE                       'Low — possible duplicate'
    END AS duplicate_risk
FROM scored_pairs
ORDER BY total_score DESC;