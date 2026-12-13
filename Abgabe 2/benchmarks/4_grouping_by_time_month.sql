SELECT COUNT(*) AS anzahl, date_trunc('month', publication_date)::date AS zeitraum
FROM article
WHERE publication_date IS NOT NULL
GROUP BY zeitraum
ORDER BY zeitraum;
