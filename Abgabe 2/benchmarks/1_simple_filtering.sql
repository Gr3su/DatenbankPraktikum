\set idx random(1,5)
SELECT quote_literal((ARRAY['positive', 'neutral', 'negative', 'mixed', 'none'])[:idx]) AS random_sentiment \gset

SELECT title, sentiment
FROM article
WHERE sentiment = :random_sentiment;