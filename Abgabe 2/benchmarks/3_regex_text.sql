\set idx random(1, 3)
-- VSCode syntax highlighting might be doing wierd things here, but the code works
SELECT quote_literal((ARRAY['\yPoliti[a-z]\y', '\y202[0-9]\y', '\y[a-zA-Z]{5}\y'])[:idx]) AS search_regex \gset

SELECT text
FROM article
WHERE text ~* :search_regex;
