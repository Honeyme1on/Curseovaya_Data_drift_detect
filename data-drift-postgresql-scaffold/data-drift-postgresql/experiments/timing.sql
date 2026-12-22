
-- timing.sql — замер времени detect_drift() 
-- Требуется drift.reference_data и drift.cur_edu (из 08_experiments.sql)
-- Время смотри в pgAdmin после КАЖДОГО запуска (Messages /
-- строка состояния: «Query returned successfully in … »).


-- 1) Подготовка таблиц большего объёма (выполнить один раз, F5)
DROP TABLE IF EXISTS drift.ref_x5, drift.cur_x5, drift.ref_x10, drift.cur_x10;
CREATE TABLE drift.ref_x5  AS SELECT r.* FROM drift.reference_data r, generate_series(1, 5);
CREATE TABLE drift.cur_x5  AS SELECT c.* FROM drift.cur_edu c,        generate_series(1, 5);
CREATE TABLE drift.ref_x10 AS SELECT r.* FROM drift.reference_data r, generate_series(1, 10);
CREATE TABLE drift.cur_x10 AS SELECT c.* FROM drift.cur_edu c,        generate_series(1, 10);

-- 2) Замеры: выделяй ПО ОДНОМУ запросу и жми F5. Каждый запускай 3 раза,
--    первый прогон отбрасывай, бери среднее или медиану остальных.

-- ×1
SELECT count(*) FROM drift.detect_drift('drift','reference_data','drift','cur_edu');
-- ×5
SELECT count(*) FROM drift.detect_drift('drift','ref_x5','drift','cur_x5');
-- ×10
SELECT count(*) FROM drift.detect_drift('drift','ref_x10','drift','cur_x10');

-- 3) Уборка: удалить служебные отчёты и таблицы
DELETE FROM drift.drift_reports WHERE reference_table IN ('drift.ref_x5','drift.ref_x10');
DROP TABLE IF EXISTS drift.ref_x5, drift.cur_x5, drift.ref_x10, drift.cur_x10;
