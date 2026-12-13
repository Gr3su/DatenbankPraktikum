-- Der PK von article_topic ist (article_id, topic_id) und hilft nur bei Suche nach article_id.
-- Für die Suche nach topic_id braucht es einen eigenen Index (Postgres legt für FKs keinen an).
CREATE INDEX idx_article_topic_topic_id ON article_topic (topic_id);
