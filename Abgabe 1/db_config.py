import os
from pathlib import Path

# Zentrale Konfiguration: docker/.env (wird auch von docker-compose gelesen).
# Eine gesetzte Umgebungsvariable DB_PORT hat Vorrang.
ENV_FILE = Path(__file__).resolve().parent.parent / "docker" / ".env"


def _read_env_file(path: Path) -> dict:
    values = {}
    if path.exists():
        for line in path.read_text(encoding="utf-8").splitlines():
            line = line.strip()
            if line and not line.startswith("#") and "=" in line:
                key, value = line.split("=", 1)
                values[key.strip()] = value.strip().strip('"').strip("'")
    return values


DB_PORT = os.environ.get("DB_PORT") or _read_env_file(ENV_FILE).get("DB_PORT", "5432")

CONNINFO = f"host=localhost port={DB_PORT} dbname=postgres user=postgres password=postgres"
