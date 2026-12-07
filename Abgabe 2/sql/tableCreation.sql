CREATE TYPE sentiment_typ AS ENUM ('positive', 'neutral', 'negative', 'mixed', 'none');

CREATE TABLE article (
    id VARCHAR(255) PRIMARY KEY,
    title TEXT,
    text TEXT,
    intro TEXT,
    publication_date TIMESTAMPTZ,
    url TEXT,
    site_id INT NOT NULL,
    channel_id INT,
    ai_allowed BOOLEAN,
    sentiment sentiment_typ
);

CREATE TABLE author(
    id SERIAL PRIMARY KEY,
    name TEXT,
    abbreviation TEXT
);

CREATE TABLE department(
    id SERIAL PRIMARY KEY,
    name VARCHAR(255) UNIQUE NOT NULL
);

CREATE TABLE author_department(
    author_id INT,
    department_id INT,

    PRIMARY KEY (author_id, department_id),
    FOREIGN KEY (author_id) REFERENCES author(id),
    FOREIGN KEY (department_id) REFERENCES department(id)
);

CREATE TABLE article_author(
    article_id VARCHAR(255),
    author_id INT,

    PRIMARY KEY (article_id, author_id),
    FOREIGN KEY (article_id) REFERENCES article(id),
    FOREIGN KEY (author_id) REFERENCES author(id)
);

CREATE TABLE site_type(
    id SERIAL PRIMARY KEY,
    name VARCHAR(255) UNIQUE NOT NULL
);

CREATE TABLE site_category_value(
    id SERIAL PRIMARY KEY,
    name VARCHAR(255) UNIQUE NOT NULL
);

CREATE TABLE site(
    id SERIAL PRIMARY KEY,
    name VARCHAR(255) UNIQUE NOT NULL,
    url VARCHAR(255),
    country VARCHAR(255),
    type_id INT,

    FOREIGN KEY (type_id) REFERENCES site_type(id)
);

CREATE TABLE category(
    id SERIAL PRIMARY KEY,
    name VARCHAR(255) UNIQUE NOT NULL
);

CREATE TABLE channel(
    id SERIAL PRIMARY KEY,
    name VARCHAR(255) NOT NULL,
    parent_id INT,

    UNIQUE NULLS NOT DISTINCT (name, parent_id),
    FOREIGN KEY (parent_id) REFERENCES channel(id)
);

CREATE TABLE topic(
    id SERIAL PRIMARY KEY,
    name VARCHAR(255) NOT NULL,
    parent_id INT,

    UNIQUE NULLS NOT DISTINCT (name, parent_id),
    FOREIGN KEY (parent_id) REFERENCES topic(id)
);

CREATE TABLE person(
    id SERIAL PRIMARY KEY,
    name VARCHAR(255) UNIQUE NOT NULL
);

CREATE TABLE organization(
    id SERIAL PRIMARY KEY,
    name TEXT UNIQUE NOT NULL
);

CREATE TABLE location(
    id SERIAL PRIMARY KEY,
    name VARCHAR(255) UNIQUE NOT NULL
);

CREATE TABLE channel_category(
    channel_id INT,
    category_id INT,

    PRIMARY KEY (channel_id, category_id),
    FOREIGN KEY (channel_id) REFERENCES channel(id),
    FOREIGN KEY (category_id) REFERENCES category(id)
);

CREATE TABLE site_category(
    site_id INT,
    site_category_value_id INT,

    PRIMARY KEY (site_id, site_category_value_id),
    FOREIGN KEY (site_id) REFERENCES site(id),
    FOREIGN KEY (site_category_value_id) REFERENCES site_category_value(id)
);

CREATE TABLE article_category(
    article_id VARCHAR(255),
    category_id INT,

    PRIMARY KEY (article_id, category_id),
    FOREIGN KEY (article_id) REFERENCES article(id),
    FOREIGN KEY (category_id) REFERENCES category(id)
);

CREATE TABLE article_topic(
    article_id VARCHAR(255),
    topic_id INT,

    PRIMARY KEY (article_id, topic_id),
    FOREIGN KEY (article_id) REFERENCES article(id),
    FOREIGN KEY (topic_id) REFERENCES topic(id)
);

CREATE TABLE article_person(
    article_id VARCHAR(255),
    person_id INT,
    sentiment sentiment_typ,

    PRIMARY KEY (article_id, person_id),
    FOREIGN KEY (article_id) REFERENCES article(id),
    FOREIGN KEY (person_id) REFERENCES person(id)
);

CREATE TABLE article_organization(
    article_id VARCHAR(255),
    organization_id INT,
    sentiment sentiment_typ,

    PRIMARY KEY (article_id, organization_id),
    FOREIGN KEY (article_id) REFERENCES article(id),
    FOREIGN KEY (organization_id) REFERENCES organization(id)
);

CREATE TABLE article_location(
    article_id VARCHAR(255),
    location_id INT,
    sentiment sentiment_typ,

    PRIMARY KEY (article_id, location_id),
    FOREIGN KEY (article_id) REFERENCES article(id),
    FOREIGN KEY (location_id) REFERENCES location(id)
);

-- Kommentare (englisch, ord_in_thread > 0) zu einem Artikel (thread.uuid)
CREATE TABLE comment(
    id VARCHAR(255) PRIMARY KEY,
    article_id VARCHAR(255) NOT NULL,
    ord_in_thread INT,
    author TEXT,
    text TEXT,
    publication_date TIMESTAMPTZ,
    url TEXT,

    FOREIGN KEY (article_id) REFERENCES article(id)
);

ALTER TABLE article
    ADD FOREIGN KEY (site_id) REFERENCES site(id),
    ADD FOREIGN KEY (channel_id) REFERENCES channel(id);

-- Namen werden ohne Rücksicht auf Groß-/Kleinschreibung dedupliziert ("Aaron Boone" = "AARON BOONE")
CREATE UNIQUE INDEX person_name_lower_key ON person (lower(name));
CREATE UNIQUE INDEX organization_name_lower_key ON organization (lower(name));
CREATE UNIQUE INDEX location_name_lower_key ON location (lower(name));
-- author: über md5, weil einzelne englische "Autoren" (Datenmüll, bis 27.557 Zeichen) zu lang für einen B-Tree-Index sind
CREATE UNIQUE INDEX author_name_lower_key ON author (md5(lower(name)));
CREATE UNIQUE INDEX topic_name_lower_key ON topic (lower(name), parent_id) NULLS NOT DISTINCT;
