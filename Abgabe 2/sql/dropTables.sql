-- Löscht alle Tabellen und Typen des relationalen Modells (siehe tableCreation.sql).
-- Die JSONB-Quelltabelle "articles" bleibt erhalten.

DROP TABLE IF EXISTS
    comment,
    article_location,
    article_organization,
    article_person,
    article_topic,
    article_category,
    article_author,
    author_department,
    channel_category,
    site_category,
    article,
    author,
    department,
    site,
    site_type,
    site_category_value,
    category,
    channel,
    topic,
    person,
    organization,
    location
CASCADE;

DROP TYPE IF EXISTS sentiment_typ;
