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

-- Englische Artikel: ~20.500 Duplikate (gleiche uuid) -> jeweils nur die neueste Version nach "updated".
-- Einmal materialisiert und für ALLE folgenden Inserts verwendet, damit keine Verknüpfungen
-- aus veralteten Duplikaten entstehen.
CREATE TEMP TABLE src_en ON COMMIT DROP AS
SELECT DISTINCT ON (article ->> 'uuid') article AS j
FROM public.articles
WHERE isEnglishArticle
ORDER BY article ->> 'uuid',
         NULLIF(article ->> 'updated', '')::timestamptz DESC NULLS LAST;

ANALYZE src_de;
ANALYZE src_en;

-- =====================================================================
-- Site-Bereich
-- =====================================================================

INSERT INTO site_type (name)
SELECT 'news'
UNION
SELECT DISTINCT j -> 'thread' ->> 'site_type'
FROM src_en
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
FROM src_en
LEFT JOIN site_type st ON st.name = j -> 'thread' ->> 'site_type'
WHERE NULLIF(j -> 'thread' ->> 'site', '') IS NOT NULL
ORDER BY j -> 'thread' ->> 'site',
         NULLIF(j ->> 'updated', '')::timestamptz DESC NULLS LAST
ON CONFLICT (name) DO NOTHING;

INSERT INTO site_category_value (name)
SELECT DISTINCT c
FROM src_en CROSS JOIN LATERAL
     jsonb_array_elements_text(pg_temp.arr(j -> 'thread' -> 'site_categories')) AS c
WHERE NULLIF(c, '') IS NOT NULL
ON CONFLICT (name) DO NOTHING;

INSERT INTO site_category (site_id, site_category_value_id)
SELECT DISTINCT s.id, v.id
FROM src_en CROSS JOIN LATERAL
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

-- ... dann Subchannel mit Verweis auf den Hauptchannel
INSERT INTO channel (name, parent_id)
SELECT DISTINCT j ->> 'subchannel', p.id
FROM src_de
JOIN channel p ON p.name = j ->> 'channel' AND p.parent_id IS NULL
WHERE NULLIF(j ->> 'subchannel', '') IS NOT NULL
ON CONFLICT DO NOTHING;

-- channel_category: von Hand gepflegte Zuordnung Spiegel-Channel -> englische Kategorie.
-- Channels ohne sinnvolle Entsprechung (Ausland, Panorama, Start, ...) bekommen keinen Eintrag.
-- Die Kategorien werden notfalls angelegt, damit die Zuordnung nicht von den Daten abhängt.
CREATE TEMP TABLE channel_category_map (channel_name text, category_name text) ON COMMIT DROP;
INSERT INTO channel_category_map VALUES
    ('Politik',        'Politics'),
    ('Wirtschaft',     'Economy, Business and Finance'),
    ('Sport',          'Sport'),
    ('Kultur',         'Arts, Culture and Entertainment'),
    ('Wissenschaft',   'Science and Technology'),
    ('Netzwelt',       'Science and Technology'),
    ('Gesundheit',     'Health'),
    ('Fitness',        'Health'),
    ('Psychologie',    'Health'),
    ('Job & Karriere', 'Labor'),
    ('Reise',          'Lifestyle and Leisure'),
    ('Stil',           'Lifestyle and Leisure'),
    ('Effilee',        'Lifestyle and Leisure'),
    ('Games',          'Arts, Culture and Entertainment'),
    ('Familie',        'Human Interest'),
    ('Partnerschaft',  'Human Interest');

INSERT INTO category (name)
SELECT DISTINCT category_name FROM channel_category_map
ON CONFLICT (name) DO NOTHING;

INSERT INTO channel_category (channel_id, category_id)
SELECT ch.id, c.id
FROM channel_category_map m
JOIN channel ch ON ch.name = m.channel_name AND ch.parent_id IS NULL
JOIN category c ON c.name = m.category_name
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

-- Top-Level-Topics (inkl. aller Parents)
INSERT INTO topic (name, parent_id)
SELECT DISTINCT n, NULL::bigint
FROM (SELECT name AS n FROM topic_src WHERE parent_name IS NULL
      UNION
      SELECT parent_name FROM topic_src WHERE parent_name IS NOT NULL) x
WHERE NULLIF(n, '') IS NOT NULL
ON CONFLICT DO NOTHING;

-- Untertopics
INSERT INTO topic (name, parent_id)
SELECT DISTINCT ts.name, p.id
FROM topic_src ts
JOIN topic p ON p.name = ts.parent_name AND p.parent_id IS NULL
WHERE ts.parent_name IS NOT NULL
  AND NULLIF(ts.name, '') IS NOT NULL
ON CONFLICT DO NOTHING;

-- =====================================================================
-- Artikel
-- =====================================================================

INSERT INTO article (id, title, text, publication_date, url, site_id, channel_id, sentiment, ai_allowed)
SELECT j ->> 'id',
       NULLIF(j -> 'headline' ->> 'main', ''),
       COALESCE(j ->> 'text', ''),   -- text ist NOT NULL
       NULLIF(j ->> 'date_published', '')::timestamptz,
       NULLIF(j ->> 'url', ''),
       (SELECT id FROM site WHERE name = 'Spiegel'),
       COALESCE(sub.id, main.id),    -- Subchannel, falls vorhanden, sonst Hauptchannel
       NULL,                         -- Sentiment nur Englisch
       NULL                          -- ai_allowed nur Englisch
FROM src_de
LEFT JOIN channel main ON main.name = j ->> 'channel' AND main.parent_id IS NULL
LEFT JOIN channel sub  ON sub.name = j ->> 'subchannel' AND sub.parent_id = main.id;

INSERT INTO article (id, title, text, publication_date, url, site_id, channel_id, sentiment, ai_allowed)
SELECT j ->> 'uuid',
       NULLIF(j ->> 'title', ''),
       COALESCE(j ->> 'text', ''),
       NULLIF(j ->> 'published', '')::timestamptz,
       NULLIF(j ->> 'url', ''),
       s.id,
       NULL,                         -- Channel nur Spiegel
       pg_temp.to_sentiment(j ->> 'sentiment'),
       (j ->> 'ai_allow')::boolean
FROM src_en
JOIN site s ON s.name = j -> 'thread' ->> 'site';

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
LEFT JOIN topic p ON p.name = ts.parent_name AND p.parent_id IS NULL
JOIN topic t ON t.name = ts.name AND t.parent_id IS NOT DISTINCT FROM p.id
ON CONFLICT DO NOTHING;

-- =====================================================================
-- Entities (nur Englisch): person, organization, location
-- Gleicher Name kann in einem Artikel mehrfach vorkommen -> DISTINCT ON (Artikel, Entity)
-- =====================================================================

-- Personen
INSERT INTO person (name)
SELECT DISTINCT trim(e ->> 'name')
FROM src_en CROSS JOIN LATERAL
     jsonb_array_elements(pg_temp.arr(j -> 'entities' -> 'persons')) AS e
WHERE NULLIF(trim(e ->> 'name'), '') IS NOT NULL
ON CONFLICT (name) DO NOTHING;

INSERT INTO article_person (article_id, person_id, sentiment)
SELECT DISTINCT ON (j ->> 'uuid', p.id) j ->> 'uuid', p.id, pg_temp.to_sentiment(e ->> 'sentiment')
FROM src_en CROSS JOIN LATERAL
     jsonb_array_elements(pg_temp.arr(j -> 'entities' -> 'persons')) AS e
JOIN person p ON p.name = trim(e ->> 'name')
ORDER BY j ->> 'uuid', p.id;

-- Organisationen
INSERT INTO organization (name)
SELECT DISTINCT trim(e ->> 'name')
FROM src_en CROSS JOIN LATERAL
     jsonb_array_elements(pg_temp.arr(j -> 'entities' -> 'organizations')) AS e
WHERE NULLIF(trim(e ->> 'name'), '') IS NOT NULL
ON CONFLICT (name) DO NOTHING;

INSERT INTO article_organization (article_id, organization_id, sentiment)
SELECT DISTINCT ON (j ->> 'uuid', o.id) j ->> 'uuid', o.id, pg_temp.to_sentiment(e ->> 'sentiment')
FROM src_en CROSS JOIN LATERAL
     jsonb_array_elements(pg_temp.arr(j -> 'entities' -> 'organizations')) AS e
JOIN organization o ON o.name = trim(e ->> 'name')
ORDER BY j ->> 'uuid', o.id;

-- Orte
INSERT INTO location (name)
SELECT DISTINCT trim(e ->> 'name')
FROM src_en CROSS JOIN LATERAL
     jsonb_array_elements(pg_temp.arr(j -> 'entities' -> 'locations')) AS e
WHERE NULLIF(trim(e ->> 'name'), '') IS NOT NULL
ON CONFLICT (name) DO NOTHING;

INSERT INTO article_location (article_id, location_id, sentiment)
SELECT DISTINCT ON (j ->> 'uuid', l.id) j ->> 'uuid', l.id, pg_temp.to_sentiment(e ->> 'sentiment')
FROM src_en CROSS JOIN LATERAL
     jsonb_array_elements(pg_temp.arr(j -> 'entities' -> 'locations')) AS e
JOIN location l ON l.name = trim(e ->> 'name')
ORDER BY j ->> 'uuid', l.id;

-- =====================================================================
-- Autoren
--
-- Regeln:
--   * Autoren mit Namen werden über den Namen dedupliziert (Spiegel + Englisch gemeinsam).
--   * Artikel ohne Namen (Spiegel und Englisch): pro Artikel ein neuer namenloser Autor, nur für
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

INSERT INTO author (name, abbreviation)
SELECT DISTINCT ON (name) name, abbreviation
FROM named_author_src
ORDER BY name, abbreviation NULLS LAST;

-- Namenlose Autoren: IDs vorab aus der SERIAL-Sequenz ziehen, damit die
-- Zuordnung Artikel -> neuer Autor bekannt ist.
CREATE TEMP TABLE nameless_author ON COMMIT DROP AS
SELECT j ->> 'id'                                                AS article_id,
       nextval(pg_get_serial_sequence('author', 'id')) AS author_id,
       NULLIF(trim(j -> 'author' ->> 'abbreviation'), '')         AS abbreviation
FROM src_de
WHERE NOT EXISTS (SELECT 1
                  FROM jsonb_array_elements_text(pg_temp.arr(j -> 'author' -> 'names')) AS n
                  WHERE NULLIF(trim(n), '') IS NOT NULL)
UNION ALL
SELECT j ->> 'uuid',
       nextval(pg_get_serial_sequence('author', 'id')),
       NULL
FROM src_en
WHERE jsonb_typeof(j -> 'author') IS DISTINCT FROM 'string'
   OR NULLIF(trim(j ->> 'author'), '') IS NULL;

INSERT INTO author (id, name, abbreviation)
SELECT author_id, NULL, abbreviation
FROM nameless_author;

INSERT INTO article_author (article_id, author_id)
SELECT DISTINCT s.article_id, a.id
FROM named_author_src s
JOIN author a ON a.name = s.name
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
