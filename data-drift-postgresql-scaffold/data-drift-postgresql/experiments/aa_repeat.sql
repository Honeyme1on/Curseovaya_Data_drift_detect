
-- aa_repeat.sql — 40 случайных делений A/A 
-- Отчёты этого прогона удаляются из drift_reports в конце,
-- результаты остаются в drift.aa_results.

CREATE TEMP TABLE IF NOT EXISTS _r0 AS
    SELECT COALESCE(MAX(report_id), 0) AS m FROM drift.drift_reports;

SELECT setseed(0.1);
DROP TABLE IF EXISTS drift.aa_results;
CREATE TABLE drift.aa_results (
    it INT, feature TEXT, metric TEXT, v NUMERIC, p DOUBLE PRECISION, status TEXT);

DO $$
DECLARE i INT;
BEGIN
  FOR i IN 1..40 LOOP
    DROP TABLE IF EXISTS drift.ref_aa, drift.cur_aa, _s;
    CREATE TEMP TABLE _s AS SELECT *, random() AS r FROM drift.adult_raw;
    CREATE TABLE drift.ref_aa AS
      SELECT age, workclass, fnlwgt, education, education_num, marital_status, occupation,
             relationship, race, sex, capital_gain, capital_loss, hours_per_week, native_country, income
      FROM _s WHERE r < 0.5;
    CREATE TABLE drift.cur_aa AS
      SELECT age, workclass, fnlwgt, education, education_num, marital_status, occupation,
             relationship, race, sex, capital_gain, capital_loss, hours_per_week, native_country, income
      FROM _s WHERE r >= 0.5;
    INSERT INTO drift.aa_results
      SELECT i, o_feature, o_metric, o_value, o_p_value, o_status
      FROM drift.detect_drift('drift', 'ref_aa', 'drift', 'cur_aa');
  END LOOP;
END $$;

DELETE FROM drift.drift_reports WHERE report_id > (SELECT m FROM _r0);

-- ------------------------------------------------------------
-- Дальше запускай ПО ОДНОМУ (выделить запрос → F5):
-- ------------------------------------------------------------

-- 1) Таблица 3.4: доля срабатываний по метрикам
SELECT metric, COUNT(*) AS tests,
       COUNT(*) FILTER (WHERE status = 'drift') AS flagged,
       ROUND(100.0 * COUNT(*) FILTER (WHERE status = 'drift') / COUNT(*), 1) AS pct_flagged
FROM drift.aa_results WHERE metric IN ('psi', 'ks', 'chi2')
GROUP BY metric ORDER BY metric;

-- 2) Разбиений, где помечен хотя бы один признак
SELECT COUNT(DISTINCT it) FILTER (WHERE status = 'drift') AS runs_with_any_drift,
       COUNT(DISTINCT it) AS runs
FROM drift.aa_results;

-- 3) То же с поправкой Бонферрони (alpha / 15)
SELECT COUNT(DISTINCT it) FILTER (WHERE metric IN ('ks','chi2') AND p < 0.05/15.0) AS runs_any_bonferroni
FROM drift.aa_results;

-- 4) «Уровень шума»: максимумы метрик в A/A
SELECT metric, ROUND(MAX(v), 6) AS max_value
FROM drift.aa_results WHERE metric IN ('psi', 'cramers_v', 'ks')
GROUP BY metric;
