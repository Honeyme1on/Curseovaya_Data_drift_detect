
--  KS, χ², квантильный PSI, p-значения

-- ln Γ(z) по приближению Ланцоша 
CREATE OR REPLACE FUNCTION drift.lgamma_approx(z DOUBLE PRECISION)
RETURNS DOUBLE PRECISION LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    c DOUBLE PRECISION[] := ARRAY[0.99999999999980993, 676.5203681218851, -1259.1392167224028,
        771.32342877765313, -176.61502916214059, 12.507343278686905,
        -0.13857109526572012, 9.9843695780195716e-6, 1.5056327351493116e-7];
    x DOUBLE PRECISION; t DOUBLE PRECISION; zz DOUBLE PRECISION := z - 1; i INT;
BEGIN
    x := c[1];
    FOR i IN 1..8 LOOP x := x + c[i + 1] / (zz + i); END LOOP;
    t := zz + 7.5;
    RETURN 0.5 * ln(2 * pi()) + (zz + 0.5) * ln(t) - t + ln(x);
END $$;

-- Верхняя регуляризованная неполная гамма-функция Q(a, x)
CREATE OR REPLACE FUNCTION drift.gamma_q(a DOUBLE PRECISION, x DOUBLE PRECISION)
RETURNS DOUBLE PRECISION LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE
    sm DOUBLE PRECISION; del DOUBLE PRECISION; ap DOUBLE PRECISION;
    b DOUBLE PRECISION; c DOUBLE PRECISION; d DOUBLE PRECISION; h DOUBLE PRECISION; an DOUBLE PRECISION;
    i INT; lg DOUBLE PRECISION;
BEGIN
    IF x <= 0 THEN RETURN 1; END IF;
    lg := -x + a * ln(x) - drift.lgamma_approx(a);
    IF x < a + 1 THEN                      -- ряд для P(a, x)
        ap := a; sm := 1 / a; del := sm;
        FOR i IN 1..1000 LOOP
            ap := ap + 1; del := del * x / ap; sm := sm + del;
            EXIT WHEN abs(del) < abs(sm) * 1e-15;
        END LOOP;
        IF lg < -744 THEN RETURN 1; END IF;   -- P(a, x) ниже предела double
        RETURN GREATEST(0, LEAST(1, 1 - sm * exp(lg)));
    ELSE                                   -- цепная дробь для Q(a, x)
        b := x + 1 - a; c := 1e300; d := 1 / b; h := d;
        FOR i IN 1..1000 LOOP
            an := -i * (i - a); b := b + 2;
            d := an * d + b; IF abs(d) < 1e-300 THEN d := 1e-300; END IF;
            c := b + an / c; IF abs(c) < 1e-300 THEN c := 1e-300; END IF;
            d := 1 / d; del := d * c; h := h * del;
            EXIT WHEN abs(del - 1) < 1e-15;
        END LOOP;
        IF lg + ln(h) < -744 THEN RETURN 0; END IF;   -- p ниже предела double
        RETURN GREATEST(0, LEAST(1, exp(lg + ln(h))));
    END IF;
END $$;

CREATE OR REPLACE FUNCTION drift.chi2_pvalue(stat DOUBLE PRECISION, df INT)
RETURNS DOUBLE PRECISION LANGUAGE sql IMMUTABLE AS $$
    SELECT CASE WHEN df IS NULL OR df < 1 OR stat IS NULL THEN NULL
                ELSE drift.gamma_q(df / 2.0, stat / 2.0) END
$$;

-- Асимптотическое p-значение двухвыборочного критерия Колмогорова–Смирнова
CREATE OR REPLACE FUNCTION drift.ks_pvalue(d DOUBLE PRECISION, n BIGINT, m BIGINT)
RETURNS DOUBLE PRECISION LANGUAGE plpgsql IMMUTABLE AS $$
DECLARE ne DOUBLE PRECISION; lam DOUBLE PRECISION; s DOUBLE PRECISION := 0; term DOUBLE PRECISION; k INT;
BEGIN
    IF d IS NULL OR n IS NULL OR m IS NULL OR n = 0 OR m = 0 THEN RETURN NULL; END IF;
    ne  := (n::DOUBLE PRECISION * m) / (n + m);
    lam := (sqrt(ne) + 0.12 + 0.11 / sqrt(ne)) * d;
    IF lam < 0.27 THEN RETURN 1; END IF;
    FOR k IN 1..100 LOOP
        EXIT WHEN 2 * k * k * lam * lam > 744;   -- exp() ниже предела double
        term := 2 * (CASE WHEN k % 2 = 1 THEN 1 ELSE -1 END) * exp(-2 * k * k * lam * lam);
        s := s + term;
        EXIT WHEN abs(term) < 1e-14;
    END LOOP;
    RETURN GREATEST(0, LEAST(1, s));
END $$;


-- KS для числового признака с исключением пропусков

CREATE OR REPLACE FUNCTION drift.numeric_ks(
    p_ref_schema TEXT, p_ref_table TEXT, p_cur_schema TEXT, p_cur_table TEXT, p_column TEXT)
RETURNS TABLE (ks_statistic NUMERIC, p_value DOUBLE PRECISION, n_reference BIGINT, n_current BIGINT)
LANGUAGE plpgsql AS $$
DECLARE v_d DOUBLE PRECISION; v_n BIGINT; v_m BIGINT;
BEGIN
    EXECUTE format($q$
        WITH rc AS (
            SELECT BTRIM(%1$I::text)::numeric AS val, COUNT(*) AS cnt FROM %2$I.%3$I
            WHERE BTRIM(%1$I::text) ~ '^[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)$' GROUP BY 1),
        cc AS (
            SELECT BTRIM(%1$I::text)::numeric AS val, COUNT(*) AS cnt FROM %4$I.%5$I
            WHERE BTRIM(%1$I::text) ~ '^[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)$' GROUP BY 1),
        tot AS (SELECT (SELECT SUM(cnt) FROM rc) AS n, (SELECT SUM(cnt) FROM cc) AS m),
        vals AS (SELECT val FROM rc UNION SELECT val FROM cc),
        cum AS (
            SELECT v.val,
                   SUM(COALESCE(rc.cnt, 0)) OVER (ORDER BY v.val) / t.n AS fr,
                   SUM(COALESCE(cc.cnt, 0)) OVER (ORDER BY v.val) / t.m AS fc
            FROM vals v LEFT JOIN rc ON rc.val = v.val LEFT JOIN cc ON cc.val = v.val CROSS JOIN tot t)
        SELECT MAX(ABS(fr - fc))::double precision, (SELECT n FROM tot)::bigint, (SELECT m FROM tot)::bigint FROM cum
    $q$, p_column, p_ref_schema, p_ref_table, p_cur_schema, p_cur_table)
    INTO v_d, v_n, v_m;
    ks_statistic := ROUND(v_d::numeric, 6);
    p_value      := drift.ks_pvalue(v_d, v_n, v_m);
    n_reference  := v_n; n_current := v_m;
    RETURN NEXT;
END $$;


-- χ² для категориального признака (таблица «категория × выборка»)

CREATE OR REPLACE FUNCTION drift.categorical_chi2(
    p_ref_schema TEXT, p_ref_table TEXT, p_cur_schema TEXT, p_cur_table TEXT, p_column TEXT)
RETURNS TABLE (chi2_statistic NUMERIC, degrees_of_freedom INT, p_value DOUBLE PRECISION, cramers_v NUMERIC)
LANGUAGE plpgsql AS $$
DECLARE v_stat DOUBLE PRECISION; v_df INT; v_n DOUBLE PRECISION;
BEGIN
    EXECUTE format($q$
        WITH rc AS (
            SELECT CASE WHEN %1$I IS NULL OR BTRIM(%1$I::text) IN ('', '?') THEN '[MISSING]' ELSE BTRIM(%1$I::text) END AS cat, COUNT(*) AS cnt
            FROM %2$I.%3$I GROUP BY 1),
        cc AS (
            SELECT CASE WHEN %1$I IS NULL OR BTRIM(%1$I::text) IN ('', '?') THEN '[MISSING]' ELSE BTRIM(%1$I::text) END AS cat, COUNT(*) AS cnt
            FROM %4$I.%5$I GROUP BY 1),
        t AS (
            SELECT COALESCE(rc.cnt, 0)::double precision AS o1, COALESCE(cc.cnt, 0)::double precision AS o2
            FROM rc FULL JOIN cc ON rc.cat = cc.cat),
        tot AS (SELECT SUM(o1) AS n1, SUM(o2) AS n2, SUM(o1 + o2) AS n FROM t)
        SELECT COALESCE(SUM(
                   POWER(t.o1 - (t.o1 + t.o2) * tot.n1 / tot.n, 2) / ((t.o1 + t.o2) * tot.n1 / tot.n)
                 + POWER(t.o2 - (t.o1 + t.o2) * tot.n2 / tot.n, 2) / ((t.o1 + t.o2) * tot.n2 / tot.n)), 0),
               COUNT(*)::int - 1,
               MAX(tot.n)
        FROM t CROSS JOIN tot
    $q$, p_column, p_ref_schema, p_ref_table, p_cur_schema, p_cur_table)
    INTO v_stat, v_df, v_n;
    chi2_statistic     := ROUND(v_stat::numeric, 6);
    degrees_of_freedom := v_df;
    p_value            := COALESCE(drift.chi2_pvalue(v_stat, v_df), 1);
    cramers_v          := ROUND(sqrt(v_stat / NULLIF(v_n, 0))::numeric, 6);   -- для таблицы 2×k
    RETURN NEXT;
END $$;


-- PSI для числового признака по квантильным интервалам
-- Границы — децили эталона; одинаковые границы (ties) схлопываются,
-- интервалы вида (e_i; e_{i+1}], крайние — открытые.

CREATE OR REPLACE FUNCTION drift.numeric_psi_q(
    p_ref_schema TEXT, p_ref_table TEXT, p_cur_schema TEXT, p_cur_table TEXT,
    p_column TEXT, p_bins INT DEFAULT 10)
RETURNS TABLE (bin_label TEXT, reference_percentage NUMERIC, current_percentage NUMERIC, psi_component NUMERIC)
LANGUAGE plpgsql AS $$
DECLARE v_edges NUMERIC[];
BEGIN
    EXECUTE format($q$
        WITH v AS (SELECT BTRIM(%1$I::text)::numeric AS val FROM %2$I.%3$I
                   WHERE BTRIM(%1$I::text) ~ '^[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)$')
        SELECT ARRAY_AGG(e ORDER BY e) FROM (
            SELECT DISTINCT percentile_disc(g::float8 / %4$s) WITHIN GROUP (ORDER BY val) AS e
            FROM v, generate_series(1, %4$s - 1) g GROUP BY g) q
    $q$, p_column, p_ref_schema, p_ref_table, p_bins) INTO v_edges;
    IF v_edges IS NULL THEN
        RAISE EXCEPTION 'В эталоне нет числовых значений в столбце %', p_column;
    END IF;

    RETURN QUERY EXECUTE format($q$
        WITH r AS (SELECT CASE WHEN BTRIM(%1$I::text) ~ '^[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)$'
                               THEN BTRIM(%1$I::text)::numeric END AS val FROM %2$I.%3$I),
        c AS (SELECT CASE WHEN BTRIM(%1$I::text) ~ '^[+-]?([0-9]+([.][0-9]*)?|[.][0-9]+)$'
                               THEN BTRIM(%1$I::text)::numeric END AS val FROM %4$I.%5$I),
        rb AS (SELECT CASE WHEN val IS NULL THEN '[MISSING]'
                           ELSE 'BIN_' || LPAD(((SELECT COUNT(*) FROM unnest($1) e WHERE e < r.val) + 1)::text, 2, '0') END AS bin
               FROM r),
        cb AS (SELECT CASE WHEN val IS NULL THEN '[MISSING]'
                           ELSE 'BIN_' || LPAD(((SELECT COUNT(*) FROM unnest($1) e WHERE e < c.val) + 1)::text, 2, '0') END AS bin
               FROM c),
        rcnt AS (SELECT bin, COUNT(*) AS cnt FROM rb GROUP BY bin),
        ccnt AS (SELECT bin, COUNT(*) AS cnt FROM cb GROUP BY bin),
        bins AS (SELECT 'BIN_' || LPAD(n::text, 2, '0') AS bin FROM generate_series(1, cardinality($1) + 1) n
                 UNION SELECT '[MISSING]'),
        d AS (SELECT b.bin,
                     COALESCE(rcnt.cnt, 0)::numeric / NULLIF((SELECT COUNT(*) FROM r), 0) AS rs,
                     COALESCE(ccnt.cnt, 0)::numeric / NULLIF((SELECT COUNT(*) FROM c), 0) AS cs
              FROM bins b LEFT JOIN rcnt ON rcnt.bin = b.bin LEFT JOIN ccnt ON ccnt.bin = b.bin)
        SELECT bin, ROUND(rs * 100, 4), ROUND(cs * 100, 4),
               (GREATEST(cs, 0.000001) - GREATEST(rs, 0.000001)) * LN(GREATEST(cs, 0.000001) / GREATEST(rs, 0.000001))
        FROM d ORDER BY bin
    $q$, p_column, p_ref_schema, p_ref_table, p_cur_schema, p_cur_table) USING v_edges;
END $$;
