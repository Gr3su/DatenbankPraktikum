SELECT COUNT(*) AS num_of_articles, t.name
FROM article_topic a_t JOIN topic t on a_t.topic_id = t.id
GROUP BY t.id
ORDER BY num_of_articles DESC;
