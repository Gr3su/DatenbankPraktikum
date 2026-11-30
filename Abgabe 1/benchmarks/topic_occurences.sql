EXPLAIN ANALYSE

SELECT t.topic, COUNT(*) AS occurences
FROM articles AS a CROSS JOIN LATERAL jsonb_array_elements_text(a.article -> 'topics') AS t(topic) -- Extract the Array into a List
WHERE NOT isenglisharticle
GROUP BY t.topic
ORDER BY occurences DESC
LIMIT 100
