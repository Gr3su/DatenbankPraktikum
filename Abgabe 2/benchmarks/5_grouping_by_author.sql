SELECT agg.num_of_articles, LEFT(a.name, 50)
FROM (
    SELECT author_id, COUNT(*) AS num_of_articles
    FROM article_author
    GROUP BY author_id
) agg
JOIN author a ON agg.author_id = a.id
ORDER BY agg.num_of_articles DESC;
