USE master ;  
GO

DECLARE @as_of DATE = (SELECT MAX(order_date) FROM gold.fact_sales);   -- snapshot date for recency

WITH orders AS (                         -- 1. One row per order
    SELECT customer_key, order_number,
           MIN(order_date)   AS order_date,
           SUM(sales_amount) AS order_value
    FROM gold.fact_sales
    WHERE customer_key IS NOT NULL AND order_date IS NOT NULL AND order_number IS NOT NULL
    GROUP BY customer_key, order_number
),
cust AS (                                -- 2. Customer-level behavior
    SELECT customer_key,
           MIN(order_date)  AS first_order,
           MAX(order_date)  AS last_order,
           COUNT(*)         AS frequency,
           SUM(order_value) AS monetary,
           AVG(order_value) AS avg_order_value
    FROM orders
    GROUP BY customer_key
),
gaps AS (                                -- 3. Days between consecutive orders (LAG)
    SELECT customer_key,
           DATEDIFF(DAY,
                    LAG(order_date) OVER (PARTITION BY customer_key ORDER BY order_date),
                    order_date) AS gap_days
    FROM orders
),
rhythm AS (                              -- 4. Each customer's typical buying rhythm
    SELECT customer_key, AVG(1.0 * gap_days) AS avg_gap_days
    FROM gaps
    WHERE gap_days IS NOT NULL
    GROUP BY customer_key
),
fav AS (                                 -- 5. Favorite category by revenue
    SELECT customer_key, category AS fav_category
    FROM (
        SELECT f.customer_key, p.category,
               ROW_NUMBER() OVER (PARTITION BY f.customer_key
                                  ORDER BY SUM(f.sales_amount) DESC) AS rn
        FROM gold.fact_sales f
        LEFT JOIN gold.dim_products p ON p.product_key = f.product_key
        WHERE f.customer_key IS NOT NULL
        GROUP BY f.customer_key, p.category
    ) x
    WHERE rn = 1
),
rfm AS (                                 -- 6. RFM scores (5 = best)
    SELECT c.*,
           DATEDIFF(DAY, c.last_order, @as_of) AS recency_days,
           DATEDIFF(MONTH, c.first_order, @as_of) + 1 AS tenure_months,
           NTILE(5) OVER (ORDER BY DATEDIFF(DAY, c.last_order, @as_of) DESC) AS r_score,
           NTILE(5) OVER (ORDER BY c.frequency ASC, c.monetary ASC)          AS f_score,
           NTILE(5) OVER (ORDER BY c.monetary ASC)                           AS m_score,
           SUM(c.monetary) OVER (ORDER BY c.monetary DESC, c.customer_key
                                 ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
               / NULLIF(SUM(c.monetary) OVER (), 0)                          AS cum_revenue_share
    FROM cust c
),
scored AS (                              -- 7. Business rules: segments, Pareto, churn risk, CLV
    SELECT r.*, rh.avg_gap_days,
           CASE WHEN r.r_score >= 4 AND r.f_score >= 4 AND r.m_score >= 4 THEN 'Champions'
                WHEN r.r_score >= 3 AND r.f_score >= 3                    THEN 'Loyal'
                WHEN r.r_score >= 4 AND r.f_score <= 2                    THEN 'New / Promising'
                WHEN r.r_score <= 2 AND r.f_score >= 4                    THEN 'Cannot Lose Them'
                WHEN r.r_score <= 2 AND r.f_score >= 3                    THEN 'At Risk'
                WHEN r.r_score <= 2                                       THEN 'Hibernating'
                ELSE 'Needs Attention' END AS segment,
           CASE WHEN r.cum_revenue_share <= 0.80 THEN 'A (Top 80% revenue)'
                WHEN r.cum_revenue_share <= 0.95 THEN 'B'
                ELSE 'C' END AS pareto_class,
           CASE WHEN rh.avg_gap_days IS NULL AND r.recency_days > 180 THEN 'High'
                WHEN r.recency_days > 2.0 * rh.avg_gap_days              THEN 'High'
                WHEN r.recency_days > 1.0 * rh.avg_gap_days              THEN 'Medium'
                ELSE 'Low' END AS churn_risk,
           CAST(r.avg_order_value * (1.0 * r.frequency / NULLIF(r.tenure_months, 0)) * 12
                AS DECIMAL(12,2)) AS clv_12m_projection
    FROM rfm r
    LEFT JOIN rhythm rh ON rh.customer_key = r.customer_key
)
SELECT s.customer_key,
       CONCAT(d.first_name, ' ', d.last_name) AS customer_name,
    
       s.frequency, CAST(s.monetary AS DECIMAL(12,2)) AS lifetime_revenue,
       CAST(s.avg_order_value AS DECIMAL(12,2)) AS avg_order_value,
       s.recency_days, CAST(s.avg_gap_days AS DECIMAL(8,1)) AS avg_days_between_orders,
       s.r_score, s.f_score, s.m_score, s.segment, s.pareto_class, s.churn_risk,
       s.clv_12m_projection,
       CAST(100.0 * SUM(s.monetary) OVER (PARTITION BY s.segment)
            / NULLIF(SUM(s.monetary) OVER (), 0) AS DECIMAL(5,1)) AS segment_revenue_share_pct,
       COUNT(*) OVER (PARTITION BY s.segment) AS customers_in_segment,
       DENSE_RANK() OVER (PARTITION BY s.segment ORDER BY s.monetary DESC) AS rank_in_segment
FROM scored s
LEFT JOIN gold.dim_customers d ON d.customer_key = s.customer_key
LEFT JOIN fav fv ON fv.customer_key = s.customer_key
ORDER BY s.monetary DESC;