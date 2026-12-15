WITH monthly AS (            -- 1. Revenue per customer per month
    SELECT customer_key,
           DATEFROMPARTS(YEAR(order_date), MONTH(order_date), 1) AS order_month,
           SUM(sales_amount) AS revenue
    FROM gold.fact_sales
    WHERE order_date IS NOT NULL AND customer_key IS NOT NULL
    GROUP BY customer_key, DATEFROMPARTS(YEAR(order_date), MONTH(order_date), 1)
),
cohorted AS (                -- 2. Tag each customer with first-purchase month
    SELECT *, MIN(order_month) OVER (PARTITION BY customer_key) AS cohort_month
    FROM monthly
),
activity AS (                -- 3. Active customers + revenue by cohort and month offset
    SELECT cohort_month,
           DATEDIFF(MONTH, cohort_month, order_month) AS month_index,
           COUNT(DISTINCT customer_key) AS active_customers,
           SUM(revenue) AS revenue
    FROM cohorted
    GROUP BY cohort_month, DATEDIFF(MONTH, cohort_month, order_month)
),
sizes AS (                   -- 4. Cohort size = customers active in month 0
    SELECT cohort_month, active_customers AS cohort_size
    FROM activity
    WHERE month_index = 0
),
cohort_metrics AS (          -- 5. Retention % and prior-month revenue
    SELECT a.cohort_month, a.month_index, a.active_customers, s.cohort_size, a.revenue,
           CAST(100.0 * a.active_customers / NULLIF(s.cohort_size, 0) AS DECIMAL(5,1)) AS retention_pct,
           LAG(a.revenue) OVER (PARTITION BY a.cohort_month ORDER BY a.month_index) AS prev_revenue
    FROM activity a
    LEFT JOIN sizes s ON s.cohort_month = a.cohort_month
)
SELECT cohort_month, month_index, cohort_size, active_customers, retention_pct,
       CAST(100.0 * (revenue - prev_revenue) / NULLIF(prev_revenue, 0) AS DECIMAL(7,1)) AS revenue_mom_pct,
       SUM(revenue) OVER (PARTITION BY cohort_month ORDER BY month_index) AS cumulative_revenue,
       DENSE_RANK() OVER (PARTITION BY month_index ORDER BY retention_pct DESC) AS retention_rank,
       CASE WHEN retention_pct >= 30 THEN 'Healthy'
            WHEN retention_pct >= 15 THEN 'Watch'
            ELSE 'At risk' END AS health_flag
FROM cohort_metrics
ORDER BY cohort_month, month_index;