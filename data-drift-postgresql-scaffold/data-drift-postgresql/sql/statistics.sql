

-- Статистическое профилирование числовых и категориальных признаков.


CREATE SCHEMA IF NOT EXISTS drift;


-- numeric_statistics(schema, table)
-- Для числовых признаков возвращает:
-- число валидных значений и пропусков, минимум, максимум,
-- среднее, медиану и выборочное стандартное отклонение.
CREATE OR REPLACE FUNCTION drift.numeric_statistics(
    p_schema TEXT,
    p_table  TEXT
)
RETURNS TABLE (
    column_name   TEXT,
    valid_count   BIGINT,
    missing_count BIGINT,
    min_value     NUMERIC,
    max_value     NUMERIC,
    avg_value     NUMERIC,
    median_value  NUMERIC,
    stddev_value  NUMERIC
)
LANGUAGE plpgsql
AS $$
DECLARE
    col RECORD;
BEGIN
    IF to_regclass(format('%I.%I', p_schema, p_table)) IS NULL THEN
        RAISE EXCEPTION 'Таблица %.% не найдена', p_schema, p_table;
    END IF;

    FOR col IN
        SELECT d.column_name
        FROM drift.detect_column_types(p_schema, p_table) AS d
        WHERE d.detected_type = 'numeric'
    LOOP
        EXECUTE format(
            $query$
            WITH normalized AS (
                SELECT
                    CASE
                        WHEN BTRIM(%1$I::text)
                             ~ '^[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)$'
                        THEN BTRIM(%1$I::text)::numeric
                        ELSE NULL
                    END AS value
                FROM %2$I.%3$I
            )
            SELECT
                COUNT(value),
                COUNT(*) - COUNT(value),
                MIN(value),
                MAX(value),
                AVG(value),
                percentile_cont(0.5)
                    WITHIN GROUP (ORDER BY value)::numeric,
                STDDEV_SAMP(value)
            FROM normalized
            $query$,
            col.column_name,
            p_schema,
            p_table
        )
        INTO
            valid_count,
            missing_count,
            min_value,
            max_value,
            avg_value,
            median_value,
            stddev_value;

        column_name := col.column_name;
        RETURN NEXT;
    END LOOP;
END;
$$;

-- categorical_statistics(schema, table)
-- Для категориальных признаков возвращает каждую категорию,
-- её частоту и долю от общего количества строк.
-- NULL, пустая строка и '?' объединяются в [MISSING].

CREATE OR REPLACE FUNCTION drift.categorical_statistics(
    p_schema TEXT,
    p_table  TEXT
)
RETURNS TABLE (
    column_name    TEXT,
    category_value TEXT,
    frequency      BIGINT,
    percentage     NUMERIC
)
LANGUAGE plpgsql
AS $$
DECLARE
    col RECORD;
    category_row RECORD;
BEGIN
    IF to_regclass(format('%I.%I', p_schema, p_table)) IS NULL THEN
        RAISE EXCEPTION 'Таблица %.% не найдена', p_schema, p_table;
    END IF;

    FOR col IN
        SELECT d.column_name
        FROM drift.detect_column_types(p_schema, p_table) AS d
        WHERE d.detected_type = 'categorical'
    LOOP
        FOR category_row IN EXECUTE format(
            $query$
            SELECT
                CASE
                    WHEN %1$I IS NULL
                      OR BTRIM(%1$I::text) IN ('', '?')
                    THEN '[MISSING]'
                    ELSE BTRIM(%1$I::text)
                END AS category,
                COUNT(*) AS category_count,
                ROUND(
                    COUNT(*) * 100.0 /
                    NULLIF((SELECT COUNT(*) FROM %2$I.%3$I), 0),
                    2
                ) AS category_percentage
            FROM %2$I.%3$I
            GROUP BY 1
            ORDER BY category_count DESC, category
            $query$,
            col.column_name,
            p_schema,
            p_table
        )
        LOOP
            column_name := col.column_name;
            category_value := category_row.category;
            frequency := category_row.category_count;
            percentage := category_row.category_percentage;
            RETURN NEXT;
        END LOOP;
    END LOOP;
END;
$$;

