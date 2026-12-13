SELECT COUNT(*) AS num_of_articles, l.name
FROM article_location a_l JOIN location l ON a_l.location_id = l.id
GROUP BY l.id
ORDER BY num_of_articles DESC;
