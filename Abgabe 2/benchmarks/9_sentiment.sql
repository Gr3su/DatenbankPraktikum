SELECT p.name AS person_name, neg.negative_count, pos.positive_count, neu.neutral_count, positive_count - negative_count AS difference
FROM (SELECT person_id, COUNT(*) AS negative_count
    FROM article_person 
    WHERE Sentiment = 'negativ'
    GROUP BY person_id) AS neg
NATURAL JOIN (SELECT person_id, COUNT(*) AS positive_count
    FROM article_person 
    WHERE Sentiment = 'positiv'
    GROUP BY person_id) AS pos
NATURAL JOIN (SELECT person_id, COUNT(*) AS neutral_count
    FROM article_person 
    WHERE Sentiment = 'neutral'
    GROUP BY person_id) AS neu
JOIN person AS p ON (neu.person_id = p.id)
ORDER BY difference DESC;
