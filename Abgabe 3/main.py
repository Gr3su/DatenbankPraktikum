import psycopg
from psycopg import sql

from db_config import CONNINFO, GRAPH_NAME
import wordnet_importer

VERTEX_LABELS = ["Frame", "Synset", "Word", "Sense"]


def create_schema():
    with psycopg.connect(CONNINFO) as conn:
        with conn.cursor() as cur:
            cur.execute("CREATE EXTENSION IF NOT EXISTS age;")
            cur.execute("LOAD 'age';")
            cur.execute('SET search_path = ag_catalog, "$user", public;')
            cur.execute("SELECT 1 FROM ag_catalog.ag_graph WHERE name = %s;", (GRAPH_NAME,))
            if cur.fetchone() is None:
                cur.execute("SELECT ag_catalog.create_graph(%s);", (GRAPH_NAME,))

            for label in VERTEX_LABELS:
                cur.execute(
                    """
                    SELECT 1 FROM ag_catalog.ag_label l
                    JOIN ag_catalog.ag_graph g ON l.graph = g.graphid
                    WHERE g.name = %s AND l.name = %s;
                    """,
                    (GRAPH_NAME, label),
                )
                if cur.fetchone() is None:
                    cur.execute("SELECT ag_catalog.create_vlabel(%s, %s);", (GRAPH_NAME, label))

                cur.execute(
                    sql.SQL("CREATE INDEX IF NOT EXISTS {} ON {}.{} USING gin (properties);").format(
                        sql.Identifier(f"idx_{label.lower()}_properties"),
                        sql.Identifier(GRAPH_NAME),
                        sql.Identifier(label),
                    )
                )
            conn.commit()


def import_frames():
    wordnet_importer.import_frames()


def import_synsets():
    wordnet_importer.import_synsets()


def import_entries():
    wordnet_importer.import_entries()


def import_all():
    wordnet_importer.import_all()


while True:
    print("\n#####\nHauptmenü\n#####")
    print("[0] Beenden")
    print("[1] Graph-Schema (Apache AGE) erstellen")
    print("[2] Frames importieren")
    print("[3] Synsets importieren")
    print("[4] Entries (Words & Senses) importieren")
    print("[5] Alles importieren")

    choice = input("Bitte wähle eine Option: ")

    if choice == "0":
        print("Beende das Programm...")
        break
    elif choice == "1":
        create_schema()
        print(f"Apache AGE Graph '{GRAPH_NAME}' wurde erstellt.")
    elif choice == "2":
        import_frames()
        print("Frames wurden importiert.")
    elif choice == "3":
        import_synsets()
        print("Synsets wurden importiert.")
    elif choice == "4":
        import_entries()
        print("Entries wurden importiert.")
    elif choice == "5":
        import_all()
        print("Alle OpenWordNet-Daten wurden importiert.")
    else:
        print("Ungültige Option. Bitte wähle erneut.")
