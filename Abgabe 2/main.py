from pathlib import Path
import psycopg

DOCKER_CONTAINER_NAME = "docker-db-1"
BASE_DIR = Path(__file__).resolve().parent

def run_sql_file(file_name):
    sql_content = Path(BASE_DIR / "sql" / file_name).read_text(encoding="utf-8")

    # autocommit: die Skripte steuern ihre Transaktionen selbst (transformation.sql hat BEGIN/COMMIT)
    with psycopg.connect("user=postgres password=postgres host=localhost", autocommit=True) as conn:
        with conn.cursor() as cur:
            cur.execute(sql_content)

def create_tables():
    run_sql_file("tableCreation.sql")

def transform_data():
    run_sql_file("transformation.sql")

def drop_tables():
    run_sql_file("dropTables.sql")

def rebuild():
    drop_tables()
    print("Tabellen wurden gelöscht.")
    create_tables()
    print("Datenbankschema wurde erstellt.")
    print("Datentransformation läuft (ca. 1 Minute)...")
    transform_data()
    print("Datentransformation wurde durchgeführt.")


while True:
    print("\n#####\nHauptmenü\n#####")
    print("[0] Beenden")
    print("[1] Datenbankschema erstellen")
    print("[2] Datentransformation durchführen")
    print("[3] Tabellen löschen")
    print("[4] Komplett neu aufbauen (löschen, Schema erstellen, Transformation)")

    choice = input("Bitte wähle eine Option: ")

    if choice == "0":
        print("Beende das Programm...")
        break
    elif choice == "1":
        create_tables()
        print("Datenbankschema wurde erstellt.")
    elif choice == "2":
        transform_data()
        print("Datentransformation wurde durchgeführt.")
    elif choice == "3":
        drop_tables()
        print("Tabellen wurden gelöscht.")
    elif choice == "4":
        rebuild()
    else:
        print("Ungültige Option. Bitte wähle erneut.")
