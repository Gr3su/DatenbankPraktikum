4_grouping_by_time_exact.sql:
```sql
SELECT COUNT(*) AS anzahl, to_char(publication_date, 'YYYY-MM-DD') AS zeitraum
FROM article
WHERE publication_date IS NOT NULL
GROUP BY zeitraum
ORDER BY anzahl DESC;
```
---

Benchmark runtime for 4_grouping_by_time_exact.sql, without any optimization:

![](img/exact_no_index.png)
---
Benchmark runtime for 4_grouping_by_time_exact.sql, with index over publication_date:

![](img/exact_index.png)
---

Benchmark runtime for 4_grouping_by_time_day.sql, without any optimization:

![](img/day_old_index.png)
---

Benchmark runtime for 4_grouping_by_time_day.sql, with index over publication_date:

![](img/day_old_no_index.png)
---

4_grouping_by_time_exact.sql, optimized by using date type instead of casting date to str:
```sql
SELECT COUNT(*) AS anzahl, publication_date::date AS zeitraum
FROM article
WHERE publication_date IS NOT NULL
GROUP BY zeitraum
ORDER BY anzahl DESC;
```
---

Benchmark runtime for 4_grouping_by_time_day.sql after optimization, without index over publication_date:

![](img/day_new_no_index.png)
---
Benchmark runtime for 4_grouping_by_time_day.sql after optimization, with index over publication_date:

![](img/day_new_index.png)
