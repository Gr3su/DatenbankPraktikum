from collections import defaultdict
import json
from pathlib import Path
import re

import psycopg
from psycopg import sql

from db_config import CONNINFO, GRAPH_NAME

DATA_DIR = (
    Path(__file__).resolve().parent
    / "src"
    / "english-wordnet-2026-json"
    / "src"
    / "yaml"
)

SYNSET_META_KEYS = {
    "definition",
    "example",
    "ili",
    "members",
    "partOfSpeech",
    "wikidata",
    "source",
    "note",
}

SENSE_META_KEYS = {
    "id",
    "synset",
    "subcat",
    "sent",
    "adjposition",
    "n",
}

SYNSET_ID_RE = re.compile(r"^\d{8}-[nvasr]$")


def _sanitize_rel_type(name: str) -> str:
    cleaned = re.sub(r"[^A-Za-z0-9_]", "_", name).upper()
    if not cleaned or cleaned[0].isdigit():
        cleaned = f"REL_{cleaned}"
    return cleaned


def _init_age(cur):
    cur.execute("LOAD 'age';")
    cur.execute('SET search_path = ag_catalog, "$user", public;')
    cur.execute("SET LOCAL synchronous_commit = off;")


def _ensure_vlabel(cur, label: str):
    cur.execute(
        """
        SELECT l.id, l.seq_name
        FROM ag_catalog.ag_label l
        JOIN ag_catalog.ag_graph g ON l.graph = g.graphid
        WHERE g.name = %s AND l.name = %s;
        """,
        (GRAPH_NAME, label),
    )
    row = cur.fetchone()
    if row is None:
        cur.execute("SELECT ag_catalog.create_vlabel(%s, %s);", (GRAPH_NAME, label))
        cur.execute(
            """
            SELECT l.id, l.seq_name
            FROM ag_catalog.ag_label l
            JOIN ag_catalog.ag_graph g ON l.graph = g.graphid
            WHERE g.name = %s AND l.name = %s;
            """,
            (GRAPH_NAME, label),
        )
        row = cur.fetchone()
    return row[0], row[1]


def _ensure_elabel(cur, label: str):
    cur.execute(
        """
        SELECT 1
        FROM ag_catalog.ag_label l
        JOIN ag_catalog.ag_graph g ON l.graph = g.graphid
        WHERE g.name = %s AND l.name = %s;
        """,
        (GRAPH_NAME, label),
    )
    if cur.fetchone() is None:
        cur.execute("SELECT ag_catalog.create_elabel(%s, %s);", (GRAPH_NAME, label))


def _bulk_insert_vertices(cur, label: str, rows: list[tuple[str, dict]]) -> dict[str, str]:
    """Lädt Knoten per COPY in eine Temp-Tabelle und fügt sie direkt in die AGE-Vertex-Tabelle ein."""
    if not rows:
        return {}

    label_id, seq_name = _ensure_vlabel(cur, label)

    cur.execute(
        "CREATE TEMP TABLE IF NOT EXISTS _tmp_vertices (ext_id TEXT, props TEXT) ON COMMIT DROP;"
    )
    cur.execute("TRUNCATE _tmp_vertices;")

    with cur.copy("COPY _tmp_vertices (ext_id, props) FROM STDIN") as copy:
        for ext_id, props in rows:
            copy.write_row((ext_id, json.dumps(props, ensure_ascii=False)))

    cur.execute(
        sql.SQL(
            """
            WITH inserted AS (
                SELECT
                    ext_id,
                    ag_catalog._graphid(%s::integer, nextval(%s)) AS gid,
                    props::ag_catalog.agtype AS props
                FROM _tmp_vertices
            ),
            ins AS (
                INSERT INTO {}.{} (id, properties)
                SELECT gid, props FROM inserted
            )
            SELECT ext_id, gid::text FROM inserted;
            """
        ).format(sql.Identifier(GRAPH_NAME), sql.Identifier(label)),
        (label_id, f'"{GRAPH_NAME}"."{seq_name}"'),
    )
    id_map = {ext_id: gid for ext_id, gid in cur.fetchall()}
    print(f"  {label}: {len(id_map)} Knoten importiert")
    return id_map


def _load_existing_id_map(cur, label: str) -> dict[str, str]:
    cur.execute(
        """
        SELECT 1 FROM ag_catalog.ag_label l
        JOIN ag_catalog.ag_graph g ON l.graph = g.graphid
        WHERE g.name = %s AND l.name = %s;
        """,
        (GRAPH_NAME, label),
    )
    if cur.fetchone() is None:
        return {}

    cur.execute(
        sql.SQL(
            """
            SELECT
                btrim(ag_catalog.agtype_access_operator(VARIADIC ARRAY[properties, '"id"'::agtype])::text, '"'),
                id::text
            FROM {}.{};
            """
        ).format(sql.Identifier(GRAPH_NAME), sql.Identifier(label))
    )
    return {ext_id: gid for ext_id, gid in cur.fetchall() if ext_id is not None}


def _bulk_insert_edges(
    cur,
    rel_type: str,
    edges: list[tuple[str, str]],
    src_map: dict[str, str],
    dst_map: dict[str, str],
):
    """Fügt alle Kanten eines Typs per COPY in die AGE-Edge-Tabelle ein."""
    resolved = [
        (src_map[s], dst_map[t])
        for s, t in edges
        if s in src_map and t in dst_map
    ]
    if not resolved:
        return

    _ensure_elabel(cur, rel_type)

    with cur.copy(
        sql.SQL("COPY {}.{} (start_id, end_id) FROM STDIN").format(
            sql.Identifier(GRAPH_NAME), sql.Identifier(rel_type)
        )
    ) as copy:
        for start_gid, end_gid in resolved:
            copy.write_row((start_gid, end_gid))

    print(f"  {rel_type}: {len(resolved)} Kanten importiert")


def import_frames():
    frames_path = DATA_DIR / "frames.json"
    with frames_path.open("r", encoding="utf-8") as f:
        data = json.load(f)

    rows = [(k, {"id": k, "pattern": v}) for k, v in data.items()]

    with psycopg.connect(CONNINFO) as conn:
        with conn.cursor() as cur:
            _init_age(cur)
            _bulk_insert_vertices(cur, "Frame", rows)
        conn.commit()


def import_synsets():
    synsets = []
    synset_rels = defaultdict(list)

    synset_files = sorted(
        p
        for p in DATA_DIR.glob("*.json")
        if not p.name.startswith("entries-") and p.name != "frames.json"
    )

    for file_path in synset_files:
        with file_path.open("r", encoding="utf-8") as f:
            data = json.load(f)

        for synset_id, payload in data.items():
            synsets.append(
                (
                    synset_id,
                    {
                        "id": synset_id,
                        "pos": payload.get("partOfSpeech"),
                        "ili": payload.get("ili"),
                        "wikidata": payload.get("wikidata"),
                        "definitions": payload.get("definition", []),
                        "examples": payload.get("example", []),
                        "members": payload.get("members", []),
                    },
                )
            )

            for key, value in payload.items():
                if key in SYNSET_META_KEYS or not isinstance(value, list):
                    continue
                rel_type = _sanitize_rel_type(key)
                for target_id in value:
                    if isinstance(target_id, str):
                        synset_rels[rel_type].append((synset_id, target_id))

    with psycopg.connect(CONNINFO) as conn:
        with conn.cursor() as cur:
            _init_age(cur)
            synset_map = _bulk_insert_vertices(cur, "Synset", synsets)
            for rel_type, edges in sorted(synset_rels.items()):
                _bulk_insert_edges(cur, rel_type, edges, synset_map, synset_map)
        conn.commit()


def import_entries():
    words = []
    senses = []
    word_sense_links = []
    sense_synset_links = []
    sense_frame_links = []
    sense_to_sense_rels = defaultdict(list)
    sense_to_synset_rels = defaultdict(list)

    entry_files = sorted(DATA_DIR.glob("entries-*.json"))

    for file_path in entry_files:
        with file_path.open("r", encoding="utf-8") as f:
            data = json.load(f)

        for lemma, pos_map in data.items():
            for pos, entry_data in pos_map.items():
                word_id = f"{lemma}#{pos}"
                pronunciations = [
                    f"{p['value']} ({p['variety']})" if "variety" in p else p["value"]
                    for p in entry_data.get("pronunciation", [])
                    if isinstance(p, dict) and "value" in p
                ]
                forms = [
                    str(form)
                    for form in entry_data.get("form", [])
                    if isinstance(form, str)
                ]

                words.append(
                    (
                        word_id,
                        {
                            "id": word_id,
                            "lemma": lemma,
                            "pos": pos,
                            "pronunciations": pronunciations,
                            "forms": forms,
                        },
                    )
                )

                for sense in entry_data.get("sense", []):
                    sense_id = sense["id"]
                    senses.append(
                        (
                            sense_id,
                            {
                                "id": sense_id,
                                "adjposition": sense.get("adjposition"),
                                "examples": sense.get("sent", []),
                            },
                        )
                    )
                    word_sense_links.append((word_id, sense_id))

                    if "synset" in sense:
                        sense_synset_links.append((sense_id, sense["synset"]))

                    for frame_id in sense.get("subcat", []):
                        sense_frame_links.append((sense_id, frame_id))

                    for key, value in sense.items():
                        if key in SENSE_META_KEYS or not isinstance(value, list):
                            continue
                        rel_type = _sanitize_rel_type(key)
                        for target_id in value:
                            if not isinstance(target_id, str):
                                continue
                            if SYNSET_ID_RE.match(target_id):
                                sense_to_synset_rels[rel_type].append((sense_id, target_id))
                            else:
                                sense_to_sense_rels[rel_type].append((sense_id, target_id))

    with psycopg.connect(CONNINFO) as conn:
        with conn.cursor() as cur:
            _init_age(cur)
            word_map = _bulk_insert_vertices(cur, "Word", words)
            sense_map = _bulk_insert_vertices(cur, "Sense", senses)
            synset_map = _load_existing_id_map(cur, "Synset")
            frame_map = _load_existing_id_map(cur, "Frame")

            _bulk_insert_edges(cur, "HAS_SENSE", word_sense_links, word_map, sense_map)
            _bulk_insert_edges(cur, "IN_SYNSET", sense_synset_links, sense_map, synset_map)
            _bulk_insert_edges(cur, "HAS_FRAME", sense_frame_links, sense_map, frame_map)

            for rel_type, edges in sorted(sense_to_sense_rels.items()):
                _bulk_insert_edges(cur, rel_type, edges, sense_map, sense_map)

            for rel_type, edges in sorted(sense_to_synset_rels.items()):
                _bulk_insert_edges(cur, rel_type, edges, sense_map, synset_map)
        conn.commit()


def import_all():
    import_frames()
    import_synsets()
    import_entries()
