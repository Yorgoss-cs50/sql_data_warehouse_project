WITH baskets AS (            -- 1. Basket = one customer's distinct products in one month
    SELECT DISTINCT customer_key, product_key,
           DATEFROMPARTS(YEAR(order_date), MONTH(order_date), 1) AS basket_month
    FROM gold.fact_sales
    WHERE customer_key IS NOT NULL AND product_key IS NOT NULL AND order_date IS NOT NULL
),
basket_ids AS (              -- 2. Give every basket a unique ID
    SELECT product_key,
           DENSE_RANK() OVER (ORDER BY customer_key, basket_month) AS basket_id
    FROM baskets
),
totals AS (                  -- 3. Total number of baskets
    SELECT COUNT(DISTINCT basket_id) AS total_baskets FROM basket_ids
),
freq AS (                    -- 4. How many baskets contain each product
    SELECT product_key, COUNT(*) AS product_baskets
    FROM basket_ids GROUP BY product_key
),
pairs AS (                   -- 5. Self-join: products bought together
    SELECT a.product_key AS product_a, b.product_key AS product_b, COUNT(*) AS pair_baskets
    FROM basket_ids a
    JOIN basket_ids b ON a.basket_id = b.basket_id AND a.product_key <> b.product_key
    GROUP BY a.product_key, b.product_key
),
scored AS (                  -- 6. Support, confidence, lift
    SELECT p.product_a, p.product_b, p.pair_baskets,
           CAST(1.0 * p.pair_baskets / t.total_baskets AS DECIMAL(9,5)) AS support,
           CAST(1.0 * p.pair_baskets / fa.product_baskets AS DECIMAL(9,4)) AS confidence,
           CAST((1.0 * p.pair_baskets / fa.product_baskets)
                / (1.0 * fb.product_baskets / t.total_baskets) AS DECIMAL(9,2)) AS lift
    FROM pairs p
    CROSS JOIN totals t
    JOIN freq fa ON fa.product_key = p.product_a
    JOIN freq fb ON fb.product_key = p.product_b
),
ranked AS (                  -- 7. Top 3 partners per product by lift
    SELECT *, DENSE_RANK() OVER (PARTITION BY product_a ORDER BY lift DESC, pair_baskets DESC) AS rnk
    FROM scored
    WHERE pair_baskets >= 5
)
SELECT pa.category AS category_a, pa.product_name AS if_customer_buys,
       pb.category AS category_b, pb.product_name AS also_buys,
       r.pair_baskets, r.support, r.confidence, r.lift, r.rnk,
       CASE WHEN pa.category <> pb.category THEN 'Cross-category' ELSE 'Same-category' END AS pair_type,
       CASE WHEN r.lift >= 3 THEN 'Strong bundle'
            WHEN r.lift > 1 THEN 'Positive affinity'
            ELSE 'No affinity' END AS signal
FROM ranked r
LEFT JOIN gold.dim_products pa ON pa.product_key = r.product_a
LEFT JOIN gold.dim_products pb ON pb.product_key = r.product_b
WHERE r.rnk <= 3
ORDER BY r.lift DESC, r.pair_baskets DESC;