SELECT COUNT(*) AS Anzahl, date_trunc('week', (a.publication_date)::timestamptz) AS zeitraum
FROM article a
GROUP BY zeitraum
ORDER BY Zeitraum;
