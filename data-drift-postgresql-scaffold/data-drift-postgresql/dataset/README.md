# Dataset: Adult Census Income

В экспериментальной части используется набор Adult Census Income из UCI Machine Learning Repository:

<https://archive.ics.uci.edu/dataset/2/adult>

Скачайте архив с официальной страницы и используйте файл `adult.data`. Не добавляйте исходный файл в Git, если нет необходимости распространять данные: `.gitignore` уже исключает локальные `.data`, `.csv` и `.zip` файлы из этой папки.

## Импорт в PostgreSQL

Создайте таблицу `drift.adult_raw` с 15 текстовыми столбцами в следующем порядке:

```sql
CREATE SCHEMA IF NOT EXISTS drift;

CREATE TABLE drift.adult_raw (
    age TEXT,
    workclass TEXT,
    fnlwgt TEXT,
    education TEXT,
    education_num TEXT,
    marital_status TEXT,
    occupation TEXT,
    relationship TEXT,
    race TEXT,
    sex TEXT,
    capital_gain TEXT,
    capital_loss TEXT,
    hours_per_week TEXT,
    native_country TEXT,
    income TEXT
);
```

В pgAdmin 4 выберите таблицу `drift.adult_raw` → **Import/Export Data** и задайте:

- Import/Export: `Import`;
- Format: `csv`;
- Header: `No`;
- Delimiter: запятая `,`;
- Quote: `"`;
- Encoding: `UTF8`.

Расширение файла `.data` не мешает импорту в формате CSV: формат определяется разделителем и содержимым файла. После импорта проверьте количество строк:

```sql
SELECT COUNT(*) FROM drift.adult_raw;
```

Для используемого файла Adult ожидается 32 561 запись. В некоторых полях пропуски представлены символом `?`, а не SQL `NULL`; функции профилирования и метрик проекта учитывают `?` как пропуск.
