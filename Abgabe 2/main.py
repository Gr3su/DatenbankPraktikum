from pathlib import Path
import psycopg

DOCKER_CONTAINER_NAME = "docker-db-1"

def create_tables():
    BASE_DIR = Path(__file__).resolve().parent
    creation_file = Path(BASE_DIR / "sql/tableCreation.sql")
    sql_content = creation_file.read_text(encoding="utf-8")

    with psycopg.connect("user=postgres password=postgres host=localhost") as conn:
        with conn.cursor() as cur:
            cur.execute(sql_content)

def transform_data():
    BASE_DIR = Path(__file__).resolve().parent
    transformation_file = Path(BASE_DIR / "sql/transformation.sql")
    sql_content = transformation_file.read_text(encoding="utf-8")

    with psycopg.connect("user=postgres password=postgres host=localhost") as conn:
        with conn.cursor() as cur:
            cur.execute(sql_content)
                 
        

while True:
    print("\n#####\nHauptmenü\n#####")
    print("[0] Beenden")
    print("[1] Datenbankschema erstellen")
    print("[2] Datentransformation durchführen")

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
    else:
        print("Ungültige Option. Bitte wähle erneut.")