# SQL-модули

Положите сюда SQL-определения функций в порядке зависимостей.

1. `01_profiling.sql` — `drift.profile_table()` и `drift.detect_column_types()`; здесь же создаётся схема `drift`.
2. `02_statistics.sql` — `drift.numeric_statistics()` и `drift.categorical_statistics()`.
3. `03_categorical_psi.sql` — `drift.categorical_psi()`.
4. `06_metrics.sql` — файл метрик, переданный в проект: вспомогательные функции гамма-функции и p-value, `numeric_ks()`, `categorical_chi2()`, `numeric_psi_q()`.
5. `07_detect.sql` — таблицы отчётов, `detect_drift()` и `v_drift_features`.

Важно: `07_detect.sql` вызывает функции из первых и третьего модулей. Без их определений главная функция не запустится. Проверяйте файлы в чистой тестовой базе после переноса кода.
