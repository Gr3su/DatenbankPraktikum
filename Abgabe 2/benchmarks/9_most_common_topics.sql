SELECT t.name, COUNT(*) AS occurences
FROM article AS a JOIN article_topic AS ant ON (a.id = ant.article_id) JOIN topic AS t ON (ant.topic_id = t.id)
GROUP BY t.id
ORDER BY occurences DESC;
