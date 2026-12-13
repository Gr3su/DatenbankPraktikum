SELECT COUNT(*) AS num_of_articles, LEFT(a.name, 50) 
FROM article_author a_a JOIN author a ON a_a.author_id = a.id
GROUP BY a.id
ORDER BY num_of_articles DESC;
