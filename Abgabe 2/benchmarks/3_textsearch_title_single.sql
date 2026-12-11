\set idx random(1, 8)

SELECT quote_literal((ARRAY['trump', 'biden', 'climate', 'economy', 'germany', 'fish', 'datacenter'])[:idx]) AS search_word \gset

SELECT title
FROM article
WHERE to_tsvector('english', title) @@ to_tsquery('english', :search_word);
