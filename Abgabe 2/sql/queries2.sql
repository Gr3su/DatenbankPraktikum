-- ##########################
-- (1) simple filtering on single JSONB fields
-- ##########################

SELECT title, sentiment
FROM article
WHERE sentiment = 'negative';


-- ##########################
-- (2) extracting JSONB list fields into PostgreSQL arrays
-- ##########################

SELECT a.title AS title, ARRAY_AGG(t.name) AS topics
FROM article AS a JOIN article_topic AS ant ON (a.id = ant.article_id) JOIN topic AS t ON (ant.topic_id = t.id)
GROUP BY a.id;


-- ##########################
-- (3) full-text search (exact and regular expressions) in articles and their headlines
-- ##########################
-- tsvector is a data type that is optimized for text search. It stores lexemes (normalized words) and their positions in the document.
-- tsquery is a data type that represents a text search query. It can be used to search for lexemes in a tsvector.
-- lexems are the normalized forms of words, which are used for searching. For example, the lexeme for "running" is "run".

-- 3.1 Exact Search
-- 1. Titel: 'Obama' (Englisch)
SELECT title
FROM article
WHERE to_tsvector('english', title) @@ to_tsquery('english', 'Obama');

-- 2. Titel: 'climate change policy' (Englisch)
SELECT title
FROM article
WHERE to_tsvector('english', title) @@ phraseto_tsquery('english', 'climate change policy');

-- 3. Titel: 'Union Berlin' (Deutsch)
SELECT title
FROM article
WHERE to_tsvector('german', title) @@ phraseto_tsquery('german', 'Union Berlin');

-- 4. Text: 'Obama' (Englisch)
SELECT text
FROM article
WHERE to_tsvector('english', text) @@ to_tsquery('english', 'Obama');

-- 5. Text: 'climate change policy' (Englisch)
SELECT text
FROM article
WHERE to_tsvector('english', text) @@ phraseto_tsquery('english', 'climate change policy');

SELECT text
FROM article
WHERE to_tsvector('german', text) @@ phraseto_tsquery('german', 'Union Berlin');

-- 3.2 RegEx Search
SELECT title
FROM article
WHERE title ~* '\yPoliti[a-z]\y';

SELECT title
FROM article
WHERE title ~* '\y202[0-9]\y';

SELECT title
FROM article
WHERE title ~* '\y[a-zA-Z]{5}\y';

SELECT text
FROM article
WHERE text ~* '\yPoliti[a-z]\y';

SELECT text
FROM article
WHERE text ~* '\y202[0-9]\y';

SELECT text
FROM article
WHERE text ~* '\y[a-zA-Z]{10}\y';


-- ##########################
-- (4) grouping articles by publication date at different granularities (hour, day, week, ...)
-- ##########################

-- Gruppiert nach exaktem match.
SELECT COUNT(*) AS anzahl, publication_date
FROM article
GROUP BY publication_date
ORDER BY anzahl DESC;

-- Gruppiert nach Monat
SELECT COUNT(*) AS anzahl, date_trunc('month', publication_date)::date AS zeitraum
FROM article
WHERE publication_date IS NOT NULL
GROUP BY zeitraum
ORDER BY zeitraum;

-- Gruppiert nach Woche
SELECT COUNT(*) AS Anzahl, date_trunc('week', (a.publication_date)::timestamptz) AS zeitraum
FROM article a
GROUP BY zeitraum
ORDER BY Zeitraum;

-- Gruppiert nach Tag
SELECT COUNT(*) AS anzahl, publication_date::date AS zeitraum
FROM article
WHERE publication_date IS NOT NULL
GROUP BY zeitraum
ORDER BY anzahl DESC;

-- Gruppiert nach Stunde
SELECT COUNT(*) AS anzahl, date_trunc('hour', publication_date) AS zeitraum
FROM article
WHERE publication_date IS NOT NULL
GROUP BY zeitraum
ORDER BY anzahl DESC;


-- ##########################
-- (5) grouping articles by topics, authors, . . .
-- ##########################

-- group by topic
SELECT COUNT(*) AS num_of_articles, t.name
FROM article_topic a_t JOIN topic t on a_t.topic_id = t.id
GROUP BY t.id
ORDER BY num_of_articles DESC;

-- group by author (by id, empty author has no id)
SELECT COUNT(*) AS num_of_articles, LEFT(a.name, 50) 
FROM article_author a_a JOIN author a ON a_a.author_id = a.id
GROUP BY a.id
ORDER BY num_of_articles DESC;

-- group by locations mentioned as entity
SELECT COUNT(*) AS num_of_articles, l.name
FROM article_location a_l JOIN location l ON a_l.location_id = l.id
GROUP BY l.id
ORDER BY num_of_articles DESC;


-- ##########################
-- (6) length of texts
-- ##########################

SELECT title, LENGTH(text) AS textlength
FROM article
WHERE text IS NOT null
ORDER BY textlength DESC;


-- SELECT COUNT(*) AS count, LENGTH(text) AS textlength
-- FROM article
-- GROUP BY textlength
-- ORDER BY textlength DESC;


-- ##########################
-- (7) number of occurrences of strings in texts
-- ##########################

SELECT title, REGEXP_COUNT(text, 'trump') AS word_count
FROM article
ORDER BY word_count;

-- alternative:
SELECT SUM((LENGTH(text) - LENGTH(REPLACE(LOWER(text), LOWER('trump'), ''))) / LENGTH('trump')) AS word_counted
FROM article;


-- ##########################
-- (8) number of words, sentences, . . . in texts
-- ##########################

-- 8.1 number of words in texts
-- is only returning 1 for every entrie, pls fix
SELECT LEFT(title, 50), array_length(string_to_array(text, '\S+'), 1) AS word_count
FROM article
WHERE text IS NOT null
ORDER BY word_count DESC;

-- alternative:
SELECT REGEXP_COUNT(text, '\S+') AS word_count
FROM article
WHERE text IS NOT null
ORDER BY word_count DESC;


-- 8.2 number of sentences in texts
-- is only returning 0 for every entrie, pls fix
SELECT LEFT(title, 50) , REGEXP_COUNT(text, '\b[^.!?]+[.!?]+') AS sentence_count
FROM article
WHERE text IS NOT null
ORDER BY sentence_count DESC;

-- alternative:
SELECT REGEXP_COUNT(text, '[A-Z][^.A-Z]*\.') AS num_sentences
FROM article
WHERE text IS NOT null
ORDER BY num_sentences DESC;


-- ######################################
-- Own queries
-- ######################################

-- ######################################
-- Most common topics of articles
-- ######################################
-- Awkward in former Database, because the english articles and Spiegel-articles are structured differently, the topics are in arrays and nested in the english articles

SELECT t.name, COUNT(*) AS occurences
FROM article AS a JOIN article_topic AS ant ON (a.id = ant.article_id) JOIN topic AS t ON (ant.topic_id = t.id)
GROUP BY t.id
ORDER BY occurences DESC;


-- ######################################
-- Sentiments towards mentioned persons
-- ######################################
-- Awkward in former Database, because the people mentioned are in arrays and nested as well and connecting them with the sentiments would have been even more expansive


SELECT p.name AS person_name, neg.negative_count, pos.positive_count, neu.neutral_count, positive_count - negative_count AS difference
FROM (SELECT person_id, COUNT(*) AS negative_count
    FROM article_person 
    WHERE Sentiment = 'negative'
    GROUP BY person_id) AS neg
NATURAL JOIN (SELECT person_id, COUNT(*) AS positive_count
    FROM article_person 
    WHERE Sentiment = 'positive'
    GROUP BY person_id) AS pos
NATURAL JOIN (SELECT person_id, COUNT(*) AS neutral_count
    FROM article_person 
    WHERE Sentiment = 'neutral'
    GROUP BY person_id) AS neu
JOIN person AS p ON (neu.person_id = p.id)
ORDER BY difference DESC;


-- ######################################
-- Newest articles for a topic
-- ######################################
-- Awkward in JSONB: topics are arrays inside every document (unnest each document), English topics look like
-- "Politics->government", and the date is in 'date_published' (Spiegel) or 'published' (English).
-- Relational: one join over article_topic, which can be supported by a plain B-tree index on topic_id
-- (see optimizations/index_article_topic_topic_id.sql, benchmark: benchmarks/10_newest_articles_by_topic.sql).

SELECT a.title, a.publication_date
FROM article_topic at
JOIN article a ON a.id = at.article_id
WHERE at.topic_id = (SELECT id FROM topic WHERE name = 'Klimakrise' AND parent_id IS NULL)
ORDER BY a.publication_date DESC
LIMIT 10;
