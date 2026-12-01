-- Practice 2: Customer RFM AND Retention Status Report
WITH customer_metrics AS (
SELECT
c.customer_key,
CONCAT(c.first_name,' ',c.last_name) AS customer_name,
c.country,
COUNT(DISTINCT f.order_number) AS total_orders,
SUM(f.sales_amount) AS total_sales,
MAX(f.order_date) AS last_order_date,
DATEDIFF(MONTH,MAX(f.order_date) , ( SELECT MAX(order_date) FROM gold.fact_sales)) AS month_since_last_order
FROM gold.fact_sales f
LEFT JOIN gold.dim_customers c
ON f.customer_key = c.customer_key
WHERE f.order_date IS NOT NULL
GROUP BY c.customer_key, c.first_name , c.last_name,c.country
)
SELECT 
customer_key,
customer_name,
country,
total_orders,
total_sales,
ROUND(CAST(total_sales AS FLOAT) / NULLIF(total_orders,0),2) AS avg_order_value,
months_since_last_order,
CASE 
WHEN months_since_last_order <= 3 THEN 'Active'
WHEN months_since_last_order BETWEEN 4 AND 12 THEN 'At Risk'
ELSE'Churned'
END AS retention_status
FROM customer_metrics
ORDER BY total_sales DESC;
