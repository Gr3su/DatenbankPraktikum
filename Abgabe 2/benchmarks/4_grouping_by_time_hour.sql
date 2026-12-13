SELECT COUNT(*) AS anzahl, date_trunc('hour', publication_date) AS zeitraum
FROM article
WHERE publication_date IS NOT NULL
GROUP BY zeitraum
ORDER BY anzahl DESC;
