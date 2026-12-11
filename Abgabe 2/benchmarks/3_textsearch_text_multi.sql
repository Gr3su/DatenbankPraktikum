\set idx random(1, 5)

SELECT quote_literal((ARRAY['climate change policy', 'artificial intelligence', 'renewable energy', 'interest rate hike', 'supply chain'])[:idx]) AS search_phrase \gset

SELECT text
FROM article
WHERE to_tsvector('english', text) @@ phraseto_tsquery('english', :search_phrase);
