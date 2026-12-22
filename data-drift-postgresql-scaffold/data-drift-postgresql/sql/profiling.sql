

-- Первичное профилирование таблицы и определение типов признаков.

CREATE SCHEMA IF NOT EXISTS drift;


-- profile_table(schema, table)
-- Возвращает для каждого столбца:
--   * тип хранения в PostgreSQL;
--   * общее количество строк;
--   * количество пропусков (NULL, пустая строка, '?');
--   * количество уникальных непустых значений.-
CREATE OR REPLACE FUNCTION drift.profile_table(
    p_schema TEXT,
    p_table  TEXT
)
RETURNS TABLE (
    column_name    TEXT,
    data_type      TEXT,
    total_rows     BIGINT,
    missing_count  BIGINT,
    distinct_count BIGINT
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
        SELECT c.column_name, c.data_type
        FROM information_schema.columns AS c
        WHERE c.table_schema = p_schema
          AND c.table_name = p_table
        ORDER BY c.ordinal_position
    LOOP
        EXECUTE format(
            'SELECT
                 COUNT(*),
                 COUNT(*) FILTER (
                     WHERE %1$I IS NULL
                        OR BTRIM(%1$I::text) IN (%2$L, %3$L)
                 ),
                 COUNT(DISTINCT NULLIF(
                     NULLIF(BTRIM(%1$I::text), %2$L),
                     %3$L
                 ))
             FROM %4$I.%5$I',
            col.column_name,
            '',
            '?',
            p_schema,
            p_table
        )
        INTO total_rows, missing_count, distinct_count;

        column_name := col.column_name;
        data_type := col.data_type;
        RETURN NEXT;
    END LOOP;
END;
$$;


-- detect_column_types(schema, table)
-- Определяет фактический тип признака по содержимому столбца.
-- Числовым считается столбец, все непустые значения которого
-- соответствуют простому числовому формату.
-- Остальные непустые столбцы считаются категориальными.
CREATE OR REPLACE FUNCTION drift.detect_column_types(
    p_schema TEXT,
    p_table  TEXT
)
RETURNS TABLE (
    column_name              TEXT,
    detected_type            TEXT,
    valid_count              BIGINT,
    missing_count            BIGINT,
    numeric_parse_fail_count BIGINT,
    distinct_count           BIGINT
)
LANGUAGE plpgsql
AS $$
DECLARE
    col RECORD;
    v_valid    BIGINT;
    v_missing  BIGINT;
    v_invalid  BIGINT;
    v_distinct BIGINT;
BEGIN
    IF to_regclass(format('%I.%I', p_schema, p_table)) IS NULL THEN
        RAISE EXCEPTION 'Таблица %.% не найдена', p_schema, p_table;
    END IF;

    FOR col IN
        SELECT c.column_name
        FROM information_schema.columns AS c
        WHERE c.table_schema = p_schema
          AND c.table_name = p_table
        ORDER BY c.ordinal_position
    LOOP
        EXECUTE format(
            'SELECT
                 COUNT(*) FILTER (
                     WHERE NULLIF(BTRIM(%1$I::text), '''') IS NOT NULL
                       AND BTRIM(%1$I::text) <> ''?''
                 ),
                 COUNT(*) FILTER (
                     WHERE NULLIF(BTRIM(%1$I::text), '''') IS NULL
                        OR BTRIM(%1$I::text) = ''?''
                 ),
                 COUNT(*) FILTER (
                     WHERE NULLIF(BTRIM(%1$I::text), '''') IS NOT NULL
                       AND BTRIM(%1$I::text) <> ''?''
                       AND BTRIM(%1$I::text)
                           !~ ''^[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)$''
                 ),
                 COUNT(DISTINCT NULLIF(
                     NULLIF(BTRIM(%1$I::text), ''''),
                     ''?''
                 ))
             FROM %2$I.%3$I',
            col.column_name,
            p_schema,
            p_table
        )
        INTO v_valid, v_missing, v_invalid, v_distinct;

        column_name := col.column_name;
        valid_count := v_valid;
        missing_count := v_missing;
        distinct_count := v_distinct;

        IF v_valid = 0 THEN
            detected_type := 'unknown';
            numeric_parse_fail_count := NULL;
        ELSIF v_invalid = 0 THEN
            detected_type := 'numeric';
            numeric_parse_fail_count := 0;
        ELSE
            detected_type := 'categorical';
            -- Для категориального признака это поле неприменимо.
            numeric_parse_fail_count := NULL;
        END IF;

        RETURN NEXT;
    END LOOP;
END;
$$;
