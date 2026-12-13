SELECT a.title AS title, ARRAY_AGG(t.name) AS topics
FROM article AS a JOIN article_topic AS ant ON (a.id = ant.article_id) JOIN topic AS t ON (ant.topic_id = t.id)
GROUP BY a.id
