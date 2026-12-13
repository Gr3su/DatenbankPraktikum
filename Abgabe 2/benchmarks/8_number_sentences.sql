SELECT REGEXP_COUNT(text, '[A-Z][^.A-Z]*\.') AS num_sentences
FROM article
WHERE text IS NOT null
ORDER BY num_sentences DESC;
