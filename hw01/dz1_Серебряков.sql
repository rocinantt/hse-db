SET search_path TO dz1;

-- задача 1 когорты и ретеншн

-- учитываем клиента один раз за месяц
WITH purchases AS (
    SELECT DISTINCT
        customer_id,
        DATE_TRUNC('month', created_at)::date AS purchase_month
    FROM orders
    WHERE status != 'cancelled'
),

-- находим месяц первой покупки клиента
cohorts AS (
    SELECT
        purchase_month,
        MIN(purchase_month) OVER (PARTITION BY customer_id) AS cohort
    FROM purchases
),

-- считаем покупателей в каждом месяце когорты
buyers AS (
    SELECT
        cohort,
        COUNT(*) FILTER (WHERE purchase_month = cohort) AS cohort_size,
        COUNT(*) FILTER (WHERE purchase_month = cohort + INTERVAL '1 month') AS buyers_m1,
        COUNT(*) FILTER (WHERE purchase_month = cohort + INTERVAL '2 months') AS buyers_m2,
        COUNT(*) FILTER (WHERE purchase_month = cohort + INTERVAL '3 months') AS buyers_m3,
        COUNT(*) FILTER (WHERE purchase_month = cohort + INTERVAL '4 months') AS buyers_m4,
        COUNT(*) FILTER (WHERE purchase_month = cohort + INTERVAL '5 months') AS buyers_m5,
        COUNT(*) FILTER (WHERE purchase_month = cohort + INTERVAL '6 months') AS buyers_m6
    FROM cohorts
    GROUP BY cohort
)

-- считаем удержание только за месяцы с данными
SELECT
    cohort,
    cohort_size,
    100.0 AS m0,
    CASE WHEN cohort + INTERVAL '1 month' < DATE '2025-01-01'
         THEN ROUND(100.0 * buyers_m1 / cohort_size, 1) END AS m1,
    CASE WHEN cohort + INTERVAL '2 months' < DATE '2025-01-01'
         THEN ROUND(100.0 * buyers_m2 / cohort_size, 1) END AS m2,
    CASE WHEN cohort + INTERVAL '3 months' < DATE '2025-01-01'
         THEN ROUND(100.0 * buyers_m3 / cohort_size, 1) END AS m3,
    CASE WHEN cohort + INTERVAL '4 months' < DATE '2025-01-01'
         THEN ROUND(100.0 * buyers_m4 / cohort_size, 1) END AS m4,
    CASE WHEN cohort + INTERVAL '5 months' < DATE '2025-01-01'
         THEN ROUND(100.0 * buyers_m5 / cohort_size, 1) END AS m5,
    CASE WHEN cohort + INTERVAL '6 months' < DATE '2025-01-01'
         THEN ROUND(100.0 * buyers_m6 / cohort_size, 1) END AS m6
FROM buyers
ORDER BY cohort;

-- задача 2а воронка за весь период

-- задаём порядок шагов и считаем уникальных клиентов
WITH steps AS (
    SELECT
        CASE event_type
            WHEN 'view' THEN 1
            WHEN 'cart' THEN 2
            WHEN 'order' THEN 3
        END AS step,
        event_type,
        COUNT(DISTINCT customer_id) AS customers
    FROM events
    GROUP BY event_type
)

-- сравниваем каждый шаг с предыдущим и с первым
SELECT
    step,
    event_type,
    customers,
    ROUND(100.0 * customers / LAG(customers) OVER (ORDER BY step), 2) AS from_previous,
    ROUND(100.0 * customers / FIRST_VALUE(customers) OVER (ORDER BY step), 2) AS from_first
FROM steps
ORDER BY step;

-- задача 2б воронка по неделям

-- считаем дни с событиями и клиентов по неделям
WITH weeks AS (
    SELECT
        DATE_TRUNC('week', created_at)::date AS week_start,
        COUNT(DISTINCT created_at::date) AS days,
        COUNT(DISTINCT customer_id) FILTER (WHERE event_type = 'view') AS viewers,
        COUNT(DISTINCT customer_id) FILTER (WHERE event_type = 'cart') AS cart_users,
        COUNT(DISTINCT customer_id) FILTER (WHERE event_type = 'order') AS buyers
    FROM events
    GROUP BY week_start
)

-- считаем три конверсии за неделю
SELECT
    week_start,
    days,
    viewers,
    cart_users,
    buyers,
    ROUND(100.0 * cart_users / viewers, 2) AS view_to_cart,
    ROUND(100.0 * buyers / cart_users, 2) AS cart_to_order,
    ROUND(100.0 * buyers / viewers, 2) AS view_to_order
FROM weeks
ORDER BY week_start;

-- задача 3а выручка по дням

-- суммируем позиции заказов без отмен
WITH daily_sales AS (
    SELECT
        created_at::date AS day,
        SUM(quantity * unit_price) AS revenue
    FROM orders
    JOIN order_items USING (order_id)
    WHERE status != 'cancelled'
    GROUP BY day
),

-- добавляем дни без продаж с нулевой выручкой
calendar AS (
    SELECT
        dates.day::date AS day,
        COALESCE(revenue, 0.00) AS revenue
    FROM GENERATE_SERIES(DATE '2024-01-01', DATE '2024-12-31', INTERVAL '1 day') AS dates(day)
    LEFT JOIN daily_sales ON daily_sales.day = dates.day
)

-- берём текущий день и шесть предыдущих
SELECT
    day,
    revenue,
    ROUND(AVG(revenue) OVER (ORDER BY day ROWS BETWEEN 6 PRECEDING AND CURRENT ROW), 2) AS avg_7_days,
    SUM(revenue) OVER (PARTITION BY DATE_TRUNC('month', day) ORDER BY day) AS month_total
FROM calendar
ORDER BY day;

-- задача 3б три категории с наибольшей выручкой за каждый месяц

-- считаем выручку каждой категории за месяц
WITH monthly_sales AS (
    SELECT
        DATE_TRUNC('month', created_at)::date AS month,
        category,
        SUM(quantity * unit_price) AS revenue
    FROM orders
    JOIN order_items USING (order_id)
    JOIN products USING (product_id)
    WHERE status != 'cancelled'
    GROUP BY month, category
),

-- находим место и выручку за прошлый месяц до отбора первой тройки
ranked AS (
    SELECT
        month,
        category,
        revenue,
        ROW_NUMBER() OVER (PARTITION BY month ORDER BY revenue DESC, category) AS place,
        SUM(revenue) OVER (PARTITION BY month) AS month_total,
        LAG(revenue) OVER (PARTITION BY category ORDER BY month) AS prev_revenue
    FROM monthly_sales
)

-- оставляем три категории и считаем проценты
SELECT
    month,
    place,
    category,
    revenue,
    ROUND(100.0 * revenue / month_total, 2) AS share_pct,
    ROUND(100.0 * (revenue - prev_revenue) / prev_revenue, 2) AS change_pct
FROM ranked
WHERE place <= 3
ORDER BY month, place;

-- задача 4 до создания индексов

-- задача 4.1 события за 10 декабря по типам
EXPLAIN (ANALYZE, BUFFERS)
SELECT event_type, COUNT(*)
FROM events
WHERE created_at::date = '2024-12-10'
GROUP BY event_type;

-- задача 4.2 последние 20 действий клиента
EXPLAIN (ANALYZE, BUFFERS)
SELECT event_id, event_type, product_id, created_at
FROM events
WHERE customer_id = 777
ORDER BY created_at DESC
LIMIT 20;

-- задача 4.3 поиск по почте без учёта регистра
EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM customers
WHERE LOWER(email) = 'user4242@example.com';

-- создаём индексы для трёх запросов
CREATE INDEX events_time_type_idx ON events (created_at, event_type);
CREATE INDEX events_customer_time_idx ON events (customer_id, created_at);
CREATE INDEX customers_lower_email_idx ON customers (LOWER(email));

-- задача 4 после создания индексов

-- задача 4.1 задаём границы дня без приведения к дате
EXPLAIN (ANALYZE, BUFFERS)
SELECT event_type, COUNT(*)
FROM events
WHERE created_at >= '2024-12-10' AND created_at < '2024-12-11'
GROUP BY event_type;

-- задача 4.2 берём последние события клиента
EXPLAIN (ANALYZE, BUFFERS)
SELECT event_id, event_type, product_id, created_at
FROM events
WHERE customer_id = 777
ORDER BY created_at DESC
LIMIT 20;

-- задача 4.3 ищем по адресу в нижнем регистре
EXPLAIN (ANALYZE, BUFFERS)
SELECT *
FROM customers
WHERE LOWER(email) = 'user4242@example.com';

