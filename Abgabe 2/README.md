### Anleitung für Fabian

#### Voraussetzungen
1. Docker-Container mit der Datenbank läuft (`docker compose up` im Ordner **docker**). Falls der Container nicht "docker-db-1" heißt, muss die Variable **DOCKER_CONTAINER_NAME** in **main.py** angepasst werden (Name prüfen mit `docker ps --format '{{.Names}}'`).
2. Die JSONB-Tabelle **articles** ist befüllt, d.h. der Import aus **Abgabe 1** wurde durchgeführt (siehe README in Abgabe 1).
3. Python-Abhängigkeiten installiert: `pip install -r "Abgabe 1/requirements.txt"`

#### Relationales Modell erzeugen
1. In den Ordner **Abgabe 2** wechseln und **python main.py** ausführen
2. Mittels Dialogfenster:
    + **[4] Komplett neu aufbauen**: löscht die relationalen Tabellen, erstellt das Schema neu und führt die Transformation durch (dauert ca. 1 Minute). Für den ersten Durchlauf und für jedes Update die empfohlene Option.
    + Alternativ einzeln: **[1] Datenbankschema erstellen**, danach **[2] Datentransformation durchführen**
    + **[3] Tabellen löschen**: entfernt nur die relationalen Tabellen, die Quelltabelle **articles** bleibt erhalten
3. Queries liegen in **sql/queries2.sql** und müssen mit z.B. DataGrip oder pgAdmin ausgeführt werden

#### Alternativ ohne Python (psql im Container)
Im Ordner **Abgabe 2/sql**:
```bash
docker exec -i docker-db-1 psql -U postgres -v ON_ERROR_STOP=1 < dropTables.sql
docker exec -i docker-db-1 psql -U postgres -v ON_ERROR_STOP=1 < tableCreation.sql
docker exec -i docker-db-1 psql -U postgres -v ON_ERROR_STOP=1 < transformation.sql
```
In DataGrip/pgAdmin muss **transformation.sql** als ganzes Skript ausgeführt werden (nicht einzelne Statements), da Temp-Tabellen und Hilfsfunktionen nur innerhalb einer Session existieren.

#### Dateien
+ **main.py** Hauptdialog zum ausführen verschiedener Datenbank Befehle
+ **sql/tableCreation.sql**: Schema des relationalen Modells (gemäß **diagrams/ER_Diagramm.dbml**)
+ **sql/transformation.sql**: Transformation JSONB (**articles**) → relationale Tabellen, läuft in einer Transaktion (alles oder nichts)
+ **sql/dropTables.sql**: Löscht alle relationalen Tabellen und Typen
+ **sql/queries2.sql**: Queries auf dem relationalen Modell
+ **sql/dropOptimizations.sql**: Löscht alle selbst erstellten Indexe und materialized Views

#### Auffälligkeiten / Entscheidungen bei der Transformation
+ Englische Artikel enthalten ~20.500 Duplikate (gleiche uuid). Übernommen wird jeweils die neueste Version nach "updated".
+ 13.239 der englischen Datensätze sind Kommentare (`ord_in_thread > 0`, keine Topics/Kategorien/Entities/Sentiment, ~120 Zeichen Text). Sie liegen in der Tabelle **comment** und verweisen auf den kommentierten Artikel. 247 kommentierte Artikel sind selbst nicht im Datensatz und werden aus den `thread`-Feldern (Titel, URL, Datum, Site) ohne Text angelegt.
+ Ergebnis: 37.052 Spiegel + 42.267 englische + 247 kommentierte Artikel = 79.566 Artikel, dazu 13.239 Kommentare.
+ Spiegel-Artikel haben oft nur ein `intro` und keinen `text`; beides wird übernommen. Leere Strings werden als NULL gespeichert.
+ Sentiment: Im Datensatz kommen 27 verschiedene Werte vor (u.a. Tippfehler wie "posiive", "Neutral", sowie Kategorien wie "crime"). Diese werden explizit gemappt; "mixed" wurde als eigener Wert ins Enum aufgenommen, Werte die eigentlich Kategorien sind werden NULL.
+ Spiegel-Subchannel "default" (bei ~20.000 Artikeln) ist ein Platzhalter für "kein Subchannel" und wird nicht als Channel angelegt.
+ Artikel ohne Autorennamen (Spiegel und Englisch) bekommen jeweils einen eigenen namenlosen Autor. Beim Spiegel gelten die Departments für alle Autoren eines Artikels.
+ Spiegel-Channels und häufige Spiegel-Topics sind von Hand den 17 englischen Kategorien zugeordnet. Beides fließt in **article_category** ein, damit Spiegel- und englische Artikel nach Kategorie vergleichbar sind (96 % der Spiegel-Artikel haben eine Kategorie).
+ Personen, Organisationen, Orte, Autoren und Topics werden ohne Rücksicht auf Groß-/Kleinschreibung dedupliziert ("Nato" = "NATO"); gespeichert wird die häufigste Schreibweise.
+ Englische Topics ("Politics->government") werden am "->" in Parent und Untertopic aufgeteilt.
+ Aufgrund dieser Änderungen der Semantik sind Performance-Vergleiche zwischen der Dokumentendatenbank und dem Relationalen Ansatz schwierig. Praxistests von verschiedenen Queries zeigen teils deutlich unterschiedliche Ergebnisse. 

### Aufgabenaufteilung
+ Alle gemeinsamen erarbeiten zusammen das relationale Schema, Leo und Yannick erstellen ER Diagramme
+ Leo schreibt Konvertierer und Importer
+ Yannick schreibt SQL Queries zum erstellen der Tables und main Python Skript für den Dialog
+ Ruben und Johanna schreiben Queries für die alten Information Requirements, Benchmarks und Optimierungen
+ Alle überlegen sich Query die in JSONB "unschön" wäre
+ Leo: eigene Query "neueste Artikel zu einem Topic" inkl. pgbench-Template und Optimierung (Index auf article_topic.topic_id), siehe **optimizations.md**
