\set idx random(1, 3)
-- VSCode syntax highlighter might be doing wierd things here, but the code works
SELECT quote_literal((ARRAY['\yPoliti[a-z]\y', '\y202[0-9]\y', '\y[a-zA-Z]{5}\y'])[:idx]) AS search_regex \gset

SELECT title
FROM article
WHERE title ~* '\yPoliti[a-z]\y';
