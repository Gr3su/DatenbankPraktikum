SELECT COUNT(*) AS anzahl, publication_date
FROM article
GROUP BY publication_date
ORDER BY anzahl DESC;
