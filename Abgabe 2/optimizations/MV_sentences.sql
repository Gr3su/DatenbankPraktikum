CREATE MATERIALIZED VIEW mv_article_sentences AS
SELECT 
    id,
    REGEXP_COUNT(text, '[A-Z][^.A-Z]*\.') AS num_sentences
FROM article
WHERE text IS NOT NULL
ORDER BY num_sentences DESC;
