/*
* simple filtering on single JSONB fields
*/
SELECT title, sentiment
FROM article
WHERE sentiment = 'negativ'

/*
* extracting JSONB list fields into PostgreSQL arrays
*/






/*
* length of texts
*/
SELECT title, LENGTH(text)
FROM article

/*
* number of occurrences of strings in texts
*/
SELECT title, REGEXP_COUNT(text, 'trump') AS word_count
FROM article
ORDER BY word_count;

/*
* number of words in texts
*/
SELECT title, array_length(string_to_array(text, '\S+'), 1) AS word_count
FROM article
ORDER BY word_count;

/*
* number of sentences in texts
*/
SELECT title, REGEXP_COUNT(text, '\b[^.!?]+[.!?]+') AS sentence_count
FROM article
ORDER BY sentence_count;

/*
* ######################################
* Own queries
* ######################################
*/

/*
* Most common topics of articles
* Awkward in former Database, because the english articles and Spiegel-articles are structured differently, the topics are in arrays and nested in the english articles
*/
SELECT t.name, COUNT(*) AS occurences
FROM article AS a JOIN article_topic AS ant ON (a.id = ant.article_id) JOIN topic AS t ON (ant.topic_id = t.id)
GROUP BY t.id
ORDER BY occurences DESC
LIMIT 100
