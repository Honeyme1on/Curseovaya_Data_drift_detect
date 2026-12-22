

-- PSI для категориального признака между двумя таблицами.

CREATE SCHEMA IF NOT EXISTS drift;


-- categorical_psi(ref_schema, ref_table, current_schema,
--                 current_table, column)
-- Возвращает доли категорий в Reference и Current и вклад каждой
-- категории в общий PSI.
-- Пропуски (NULL, пустая строка, '?') объединяются в [MISSING].
-- Для отсутствующих в одной из выборок категорий используется
-- epsilon = 0.000001, чтобы логарифм и деление были определены.

CREATE OR REPLACE FUNCTION drift.categorical_psi(
    p_ref_schema     TEXT,
    p_ref_table      TEXT,
    p_current_schema TEXT,
    p_current_table  TEXT,
    p_column         TEXT
)
RETURNS TABLE (
    category_value       TEXT,
    reference_percentage NUMERIC,
    current_percentage   NUMERIC,
    psi_component        NUMERIC
)
LANGUAGE plpgsql
AS $$
DECLARE
    v_ref_rows BIGINT;
    v_cur_rows BIGINT;
BEGIN
    -- Проверка существования таблиц.
    IF to_regclass(format('%I.%I', p_ref_schema, p_ref_table)) IS NULL THEN
        RAISE EXCEPTION 'Эталонная таблица %.% не найдена',
            p_ref_schema, p_ref_table;
    END IF;

    IF to_regclass(format('%I.%I', p_current_schema, p_current_table)) IS NULL THEN
        RAISE EXCEPTION 'Текущая таблица %.% не найдена',
            p_current_schema, p_current_table;
    END IF;

    -- Проверка наличия столбца в обеих таблицах.
    IF NOT EXISTS (
        SELECT 1
        FROM information_schema.columns
        WHERE table_schema = p_ref_schema
          AND table_name = p_ref_table
          AND column_name = p_column
    ) THEN
        RAISE EXCEPTION 'Столбец % не найден в эталонной таблице', p_column;
    END IF;

    IF NOT EXISTS (
        SELECT 1
        FROM information_schema.columns
        WHERE table_schema = p_current_schema
          AND table_name = p_current_table
          AND column_name = p_column
    ) THEN
        RAISE EXCEPTION 'Столбец % не найден в текущей таблице', p_column;
    END IF;

    -- Пустые таблицы нельзя корректно сравнить.
    EXECUTE format('SELECT COUNT(*) FROM %I.%I', p_ref_schema, p_ref_table)
        INTO v_ref_rows;
    EXECUTE format('SELECT COUNT(*) FROM %I.%I', p_current_schema, p_current_table)
        INTO v_cur_rows;

    IF v_ref_rows = 0 OR v_cur_rows = 0 THEN
        RAISE EXCEPTION
            'Для расчёта PSI обе таблицы должны быть непустыми (reference=%, current=%)',
            v_ref_rows, v_cur_rows;
    END IF;

    RETURN QUERY EXECUTE format(
        $query$
        WITH ref_counts AS (
            SELECT
                CASE
                    WHEN %1$I IS NULL
                      OR BTRIM(%1$I::text) IN ('', '?')
                    THEN '[MISSING]'
                    ELSE BTRIM(%1$I::text)
                END AS category,
                COUNT(*) AS cnt
            FROM %2$I.%3$I
            GROUP BY 1
        ),
        current_counts AS (
            SELECT
                CASE
                    WHEN %4$I IS NULL
                      OR BTRIM(%4$I::text) IN ('', '?')
                    THEN '[MISSING]'
                    ELSE BTRIM(%4$I::text)
                END AS category,
                COUNT(*) AS cnt
            FROM %5$I.%6$I
            GROUP BY 1
        ),
        categories AS (
            SELECT category FROM ref_counts
            UNION
            SELECT category FROM current_counts
        ),
        totals AS (
            SELECT
                (SELECT COUNT(*) FROM %2$I.%3$I) AS ref_total,
                (SELECT COUNT(*) FROM %5$I.%6$I) AS current_total
        ),
        distributions AS (
            SELECT
                categories.category,
                COALESCE(r.cnt, 0)::numeric / NULLIF(t.ref_total, 0) AS ref_share,
                COALESCE(c.cnt, 0)::numeric / NULLIF(t.current_total, 0) AS current_share
            FROM categories
            LEFT JOIN ref_counts AS r
                ON r.category = categories.category
            LEFT JOIN current_counts AS c
                ON c.category = categories.category
            CROSS JOIN totals AS t
        ),
        smoothed AS (
            SELECT
                category,
                ref_share,
                current_share,
                GREATEST(COALESCE(ref_share, 0), 0.000001) AS ref_safe,
                GREATEST(COALESCE(current_share, 0), 0.000001) AS current_safe
            FROM distributions
        )
        SELECT
            category,
            ROUND(ref_share * 100, 4),
            ROUND(current_share * 100, 4),
            (current_safe - ref_safe) * LN(current_safe / ref_safe)
        FROM smoothed
        ORDER BY category
        $query$,
        p_column,
        p_ref_schema,
        p_ref_table,
        p_column,
        p_current_schema,
        p_current_table
    );
END;
$$;
