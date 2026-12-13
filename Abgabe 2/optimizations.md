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

---
---
---

**Optimizing by Materialized Views**

Counting words on all articles, without MV:

![](img/words_noMV.png)

---

[creating MV over words counted](optimizations/MV_words.sql)

---

[run new query utilizing the MV](benchmarks/8_number_words.sql)

---

Counting words on all articles, with MV:

![](img/words_MV.png)

---
---
---

**Optimizing by an index on a foreign key (own query: newest articles for a topic)**

[10_newest_articles_by_topic.sql](benchmarks/10_newest_articles_by_topic.sql), random topic per transaction:
```sql
\set topic_id random(1, 7296)

SELECT a.title, a.publication_date
FROM article_topic at
JOIN article a ON a.id = at.article_id
WHERE at.topic_id = :topic_id
ORDER BY a.publication_date DESC
LIMIT 10;
```

The primary key of `article_topic` is `(article_id, topic_id)`, so it cannot be used to search by `topic_id`.
PostgreSQL does not create indexes for foreign keys automatically, so every execution reads all ~250,000 rows
of `article_topic` (Seq Scan). Fix: [index on topic_id](optimizations/index_article_topic_topic_id.sql)
```sql
CREATE INDEX idx_article_topic_topic_id ON article_topic (topic_id);
```
Now the plan uses a Bitmap Index Scan and only touches the rows of the requested topic.

pgbench (10 clients, 4 jobs, 30 s):

| | transactions | latency avg | tps |
|---|---|---|---|
| without index | 22,125 | 13.562 ms | 737 |
| with index | 1,085,012 | 0.277 ms | 36,162 |

→ about 49× faster.
