
-- experiments.sql — сценарии дрейфа на Adult + запуск detect_drift()
-- Требуются: drift.adult_raw, модули 06_metrics.sql и 07_detect.sql

SELECT setseed(0.42);
DROP TABLE IF EXISTS drift.reference_data, drift.current_data, drift.cur_edu, drift.cur_age, drift.cur_hours, drift.cur_cg, drift.cur_sex, drift.cur_miss, drift.ref_aa, drift.cur_aa;
CREATE TABLE drift.reference_data AS SELECT * FROM drift.adult_raw;
-- E1 education: 3000 HS-grad -> Some-college
CREATE TABLE drift.cur_edu AS SELECT * FROM drift.reference_data;
UPDATE drift.cur_edu SET education=' Some-college' WHERE ctid IN (SELECT ctid FROM drift.cur_edu WHERE BTRIM(education)='HS-grad' ORDER BY random() LIMIT 3000);
-- E2 age +10 для 5000 случайных строк
CREATE TABLE drift.cur_age AS SELECT * FROM drift.reference_data;
UPDATE drift.cur_age SET age=(BTRIM(age)::int+10)::text WHERE ctid IN (SELECT ctid FROM drift.cur_age ORDER BY random() LIMIT 5000);
-- E3 hours_per_week: рост разброса (x1.5 относительно 40), для всех строк
CREATE TABLE drift.cur_hours AS SELECT * FROM drift.reference_data;
UPDATE drift.cur_hours SET hours_per_week=GREATEST(1,LEAST(99,round(40+(BTRIM(hours_per_week)::numeric-40)*1.5)))::int::text;
-- E4 capital_gain: положительные значения x2
CREATE TABLE drift.cur_cg AS SELECT * FROM drift.reference_data;
UPDATE drift.cur_cg SET capital_gain=(BTRIM(capital_gain)::numeric*2)::bigint::text WHERE BTRIM(capital_gain)::numeric>0;
-- E5 sex: 2000 Female -> Male
CREATE TABLE drift.cur_sex AS SELECT * FROM drift.reference_data;
UPDATE drift.cur_sex SET sex=' Male' WHERE ctid IN (SELECT ctid FROM drift.cur_sex WHERE BTRIM(sex)='Female' ORDER BY random() LIMIT 2000);
-- E6 workclass: рост доли пропусков ('?') на 3000 строк
CREATE TABLE drift.cur_miss AS SELECT * FROM drift.reference_data;
UPDATE drift.cur_miss SET workclass=' ?' WHERE ctid IN (SELECT ctid FROM drift.cur_miss WHERE BTRIM(workclass)<>'?' ORDER BY random() LIMIT 3000);
-- E0 A/A
CREATE TEMP TABLE _s AS SELECT *, random() r FROM drift.adult_raw;
CREATE TABLE drift.ref_aa AS SELECT age,workclass,fnlwgt,education,education_num,marital_status,occupation,relationship,race,sex,capital_gain,capital_loss,hours_per_week,native_country,income FROM _s WHERE r<0.5;
CREATE TABLE drift.cur_aa AS SELECT age,workclass,fnlwgt,education,education_num,marital_status,occupation,relationship,race,sex,capital_gain,capital_loss,hours_per_week,native_country,income FROM _s WHERE r>=0.5;

-- Очистка прежних отчётов 
TRUNCATE drift.drift_metrics, drift.drift_reports RESTART IDENTITY CASCADE;

-- Запуск проверок (A/A и шесть сценариев)
SELECT count(*) FROM drift.detect_drift('drift','ref_aa','drift','cur_aa');
SELECT count(*) FROM drift.detect_drift('drift','reference_data','drift','cur_edu');
SELECT count(*) FROM drift.detect_drift('drift','reference_data','drift','cur_age');
SELECT count(*) FROM drift.detect_drift('drift','reference_data','drift','cur_hours');
SELECT count(*) FROM drift.detect_drift('drift','reference_data','drift','cur_cg');
SELECT count(*) FROM drift.detect_drift('drift','reference_data','drift','cur_sex');
SELECT count(*) FROM drift.detect_drift('drift','reference_data','drift','cur_miss');

-- Сводка по отчётам
SELECT report_id, reference_table || ' vs ' || current_table AS pair,
       features_total, features_drifted, features_warning, dataset_drift
FROM drift.drift_reports ORDER BY report_id;

-- Метрики с признаком drift / warning
SELECT report_id, feature_name, metric_name, metric_value, p_value, status
FROM drift.drift_metrics WHERE status IN ('drift','warning') ORDER BY report_id, feature_name;

-- PSI по всем метрикам для изменённых признаков
SELECT report_id, feature_name, metric_name, metric_value, p_value, status
FROM drift.drift_metrics
WHERE feature_name IN ('education','age','hours_per_week','capital_gain','sex','workclass')
  AND metric_name <> 'cramers_v' AND report_id > 1
ORDER BY report_id, feature_name, metric_name;
