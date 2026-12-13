SELECT REGEXP_COUNT(text, '\S+') AS word_count
FROM article
WHERE text IS NOT null
ORDER BY word_count DESC;
