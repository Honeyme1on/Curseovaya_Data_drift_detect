
-- таблицы отчётов и главная функция detect_drift()

CREATE TABLE IF NOT EXISTS drift.drift_reports (
    report_id              BIGSERIAL PRIMARY KEY,
    reference_table        TEXT NOT NULL,
    current_table          TEXT NOT NULL,
    analysis_date          TIMESTAMPTZ NOT NULL DEFAULT now(),
    features_total         INT,
    features_drifted       INT,
    features_warning       INT,
    drift_share_threshold  NUMERIC,
    dataset_drift          BOOLEAN
);
CREATE TABLE IF NOT EXISTS drift.drift_metrics (
    report_id     BIGINT NOT NULL REFERENCES drift.drift_reports(report_id) ON DELETE CASCADE,
    feature_name  TEXT NOT NULL,
    feature_type  TEXT NOT NULL,
    metric_name   TEXT NOT NULL,
    metric_value  NUMERIC,
    p_value       DOUBLE PRECISION,
    status        TEXT NOT NULL,           -- ok | warning | drift | info
    PRIMARY KEY (report_id, feature_name, metric_name)
);

CREATE OR REPLACE FUNCTION drift.detect_drift(
    p_ref_schema TEXT, p_ref_table TEXT, p_cur_schema TEXT, p_cur_table TEXT,
    p_exclude TEXT[] DEFAULT '{}',
    p_psi_warn NUMERIC DEFAULT 0.1, p_psi_alert NUMERIC DEFAULT 0.25,
    p_alpha NUMERIC DEFAULT 0.05, p_dataset_share NUMERIC DEFAULT 0.5, p_bins INT DEFAULT 10)
RETURNS TABLE (o_report_id BIGINT, o_feature TEXT, o_feature_type TEXT, o_metric TEXT,
               o_value NUMERIC, o_p_value DOUBLE PRECISION, o_status TEXT)
LANGUAGE plpgsql AS $$
DECLARE
    v_report BIGINT; f RECORD; v_psi NUMERIC; v_ks RECORD; v_chi RECORD;
    v_total INT; v_drifted INT; v_warning INT;
BEGIN
    INSERT INTO drift.drift_reports (reference_table, current_table, drift_share_threshold)
    VALUES (format('%I.%I', p_ref_schema, p_ref_table), format('%I.%I', p_cur_schema, p_cur_table), p_dataset_share)
    RETURNING report_id INTO v_report;

    -- тип каждого признака определяется один раз на таблицу
    DROP TABLE IF EXISTS _t_ref; DROP TABLE IF EXISTS _t_cur;
    CREATE TEMP TABLE _t_ref ON COMMIT DROP AS SELECT column_name, detected_type FROM drift.detect_column_types(p_ref_schema, p_ref_table);
    CREATE TEMP TABLE _t_cur ON COMMIT DROP AS SELECT column_name, detected_type FROM drift.detect_column_types(p_cur_schema, p_cur_table);

    FOR f IN SELECT r.column_name AS col FROM _t_ref r JOIN _t_cur c USING (column_name)
             WHERE r.detected_type <> c.detected_type AND NOT (r.column_name = ANY(p_exclude))
    LOOP
        RAISE NOTICE 'Столбец % пропущен: типы в таблицах различаются', f.col;
    END LOOP;

    FOR f IN SELECT r.column_name AS col, r.detected_type AS typ
             FROM _t_ref r JOIN _t_cur c ON c.column_name = r.column_name AND c.detected_type = r.detected_type
             WHERE r.detected_type IN ('numeric', 'categorical') AND NOT (r.column_name = ANY(p_exclude))
             ORDER BY r.column_name
    LOOP
        IF f.typ = 'numeric' THEN
            SELECT SUM(psi_component) INTO v_psi
            FROM drift.numeric_psi_q(p_ref_schema, p_ref_table, p_cur_schema, p_cur_table, f.col, p_bins);
            INSERT INTO drift.drift_metrics VALUES (v_report, f.col, f.typ, 'psi', ROUND(v_psi, 6), NULL,
                CASE WHEN v_psi >= p_psi_alert THEN 'drift' WHEN v_psi >= p_psi_warn THEN 'warning' ELSE 'ok' END);

            SELECT * INTO v_ks FROM drift.numeric_ks(p_ref_schema, p_ref_table, p_cur_schema, p_cur_table, f.col);
            INSERT INTO drift.drift_metrics VALUES (v_report, f.col, f.typ, 'ks', v_ks.ks_statistic, v_ks.p_value,
                CASE WHEN v_ks.p_value < p_alpha THEN 'drift' ELSE 'ok' END);
        ELSE
            SELECT SUM(psi_component) INTO v_psi
            FROM drift.categorical_psi(p_ref_schema, p_ref_table, p_cur_schema, p_cur_table, f.col);
            INSERT INTO drift.drift_metrics VALUES (v_report, f.col, f.typ, 'psi', ROUND(v_psi, 6), NULL,
                CASE WHEN v_psi >= p_psi_alert THEN 'drift' WHEN v_psi >= p_psi_warn THEN 'warning' ELSE 'ok' END);

            SELECT * INTO v_chi FROM drift.categorical_chi2(p_ref_schema, p_ref_table, p_cur_schema, p_cur_table, f.col);
            INSERT INTO drift.drift_metrics VALUES (v_report, f.col, f.typ, 'chi2', v_chi.chi2_statistic, v_chi.p_value,
                CASE WHEN v_chi.p_value < p_alpha THEN 'drift' ELSE 'ok' END);
            INSERT INTO drift.drift_metrics VALUES (v_report, f.col, f.typ, 'cramers_v', v_chi.cramers_v, NULL, 'info');
        END IF;
    END LOOP;

    SELECT COUNT(DISTINCT feature_name),
           COUNT(DISTINCT feature_name) FILTER (WHERE feature_name IN (SELECT feature_name FROM drift.drift_metrics WHERE report_id = v_report AND status = 'drift')),
           COUNT(DISTINCT feature_name) FILTER (WHERE feature_name IN (SELECT feature_name FROM drift.drift_metrics WHERE report_id = v_report AND status = 'warning')
                                                 AND feature_name NOT IN (SELECT feature_name FROM drift.drift_metrics WHERE report_id = v_report AND status = 'drift'))
    INTO v_total, v_drifted, v_warning
    FROM drift.drift_metrics WHERE report_id = v_report;

    UPDATE drift.drift_reports
    SET features_total = v_total, features_drifted = v_drifted, features_warning = v_warning,
        dataset_drift = (v_total > 0 AND v_drifted::numeric / v_total >= p_dataset_share)
    WHERE report_id = v_report;

    RETURN QUERY SELECT m.report_id, m.feature_name, m.feature_type, m.metric_name, m.metric_value, m.p_value, m.status
                 FROM drift.drift_metrics m WHERE m.report_id = v_report ORDER BY m.feature_name, m.metric_name;
END $$;

-- Представление: статус каждого признака по последнему отчёту
CREATE OR REPLACE VIEW drift.v_drift_features AS
SELECT m.report_id, m.feature_name, m.feature_type,
       CASE WHEN bool_or(m.status = 'drift') THEN 'drift'
            WHEN bool_or(m.status = 'warning') THEN 'warning' ELSE 'ok' END AS feature_status,
       string_agg(m.metric_name || '=' || m.metric_value::text, ', ' ORDER BY m.metric_name) AS metrics
FROM drift.drift_metrics m GROUP BY m.report_id, m.feature_name, m.feature_type;
