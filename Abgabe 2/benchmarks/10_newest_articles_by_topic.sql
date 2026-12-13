-- Eigene Query: die 10 neuesten Artikel zu einem Topic.
-- topic.id ist fortlaufend (1..7296); nur 14 Topics haben keine Artikel.
\set topic_id random(1, 7296)

SELECT a.title, a.publication_date
FROM article_topic at
JOIN article a ON a.id = at.article_id
WHERE at.topic_id = :topic_id
ORDER BY a.publication_date DESC
LIMIT 10;
