from pathlib import Path
import psycopg
import sys
import time
import itertools
import threading
import subprocess
from db_config import CONNINFO

DOCKER_CONTAINER_NAME = "docker-db-1"
BASE_DIR = Path(__file__).resolve().parent

def animate(stop_event):
    for c in itertools.cycle(['|', '/', '-', '\\']):
        if stop_event.is_set():
            break
        sys.stdout.write('\rLädt ' + c)
        sys.stdout.flush()
        time.sleep(0.1)
    sys.stdout.write('\rFertig!     \n')

def run_sql_file(file_name):
    sql_content = Path(BASE_DIR / "sql" / file_name).read_text(encoding="utf-8")

    # autocommit: die Skripte steuern ihre Transaktionen selbst (transformation.sql hat BEGIN/COMMIT)
    with psycopg.connect(CONNINFO, autocommit=True) as conn:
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

    stop_event = threading.Event()
    t = threading.Thread(target=animate, args=(stop_event,))
    t.start()

    try:
        transform_data()
    finally:
        stop_event.set()
        t.join()
    print("Datentransformation wurde durchgeführt.")

def read_benchmarks():
    BASE_DIR = Path(__file__).resolve().parent
    benchmarks = BASE_DIR / "benchmarks"
    
    benchmark_files = [file for file in benchmarks.iterdir() if file.is_file()]
    print("\nVerfügbare Benchmark-Dateien:")
    for i, f in enumerate(benchmark_files):
        print(f"[{i}] {f.name}")

    choice = int(input("Bitte wähle eine Benchmark-Datei aus : "))
    print(f"Ausgewählte Benchmark-Datei: {benchmark_files[choice]}")
    return benchmark_files[choice]

def execute_pgbench(benchmark_file, clients: int = 10, jobs: int = 4, duration: int = 30):
    sql_content = benchmark_file.read_text(encoding="utf-8")

    cmd = [
        "docker", "exec",
        "-i",
        "-e", "PGPASSWORD=postgres",  
        DOCKER_CONTAINER_NAME,
        "pgbench",
        "-h", "localhost",  
        "-p", "5432",
        "-U", "postgres",
        "-c", str(clients),
        "-j", str(jobs),
        "-T", str(duration),
        "-f", "-",         
        "postgres",
    ]

    try:
        result = subprocess.run(
            cmd,
            input=sql_content,  
            check=True,
            capture_output=True,
            text=True,
            encoding="utf-8",
        )
        print(result.stdout)
    except subprocess.CalledProcessError as e:
        print("Fehler beim Ausführen von pgbench:")
        print(e.stderr)

def explain_benchmark(benchmark_file):
    sql_content = benchmark_file.read_text(encoding="utf-8").strip().rstrip(";")
    try:
        with psycopg.connect("user=postgres password=postgres host=localhost") as conn:
            with conn.cursor() as cur:
                cur.execute(f"EXPLAIN (ANALYZE, BUFFERS) {sql_content}")
                for row in cur.fetchall():
                    print(row[0])
            conn.rollback()
    except psycopg.Error as e:
        print("Fehler beim Ausführen von EXPLAIN:")
        print(e)

def read_pgbench_parameters():
    try:
        skip = input("Möchtest du die Standardwerte für Clients (10), Jobs (4) und Dauer (30) verwenden? (J/n): ").strip().lower()
        if skip == "j" or skip == "":
            clients, jobs, duration = 10, 4, 30
        else:
            clients = int(input("Anzahl der Clients (Standard: 10): "))
            jobs = int(input("Anzahl der Jobs (Standard: 4): "))
            duration = int(input("Dauer in Sekunden (Standard: 30): "))
    except ValueError:
        print("Ungültige Eingabe. Verwende Standardwerte.")
        clients, jobs, duration = 10, 4, 30

    return clients, jobs, duration

def apply_optimizations():
    BASE_DIR = Path(__file__).resolve().parent
    folder = BASE_DIR / "optimizations"

    scripts = sorted(f for f in folder.glob("*.sql") if f.is_file()) if folder.is_dir() else []
    if not scripts:
        print("\nKeine Optimierungsskripte im Ordner 'optimizations' gefunden.")
        return

    print("\nVerfügbare Optimierungsskripte:")
    for i, f in enumerate(scripts):
        print(f"[{i}] {f.name}")
    print("[a] Alle ausführen")

    choice = input("Bitte wähle ein Skript aus: ").strip().lower()
    if choice == "a":
        selected = scripts
    else:
        try:
            selected = [scripts[int(choice)]]
        except (ValueError, IndexError):
            print("Ungültige Auswahl.")
            return

    try:
        with psycopg.connect("user=postgres password=postgres host=localhost", autocommit=True) as conn:
            for script in selected:
                print(f"Führe {script.name} aus...")
                try:
                    conn.execute(script.read_text(encoding="utf-8"))
                    print(f"{script.name} erfolgreich ausgeführt.")
                except psycopg.Error as e:
                    print(f"Fehler in {script.name}:")
                    print(e)
                    break
    except psycopg.Error as e:
        print("Fehler bei der Datenbankverbindung:")
        print(e)

def start_pgbench_dialog():
    while True:
        print("\n#####\npgbench Dialog\n#####")
        print("[0] Beenden")
        print("[1] Benchmarks auflisten und ausführen")
        print("[2] Benchmark mit EXPLAIN ANALYZE analysieren")
        print("[3] Optimierungen ausführen")
        print("[4] Alle Optimierungen rückgängig machen")

        choice = input("Bitte wähle eine Option: ")

        if choice == "0":
            print("Beende den pgbench Dialog...")
            break
        elif choice == "1":
            benchmark = read_benchmarks()
            clients, jobs, duration = read_pgbench_parameters()
            print(f"Führe Benchmark {benchmark.name} aus...")
            execute_pgbench(benchmark, clients=clients, jobs=jobs, duration=duration)
        elif choice == "2":
            benchmark = read_benchmarks()
            print(f"Führe EXPLAIN ANALYZE für {benchmark.name} aus...")
            explain_benchmark(benchmark)
        elif choice == "3":
            apply_optimizations()
        elif choice == "4":
            print("Rückgängig machen der Optimierungen...")
            run_sql_file("dropOptimizations.sql")
            print("Optimierungen wurden rückgängig gemacht.")
        else:
            print("Ungültige Option. Bitte wähle erneut.")

def execute_custom_query():
    query = input("Bitte gib deine SQL-Query ein (Ende mit Semikolon ';'): ")
    if not query.strip().endswith(";"):
        print("Die Query muss mit einem Semikolon ';' enden.")
        return

    try:
        with psycopg.connect(CONNINFO) as conn:
            with conn.cursor() as cur:
                cur.execute(query)
                if cur.description:
                    rows = cur.fetchall()
                    for row in rows:
                        print(row)
                else:
                    print("Query erfolgreich ausgeführt.")
    except psycopg.Error as e:
        print("Fehler beim Ausführen der Query:")
        print(e)

while True:
    print("\n#####\nHauptmenü\n#####")
    print("[0] Beenden")
    print("[1] Datenbankschema erstellen")
    print("[2] Datentransformation durchführen")
    print("[3] Tabellen löschen")
    print("[4] Komplett neu aufbauen (löschen, Schema erstellen, Transformation)")
    print("[5] Eigene Query abschicken")
    print("[6] pgbench Dialog starten")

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
    elif choice == "5":
        execute_custom_query()
    elif choice == "6":
        start_pgbench_dialog()
    else:
        print("Ungültige Option. Bitte wähle erneut.")
