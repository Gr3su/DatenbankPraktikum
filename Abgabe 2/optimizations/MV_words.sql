CREATE MATERIALIZED VIEW mv_article_word_count AS
SELECT 
    id,
    REGEXP_COUNT(text, '\S+') AS word_count
FROM article
WHERE text IS NOT NULL
ORDER BY word_count DESC;
