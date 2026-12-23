USE master ;
GO

CREATE OR ALTER PROCEDURE gold.usp_executive_sales_report
    @start_date DATE        = NULL,          -- NULL = first order date
    @end_date   DATE        = NULL,          -- NULL = last order date
    @dimension  VARCHAR(20) = 'category',    -- category | country | month
    @top_n      INT         = 10
AS
BEGIN
    SET NOCOUNT ON;
    BEGIN TRY
        -- 1. Validate inputs (whitelist prevents SQL injection)
        IF @dimension NOT IN ('category', 'country', 'month')
            THROW 50001, 'Invalid @dimension. Use category, country or month.', 1;
        IF @top_n < 1
            THROW 50002, '@top_n must be 1 or greater.', 1;

        -- 2. Default the date range from the data itself
        SELECT @start_date = ISNULL(@start_date, MIN(order_date)),
               @end_date   = ISNULL(@end_date,   MAX(order_date))
        FROM gold.fact_sales;

        IF @start_date > @end_date
            THROW 50003, '@start_date must be on or before @end_date.', 1;

        -- 3. Pick the grouping expression from a fixed list, never from raw user text
        DECLARE @dim_expr NVARCHAR(200) = CASE @dimension
            WHEN 'category' THEN N'ISNULL(p.category, ''Unknown'')'
            WHEN 'country'  THEN N'ISNULL(c.country, ''Unknown'')'
            ELSE                 N'CONVERT(CHAR(7), f.order_date, 120)'
        END;

        -- 4. Build the dynamic query
        DECLARE @sql NVARCHAR(MAX) = N'
        WITH base AS (
            SELECT ' + @dim_expr + N' AS dim_value,
                   f.order_number, f.customer_key, f.sales_amount
            FROM gold.fact_sales f
            LEFT JOIN gold.dim_products  p ON p.product_key  = f.product_key
            LEFT JOIN gold.dim_customers c ON c.customer_key = f.customer_key
            WHERE f.order_date BETWEEN @s AND @e
        ),
        agg AS (
            SELECT dim_value,
                   CAST(SUM(sales_amount) AS DECIMAL(18,2)) AS revenue,
                   COUNT(DISTINCT order_number)             AS orders,
                   COUNT(DISTINCT customer_key)             AS customers
            FROM base
            GROUP BY dim_value
        ),
        metrics AS (
            SELECT dim_value, revenue, orders, customers,
                   CAST(revenue / NULLIF(orders, 0) AS DECIMAL(18,2)) AS avg_order_value,
                   CAST(100.0 * revenue / NULLIF(SUM(revenue) OVER (), 0) AS DECIMAL(5,1)) AS share_pct,
                   CAST(100.0 * SUM(revenue) OVER (ORDER BY revenue DESC, dim_value
                                                   ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW)
                        / NULLIF(SUM(revenue) OVER (), 0) AS DECIMAL(5,1)) AS cumulative_share_pct,
                   DENSE_RANK() OVER (ORDER BY revenue DESC) AS revenue_rank,
                   LAG(revenue) OVER (ORDER BY dim_value)    AS prev_revenue
            FROM agg
        )
        SELECT dim_value AS ' + QUOTENAME(@dimension) + N',
               revenue, orders, customers, avg_order_value, share_pct,
               cumulative_share_pct, revenue_rank,
               CASE WHEN @dim = ''month''
                    THEN CAST(100.0 * (revenue - prev_revenue) / NULLIF(prev_revenue, 0) AS DECIMAL(9,1))
               END AS mom_growth_pct,
               CASE WHEN cumulative_share_pct <= 80 THEN ''A - core drivers''
                    WHEN cumulative_share_pct <= 95 THEN ''B - supporting''
                    ELSE ''C - long tail'' END AS pareto_class
        FROM metrics
        WHERE revenue_rank <= @top_n
        ORDER BY CASE WHEN @dim = ''month'' THEN dim_value END, revenue DESC;';

        -- 5. Execute safely with typed parameters
        EXEC sp_executesql @sql,
             N'@s DATE, @e DATE, @dim VARCHAR(20), @top_n INT',
             @s = @start_date, @e = @end_date, @dim = @dimension, @top_n = @top_n;
    END TRY
    BEGIN CATCH
        THROW;   -- re-raise the original error to the caller
    END CATCH
END;
GO

-- Try it: run these one at a time
EXEC gold.usp_executive_sales_report;                                          -- defaults: by category
EXEC gold.usp_executive_sales_report @dimension = 'country', @top_n = 5;
EXEC gold.usp_executive_sales_report @dimension = 'month', @top_n = 24;        -- month-over-month view
EXEC gold.usp_executive_sales_report @dimension = 'category',
                                     @start_date = '2013-01-01', @end_date = '2013-12-31';