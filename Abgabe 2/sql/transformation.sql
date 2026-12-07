-- Transformation: articles (JSONB) -> relationale Tabellen (siehe tableCreation.sql)
--
-- Voraussetzungen:
--   * public.articles(article jsonb, isEnglishArticle boolean) ist befüllt (Abgabe 1)
--   * tableCreation.sql wurde in derselben Datenbank ausgeführt, die Tabellen sind leer
--
-- Das Skript läuft in einer Transaktion: entweder alles oder nichts.

BEGIN;

-- =====================================================================
-- Hilfsfunktionen (nur für diese Session, liegen in pg_temp)
-- =====================================================================

-- JSON-null / fehlende Felder / Skalare -> leeres Array,
-- damit jsonb_array_elements nicht mit "cannot extract elements from a scalar" abbricht.
CREATE FUNCTION pg_temp.arr(x jsonb) RETURNS jsonb
    LANGUAGE sql IMMUTABLE AS
$$ SELECT CASE WHEN jsonb_typeof(x) = 'array' THEN x ELSE '[]'::jsonb END $$;

-- Mapping der Sentiment-Werte auf das Enum. Alle im Datensatz vorkommenden Werte
-- (27 verschiedene, nur auf Artikelebene; Entities sind sauber) sind explizit behandelt:
--   * Groß-/Kleinschreibung und Leerzeichen werden ignoriert ('Neutral' -> neutral)
--   * Tippfehler / Abwandlungen werden korrigiert
--   * "kein Sentiment bestimmbar" -> 'none'
--   * Werte, die eigentlich Kategorien/Themen sind (crime, political, ...) -> NULL
--   * JSON null bzw. der String 'null' -> NULL (kein Sentiment geliefert)
CREATE FUNCTION pg_temp.to_sentiment(s text) RETURNS sentiment_typ
    LANGUAGE sql IMMUTABLE AS
$$ SELECT CASE lower(trim(s))
              WHEN 'positive'       THEN 'positive'::sentiment_typ
              WHEN 'posiive'        THEN 'positive'::sentiment_typ  -- Tippfehler
              WHEN 'negative'       THEN 'negative'::sentiment_typ
              WHEN 'negatively'     THEN 'negative'::sentiment_typ
              WHEN 'critical'       THEN 'negative'::sentiment_typ
              WHEN 'warn'           THEN 'negative'::sentiment_typ
              WHEN 'neutral'        THEN 'neutral'::sentiment_typ
              WHEN 'passive'        THEN 'neutral'::sentiment_typ
              WHEN 'informative'    THEN 'neutral'::sentiment_typ
              WHEN 'informational'  THEN 'neutral'::sentiment_typ
              WHEN 'mixed'          THEN 'mixed'::sentiment_typ
              WHEN 'none'           THEN 'none'::sentiment_typ
              WHEN 'unknown'        THEN 'none'::sentiment_typ
              WHEN 'undeclared'     THEN 'none'::sentiment_typ
              WHEN 'unnamed'        THEN 'none'::sentiment_typ
              WHEN 'unrecognizable' THEN 'none'::sentiment_typ
              -- alles andere (crime, disaster, political, social, human interest,
              -- breaking news, important, 'Crime, Law and Justice', 'null') -> NULL
          END $$;

-- =====================================================================
-- Quelldaten vorbereiten
-- =====================================================================

-- Spiegel-Artikel
CREATE TEMP TABLE src_de ON COMMIT DROP AS
SELECT article AS j
FROM public.articles
WHERE NOT isEnglishArticle;

-- Englische Datensätze: ~20.500 Duplikate (gleiche uuid) -> jeweils nur die neueste Version nach "updated".
-- Einmal materialisiert und für ALLE folgenden Inserts verwendet, damit keine Verknüpfungen
-- aus veralteten Duplikaten entstehen.
CREATE TEMP TABLE src_en_all ON COMMIT DROP AS
SELECT DISTINCT ON (article ->> 'uuid') article AS j
FROM public.articles
WHERE isEnglishArticle
ORDER BY article ->> 'uuid',
         NULLIF(article ->> 'updated', '')::timestamptz DESC NULLS LAST;

-- Aufteilen in Artikel (ord_in_thread = 0, uuid = thread.uuid) und Kommentare (ord_in_thread > 0).
-- Kommentare haben keine Topics, Kategorien, Entities oder Sentiment und landen in der Tabelle comment.
CREATE TEMP TABLE src_en ON COMMIT DROP AS
SELECT j FROM src_en_all WHERE COALESCE((j ->> 'ord_in_thread')::int, 0) = 0;

CREATE TEMP TABLE src_comment ON COMMIT DROP AS
SELECT j FROM src_en_all WHERE (j ->> 'ord_in_thread')::int > 0;

ANALYZE src_de;
ANALYZE src_en;
ANALYZE src_comment;

-- =====================================================================
-- Site (aus Artikeln und Kommentaren)
-- =====================================================================

INSERT INTO site_type (name)
SELECT 'news'
UNION
SELECT DISTINCT j -> 'thread' ->> 'site_type'
FROM src_en_all
WHERE NULLIF(j -> 'thread' ->> 'site_type', '') IS NOT NULL
ON CONFLICT (name) DO NOTHING;

-- Feste Site für den Spiegel
INSERT INTO site (name, url, country, type_id)
SELECT 'Spiegel', 'https://www.spiegel.de', 'DE', id
FROM site_type
WHERE name = 'news';

-- Englische Sites: thread.site; country/site_type von der neuesten Version
INSERT INTO site (name, url, country, type_id)
SELECT DISTINCT ON (j -> 'thread' ->> 'site')
       j -> 'thread' ->> 'site',
       'https://' || COALESCE(NULLIF(j -> 'thread' ->> 'site_full', ''), j -> 'thread' ->> 'site'),
       NULLIF(j -> 'thread' ->> 'country', ''),
       st.id
FROM src_en_all
LEFT JOIN site_type st ON st.name = j -> 'thread' ->> 'site_type'
WHERE NULLIF(j -> 'thread' ->> 'site', '') IS NOT NULL
ORDER BY j -> 'thread' ->> 'site',
         NULLIF(j ->> 'updated', '')::timestamptz DESC NULLS LAST
ON CONFLICT (name) DO NOTHING;

INSERT INTO site_category_value (name)
SELECT DISTINCT c
FROM src_en_all CROSS JOIN LATERAL
     jsonb_array_elements_text(pg_temp.arr(j -> 'thread' -> 'site_categories')) AS c
WHERE NULLIF(c, '') IS NOT NULL
ON CONFLICT (name) DO NOTHING;

INSERT INTO site_category (site_id, site_category_value_id)
SELECT DISTINCT s.id, v.id
FROM src_en_all CROSS JOIN LATERAL
     jsonb_array_elements_text(pg_temp.arr(j -> 'thread' -> 'site_categories')) AS c
JOIN site_category_value v ON v.name = c
JOIN site s ON s.name = j -> 'thread' ->> 'site'
ON CONFLICT DO NOTHING;

-- =====================================================================
-- Kategorien / Channel
-- =====================================================================

-- Englische Kategorien (17 Werte)
INSERT INTO category (name)
SELECT DISTINCT c
FROM src_en CROSS JOIN LATERAL
     jsonb_array_elements_text(pg_temp.arr(j -> 'categories')) AS c
WHERE NULLIF(c, '') IS NOT NULL
ON CONFLICT (name) DO NOTHING;

-- Channel (Spiegel): zuerst Hauptchannel ...
INSERT INTO channel (name, parent_id)
SELECT DISTINCT j ->> 'channel', NULL::bigint
FROM src_de
WHERE NULLIF(j ->> 'channel', '') IS NOT NULL
ON CONFLICT DO NOTHING;

-- ... dann Subchannel mit Verweis auf den Hauptchannel.
-- "default" ist ein Platzhalter für "kein Subchannel" (bei ~20.000 Artikeln) und wird
-- nicht angelegt; diese Artikel zeigen später direkt auf ihren Hauptchannel.
INSERT INTO channel (name, parent_id)
SELECT DISTINCT j ->> 'subchannel', p.id
FROM src_de
JOIN channel p ON p.name = j ->> 'channel' AND p.parent_id IS NULL
WHERE NULLIF(j ->> 'subchannel', '') IS NOT NULL
  AND j ->> 'subchannel' <> 'default'
ON CONFLICT DO NOTHING;

-- channel_category: von Hand gepflegte Zuordnung Spiegel-Channel -> englische Kategorie.
-- Gilt für Haupt- und Subchannel (parent_name = NULL -> Hauptchannel).
-- Channels ohne sinnvolle Entsprechung (Start, International, Tests, ...) bekommen keinen Eintrag.
-- Die Kategorien werden notfalls angelegt, damit die Zuordnung nicht von den Daten abhängt.
CREATE TEMP TABLE channel_category_map (parent_name text, channel_name text, category_name text) ON COMMIT DROP;
INSERT INTO channel_category_map VALUES
    (NULL,       'Politik',               'Politics'),
    (NULL,       'Ausland',               'Politics'),
    (NULL,       'Wirtschaft',            'Economy, Business and Finance'),
    (NULL,       'Sport',                 'Sport'),
    (NULL,       'Kultur',                'Arts, Culture and Entertainment'),
    (NULL,       'Wissenschaft',          'Science and Technology'),
    (NULL,       'Netzwelt',              'Science and Technology'),
    (NULL,       'Gesundheit',            'Health'),
    (NULL,       'Fitness',               'Health'),
    (NULL,       'Psychologie',           'Health'),
    (NULL,       'Job & Karriere',        'Labor'),
    (NULL,       'Reise',                 'Lifestyle and Leisure'),
    (NULL,       'Stil',                  'Lifestyle and Leisure'),
    (NULL,       'Effilee',               'Lifestyle and Leisure'),
    (NULL,       'Games',                 'Arts, Culture and Entertainment'),
    (NULL,       'Familie',               'Human Interest'),
    (NULL,       'Partnerschaft',         'Human Interest'),
    (NULL,       'Panorama',              'Human Interest'),
    ('Panorama', 'Justiz & Kriminalität', 'Crime, Law and Justice'),
    ('Panorama', 'Leute',                 'Human Interest'),
    ('Panorama', 'Gesellschaft',          'Social Issue'),
    ('Panorama', 'Bildung',               'Education');

INSERT INTO category (name)
SELECT DISTINCT category_name FROM channel_category_map
ON CONFLICT (name) DO NOTHING;

INSERT INTO channel_category (channel_id, category_id)
SELECT ch.id, c.id
FROM channel_category_map m
LEFT JOIN channel p ON p.name = m.parent_name AND p.parent_id IS NULL
JOIN channel ch ON ch.name = m.channel_name AND ch.parent_id IS NOT DISTINCT FROM p.id
JOIN category c ON c.name = m.category_name
WHERE m.parent_name IS NULL OR p.id IS NOT NULL   -- Parent nicht gefunden -> nicht auf Hauptchannel ausweichen
ON CONFLICT DO NOTHING;

-- =====================================================================
-- Topics
-- =====================================================================

-- Alle Topics als (parent_name, name) normalisieren:
--   Spiegel:  flach, kein Parent
--   Englisch: "Politics->government" -> parent 'Politics', name 'government'
--             (Topic ohne "->" ist selbst ein Top-Level-Topic)
CREATE TEMP TABLE topic_src ON COMMIT DROP AS
SELECT j ->> 'id' AS article_id, NULL::text AS parent_name, trim(t) AS name
FROM src_de CROSS JOIN LATERAL
     jsonb_array_elements_text(pg_temp.arr(j -> 'topics')) AS t
WHERE NULLIF(trim(t), '') IS NOT NULL
UNION
SELECT j ->> 'uuid',
       CASE WHEN position('->' IN t) > 0 THEN trim(split_part(t, '->', 1)) END,
       CASE WHEN position('->' IN t) > 0 THEN trim(substr(t, position('->' IN t) + 2)) ELSE trim(t) END
FROM src_en CROSS JOIN LATERAL
     jsonb_array_elements_text(pg_temp.arr(j -> 'topics')) AS t
WHERE NULLIF(trim(t), '') IS NOT NULL;

-- Topics werden ohne Rücksicht auf Groß-/Kleinschreibung dedupliziert ("Nato" = "NATO").
-- Gespeichert wird jeweils die häufigste Schreibweise.

-- Top-Level-Topics (inkl. aller Parents)
INSERT INTO topic (name, parent_id)
SELECT DISTINCT ON (lower(n)) n, NULL::int
FROM (SELECT name AS n FROM topic_src WHERE parent_name IS NULL
      UNION ALL
      SELECT parent_name FROM topic_src WHERE parent_name IS NOT NULL) x
WHERE NULLIF(n, '') IS NOT NULL
GROUP BY n
ORDER BY lower(n), count(*) DESC, n
ON CONFLICT DO NOTHING;

-- Untertopics
INSERT INTO topic (name, parent_id)
SELECT DISTINCT ON (lower(ts.name), p.id) ts.name, p.id
FROM topic_src ts
JOIN topic p ON lower(p.name) = lower(ts.parent_name) AND p.parent_id IS NULL
WHERE ts.parent_name IS NOT NULL
  AND NULLIF(ts.name, '') IS NOT NULL
GROUP BY ts.name, p.id
ORDER BY lower(ts.name), p.id, count(*) DESC, ts.name
ON CONFLICT DO NOTHING;

-- =====================================================================
-- Artikel
-- =====================================================================

INSERT INTO article (id, title, text, intro, publication_date, url, site_id, channel_id, sentiment, ai_allowed)
SELECT j ->> 'id',
       NULLIF(j -> 'headline' ->> 'main', ''),
       NULLIF(j ->> 'text', ''),
       NULLIF(j ->> 'intro', ''),
       NULLIF(j ->> 'date_published', '')::timestamptz,
       NULLIF(j ->> 'url', ''),
       (SELECT id FROM site WHERE name = 'Spiegel'),
       COALESCE(sub.id, main.id),    -- Subchannel, falls vorhanden, sonst Hauptchannel
       NULL,                         -- Sentiment nur Englisch
       NULL                          -- ai_allowed nur Englisch
FROM src_de
LEFT JOIN channel main ON main.name = j ->> 'channel' AND main.parent_id IS NULL
LEFT JOIN channel sub  ON sub.name = j ->> 'subchannel' AND sub.parent_id = main.id;

INSERT INTO article (id, title, text, intro, publication_date, url, site_id, channel_id, sentiment, ai_allowed)
SELECT j ->> 'uuid',
       NULLIF(j ->> 'title', ''),
       NULLIF(j ->> 'text', ''),
       NULL,                         -- intro nur Spiegel
       NULLIF(j ->> 'published', '')::timestamptz,
       NULLIF(j ->> 'url', ''),
       s.id,
       NULL,                         -- Channel nur Spiegel
       pg_temp.to_sentiment(j ->> 'sentiment'),
       (j ->> 'ai_allow')::boolean
FROM src_en
JOIN site s ON s.name = j -> 'thread' ->> 'site';

-- Kommentierte Artikel, die selbst nicht im Datensatz sind (~250): aus den thread-Feldern
-- anlegen. Der Artikel existiert, nur sein Text ist uns nicht bekannt -> text NULL.
INSERT INTO article (id, title, text, intro, publication_date, url, site_id, channel_id, sentiment, ai_allowed)
SELECT DISTINCT ON (j -> 'thread' ->> 'uuid')
       j -> 'thread' ->> 'uuid',
       NULLIF(j -> 'thread' ->> 'title', ''),
       NULL,
       NULL,
       NULLIF(j -> 'thread' ->> 'published', '')::timestamptz,
       NULLIF(j -> 'thread' ->> 'url', ''),
       s.id,
       NULL,
       NULL,
       NULL
FROM src_comment
JOIN site s ON s.name = j -> 'thread' ->> 'site'
WHERE NOT EXISTS (SELECT 1 FROM article a WHERE a.id = j -> 'thread' ->> 'uuid')
ORDER BY j -> 'thread' ->> 'uuid',
         NULLIF(j ->> 'updated', '')::timestamptz DESC NULLS LAST;

-- Kommentare
INSERT INTO comment (id, article_id, ord_in_thread, author, text, publication_date, url)
SELECT j ->> 'uuid',
       j -> 'thread' ->> 'uuid',
       (j ->> 'ord_in_thread')::int,
       NULLIF(trim(j ->> 'author'), ''),
       NULLIF(j ->> 'text', ''),
       NULLIF(j ->> 'published', '')::timestamptz,
       NULLIF(j ->> 'url', '')
FROM src_comment;

-- =====================================================================
-- Artikel-Verknüpfungen: Kategorien, Topics
-- =====================================================================

INSERT INTO article_category (article_id, category_id)
SELECT DISTINCT j ->> 'uuid', c.id
FROM src_en CROSS JOIN LATERAL
     jsonb_array_elements_text(pg_temp.arr(j -> 'categories')) AS cn
JOIN category c ON c.name = cn
ON CONFLICT DO NOTHING;

INSERT INTO article_topic (article_id, topic_id)
SELECT DISTINCT ts.article_id, t.id
FROM topic_src ts
LEFT JOIN topic p ON lower(p.name) = lower(ts.parent_name) AND p.parent_id IS NULL
JOIN topic t ON lower(t.name) = lower(ts.name) AND t.parent_id IS NOT DISTINCT FROM p.id
WHERE ts.parent_name IS NULL OR p.id IS NOT NULL   -- Parent nicht gefunden -> nicht auf Top-Level-Topic ausweichen
ON CONFLICT DO NOTHING;

-- =====================================================================
-- Spiegel: article_category aus den Topics und dem Channel ableiten
-- Von Hand gepflegte Zuordnung Topic -> englische Kategorie (bewusst ohne Regex,
-- weil z. B. 'hamas' auch 'Bahamas' trifft). Ein Artikel kann mehrere Kategorien bekommen.
-- =====================================================================

CREATE TEMP TABLE topic_category_map (topic_name text, category_name text) ON COMMIT DROP;
INSERT INTO topic_category_map VALUES
    -- Krieg / Konflikt
    ('Russlands Krieg gegen die Ukraine', 'War, Conflict and Unrest'),
    ('Israel-Gaza-Krieg',                 'War, Conflict and Unrest'),
    ('Krieg zwischen Israel und Iran',    'War, Conflict and Unrest'),
    ('Israel-Iran-Konflikt',              'War, Conflict and Unrest'),
    ('Nahostkonflikt',                    'War, Conflict and Unrest'),
    ('Krieg in Nahost - Videos',          'War, Conflict and Unrest'),
    ('Hamas',                             'War, Conflict and Unrest'),
    ('Hisbollah',                         'War, Conflict and Unrest'),
    ('Huthi',                             'War, Conflict and Unrest'),
    ('Krieg',                             'War, Conflict and Unrest'),
    ('Terrorismus',                       'War, Conflict and Unrest'),
    ('Islamistischer Terror',             'War, Conflict and Unrest'),
    ('Bürgerkrieg in Syrien',             'War, Conflict and Unrest'),
    ('Bürgerkrieg im Jemen',              'War, Conflict and Unrest'),
    ('Krieg im Kongo',                    'War, Conflict and Unrest'),
    ('Kriegsverbrechen',                  'War, Conflict and Unrest'),
    ('Waffenlieferungen',                 'War, Conflict and Unrest'),
    ('Atomkonflikt mit Nordkorea',        'War, Conflict and Unrest'),
    -- Politik
    ('Donald Trump',                      'Politics'),
    ('Wladimir Putin',                    'Politics'),
    ('Wolodymyr Selenskyj',               'Politics'),
    ('Benjamin Netanyahu',                'Politics'),
    ('Friedrich Merz',                    'Politics'),
    ('Olaf Scholz',                       'Politics'),
    ('Lars Klingbeil',                    'Politics'),
    ('CDU',                               'Politics'),
    ('CSU',                               'Politics'),
    ('SPD',                               'Politics'),
    ('FDP',                               'Politics'),
    ('Die Linke',                         'Politics'),
    ('Bündnis 90/Die Grünen',             'Politics'),
    ('Alternative für Deutschland (AfD)', 'Politics'),
    ('Bundestag',                         'Politics'),
    ('Bundestagswahl 2025',               'Politics'),
    ('Republikaner (USA)',                'Politics'),
    ('Europäische Union',                 'Politics'),
    ('Uno',                               'Politics'),
    ('Nato',                              'Politics'),
    ('Bundeswehr',                        'Politics'),
    -- Kriminalität / Justiz
    ('Kriminalität',                      'Crime, Law and Justice'),
    ('Polizei',                           'Crime, Law and Justice'),
    ('Justiz',                            'Crime, Law and Justice'),
    ('Drogenkrieg in Mexiko',             'Crime, Law and Justice'),
    -- Sonstige
    ('Bildung',                           'Education'),
    ('Bildungspolitik',                   'Education'),
    ('Klimakrise',                        'Environment'),
    ('Künstliche Intelligenz',            'Science and Technology'),
    ('Wirtschaft in Deutschland',         'Economy, Business and Finance'),
    ('Fußball-Bundesliga',                'Sport'),
    ('FC Bayern München',                 'Sport'),
    ('Film',                              'Arts, Culture and Entertainment'),
    ('Hollywood',                         'Arts, Culture and Entertainment');

INSERT INTO category (name)
SELECT DISTINCT category_name FROM topic_category_map
ON CONFLICT (name) DO NOTHING;

INSERT INTO article_category (article_id, category_id)
SELECT DISTINCT j ->> 'id', c.id
FROM src_de CROSS JOIN LATERAL
     jsonb_array_elements_text(pg_temp.arr(j -> 'topics')) AS t
JOIN topic_category_map m ON lower(m.topic_name) = lower(trim(t))   -- findet auch 'NATO'
JOIN category c ON c.name = m.category_name
ON CONFLICT DO NOTHING;

-- Spiegel: Kategorie des Channels übernehmen (channel_category).
-- Hat der Subchannel eine eigene Zuordnung, gilt nur diese (Panorama/Justiz & Kriminalität ->
-- Crime, Law and Justice, nicht zusätzlich Human Interest), sonst die des Hauptchannels.
INSERT INTO article_category (article_id, category_id)
SELECT DISTINCT a.id, cc.category_id
FROM article a
JOIN channel ch ON ch.id = a.channel_id
JOIN channel_category cc
  ON cc.channel_id = CASE WHEN EXISTS (SELECT 1 FROM channel_category x WHERE x.channel_id = ch.id)
                          THEN ch.id ELSE ch.parent_id END
ON CONFLICT DO NOTHING;

-- =====================================================================
-- Entities (nur Englisch): person, organization, location
-- Gleicher Name kann in einem Artikel mehrfach vorkommen -> DISTINCT ON (Artikel, Entity)
-- Namen werden ohne Rücksicht auf Groß-/Kleinschreibung dedupliziert, die häufigste Schreibweise gewinnt.
-- =====================================================================

-- Personen
INSERT INTO person (name)
SELECT DISTINCT ON (lower(trim(e ->> 'name'))) trim(e ->> 'name')
FROM src_en CROSS JOIN LATERAL
     jsonb_array_elements(pg_temp.arr(j -> 'entities' -> 'persons')) AS e
WHERE NULLIF(trim(e ->> 'name'), '') IS NOT NULL
GROUP BY trim(e ->> 'name')
ORDER BY lower(trim(e ->> 'name')), count(*) DESC, trim(e ->> 'name')
ON CONFLICT DO NOTHING;

INSERT INTO article_person (article_id, person_id, sentiment)
SELECT DISTINCT ON (j ->> 'uuid', p.id) j ->> 'uuid', p.id, pg_temp.to_sentiment(e ->> 'sentiment')
FROM src_en CROSS JOIN LATERAL
     jsonb_array_elements(pg_temp.arr(j -> 'entities' -> 'persons')) AS e
JOIN person p ON lower(p.name) = lower(trim(e ->> 'name'))
ORDER BY j ->> 'uuid', p.id;

-- Organisationen
INSERT INTO organization (name)
SELECT DISTINCT ON (lower(trim(e ->> 'name'))) trim(e ->> 'name')
FROM src_en CROSS JOIN LATERAL
     jsonb_array_elements(pg_temp.arr(j -> 'entities' -> 'organizations')) AS e
WHERE NULLIF(trim(e ->> 'name'), '') IS NOT NULL
GROUP BY trim(e ->> 'name')
ORDER BY lower(trim(e ->> 'name')), count(*) DESC, trim(e ->> 'name')
ON CONFLICT DO NOTHING;

INSERT INTO article_organization (article_id, organization_id, sentiment)
SELECT DISTINCT ON (j ->> 'uuid', o.id) j ->> 'uuid', o.id, pg_temp.to_sentiment(e ->> 'sentiment')
FROM src_en CROSS JOIN LATERAL
     jsonb_array_elements(pg_temp.arr(j -> 'entities' -> 'organizations')) AS e
JOIN organization o ON lower(o.name) = lower(trim(e ->> 'name'))
ORDER BY j ->> 'uuid', o.id;

-- Orte
INSERT INTO location (name)
SELECT DISTINCT ON (lower(trim(e ->> 'name'))) trim(e ->> 'name')
FROM src_en CROSS JOIN LATERAL
     jsonb_array_elements(pg_temp.arr(j -> 'entities' -> 'locations')) AS e
WHERE NULLIF(trim(e ->> 'name'), '') IS NOT NULL
GROUP BY trim(e ->> 'name')
ORDER BY lower(trim(e ->> 'name')), count(*) DESC, trim(e ->> 'name')
ON CONFLICT DO NOTHING;

INSERT INTO article_location (article_id, location_id, sentiment)
SELECT DISTINCT ON (j ->> 'uuid', l.id) j ->> 'uuid', l.id, pg_temp.to_sentiment(e ->> 'sentiment')
FROM src_en CROSS JOIN LATERAL
     jsonb_array_elements(pg_temp.arr(j -> 'entities' -> 'locations')) AS e
JOIN location l ON lower(l.name) = lower(trim(e ->> 'name'))
ORDER BY j ->> 'uuid', l.id;

-- =====================================================================
-- Autoren
--
-- Regeln:
--   * Autoren mit Namen werden über den Namen dedupliziert (Spiegel + Englisch gemeinsam).
--   * Artikel ohne Namen (Spiegel, Englisch, Platzhalter): pro Artikel ein neuer namenloser Autor, nur für
--     diesen Artikel (beim Spiegel trägt er die Abkürzung und die Departments).
--   * Abkürzung: bekommt der namenlose Autor bzw. der Autor, wenn genau ein Name angegeben ist.
--     Bei mehreren Namen ist nicht klar, zu wem sie gehört -> NULL.
--   * Departments gelten für alle Autoren eines Spiegel-Artikels.
-- =====================================================================

CREATE TEMP TABLE named_author_src ON COMMIT DROP AS
SELECT j ->> 'id' AS article_id,
       trim(n)    AS name,
       CASE WHEN jsonb_array_length(pg_temp.arr(j -> 'author' -> 'names')) = 1
            THEN NULLIF(trim(j -> 'author' ->> 'abbreviation'), '')
       END        AS abbreviation
FROM src_de CROSS JOIN LATERAL
     jsonb_array_elements_text(pg_temp.arr(j -> 'author' -> 'names')) AS n
WHERE NULLIF(trim(n), '') IS NOT NULL
UNION
SELECT j ->> 'uuid', trim(j ->> 'author'), NULL
FROM src_en
WHERE jsonb_typeof(j -> 'author') = 'string'
  AND NULLIF(trim(j ->> 'author'), '') IS NOT NULL;

-- Case-insensitiv dedupliziert ("9News" = "9NEWS"), die häufigste Schreibweise gewinnt.
INSERT INTO author (name, abbreviation)
SELECT DISTINCT ON (lower(name)) name, min(abbr) OVER (PARTITION BY lower(name))
FROM (SELECT name, count(*) AS n, min(abbreviation) AS abbr
      FROM named_author_src
      GROUP BY name) g
ORDER BY lower(name), n DESC, name;

-- Namenlose Autoren: IDs vorab aus der SERIAL-Sequenz ziehen, damit die
-- Zuordnung Artikel -> neuer Autor bekannt ist.
-- Betrifft jeden Artikel ohne benannten Autor (Spiegel, Englisch und kommentierte Platzhalter-Artikel).
CREATE TEMP TABLE nameless_author ON COMMIT DROP AS
SELECT a.id                                                    AS article_id,
       nextval(pg_get_serial_sequence('author', 'id'))         AS author_id,
       NULLIF(trim(d.j -> 'author' ->> 'abbreviation'), '')    AS abbreviation   -- nur Spiegel
FROM article a
LEFT JOIN src_de d ON d.j ->> 'id' = a.id
WHERE NOT EXISTS (SELECT 1 FROM named_author_src s WHERE s.article_id = a.id);

INSERT INTO author (id, name, abbreviation)
SELECT author_id, NULL, abbreviation
FROM nameless_author;

INSERT INTO article_author (article_id, author_id)
SELECT DISTINCT s.article_id, a.id
FROM named_author_src s
JOIN author a ON lower(a.name) = lower(s.name)
UNION
SELECT article_id, author_id
FROM nameless_author;

-- Departments (nur Spiegel)
INSERT INTO department (name)
SELECT DISTINCT trim(d)
FROM src_de CROSS JOIN LATERAL
     jsonb_array_elements_text(pg_temp.arr(j -> 'author' -> 'departments')) AS d
WHERE NULLIF(trim(d), '') IS NOT NULL
ON CONFLICT (name) DO NOTHING;

-- Jedes Department eines Artikels gilt für jeden Autor dieses Artikels
INSERT INTO author_department (author_id, department_id)
SELECT DISTINCT aa.author_id, dep.id
FROM src_de CROSS JOIN LATERAL
     jsonb_array_elements_text(pg_temp.arr(j -> 'author' -> 'departments')) AS d
JOIN department dep ON dep.name = trim(d)
JOIN article_author aa ON aa.article_id = j ->> 'id'
ON CONFLICT DO NOTHING;

COMMIT;

ANALYZE;
