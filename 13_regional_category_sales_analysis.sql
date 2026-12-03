WITH regional_category_sales AS (
SELECT
c.country,
p.category,
SUM(f.sales_amount) AS total_sales,
SUM(f.quantity) AS total_quantity,
COUNT(DISTINCT f.order_number) AS total_orders
FROM gold.fact_sales f
LEFT JOIN gold.dim_customers c
ON f.customer_key = c.customer_key
LEFT JOIN gold.dim_products p
ON f.product_key = c.product_key
WHERE c.country IN ('United States','USA','China','Germany','Russia')
AND p.category IS NOT NULL
GROUP BY c.country,p.category
)
SELECT
country,
category,
total_sales,
total_quantity,
total_orders,
ROUND(CAST(total_sales AS FLOAT) / NULLIF(total_orders ,0),2) AS avg_order_value,
CONCAT(
ROUND((CAST(total_sales AS FLOAT) / SUM(total_sales) OVER(PARTITION BY country)) * 100,2),
'%'
) AS country_category_share
FROM regional_category_sales
GROUP BY country, total_sales DESC;