-- Practice : Product Revenue Ranking and cumulative share
WITH product_sales AS (
SELECT
p.category,
p.product_name,
SUM(f.sales_amount) AS product_revenue
FROM gold.fact_sales f
LEFT JOIN gold.dim_products p
ON f.product_key = p.product_key
WHERE p.product_name IS NOT NULL
GROUP BY p.category,p.product_name
)
SELECT
DENSE_RANK() OVER (ORDER BY product_revenue DESC) AS sales_rank,
category,
product_name,
product_revenue,
CONCAT(
ROUND(
(CAST(SUM(product_revenue) OVER(ORDER BY product_revenue DESC) AS FLOAT) / SUM(product_revenue) OVER()) * 100,
2
),
'%'
)
AS cumulative_revenue_share
FROM product_sales
ORDER BY sales_rank;