\set idx random(1, 8)

SELECT quote_literal((ARRAY['trump', 'biden', 'climate', 'economy', 'germany', 'fish', 'datacenter', 'Merkel'])[:idx]) AS search_word \gset


SELECT SUM((LENGTH(text) - LENGTH(REPLACE(LOWER(text), LOWER(:search_word), ''))) / LENGTH(:search_word)) AS word_counted
FROM article
WHERE text IS NOT null
ORDER BY word_counted;