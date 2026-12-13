SELECT COUNT(*) AS anzahl, to_char(publication_date, 'YYYY-MM-DD HH24:00') AS zeitraum
FROM article
WHERE publication_date IS NOT NULL
GROUP BY zeitraum
ORDER BY anzahl DESC;
