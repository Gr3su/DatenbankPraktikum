from collections import defaultdict
import json
from pathlib import Path
import re

import psycopg

from db_config import CONNINFO, GRAPH_NAME

DATA_DIR = (
    Path(__file__).resolve().parent
    / "src"
    / "english-wordnet-2026-json"
    / "src"
    / "yaml"
)

BATCH_SIZE = 1000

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


def _chunked(items: list, size: int = BATCH_SIZE):
    for i in range(0, len(items), size):
        yield items[i : i + size]


def _init_age(cur):
    cur.execute("LOAD 'age';")
    cur.execute('SET search_path = ag_catalog, "$user", public;')


def _run_cypher_batched(cur, cypher_query: str, rows: list, label: str):
    total = len(rows)
    if total == 0:
        return
    sql = f"SELECT * FROM cypher('{GRAPH_NAME}', $$ {cypher_query} $$, %s::agtype) AS (v agtype);"
    for idx, batch in enumerate(_chunked(rows), start=1):
        cur.execute(sql, (json.dumps({"batch": batch}),))
        done = min(idx * BATCH_SIZE, total)
        if done == total or idx % 10 == 0:
            print(f"  {label}: {done}/{total}")


def import_frames():
    frames_path = DATA_DIR / "frames.json"
    with frames_path.open("r", encoding="utf-8") as f:
        data = json.load(f)

    rows = [{"id": k, "pattern": v} for k, v in data.items()]

    with psycopg.connect(CONNINFO) as conn:
        with conn.cursor() as cur:
            _init_age(cur)
            _run_cypher_batched(
                cur,
                """
                UNWIND $batch AS row
                CREATE (:Frame {id: row.id, pattern: row.pattern})
                """,
                rows,
                "Frames",
            )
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
                {
                    "id": synset_id,
                    "pos": payload.get("partOfSpeech"),
                    "ili": payload.get("ili"),
                    "wikidata": payload.get("wikidata"),
                    "definitions": payload.get("definition", []),
                    "examples": payload.get("example", []),
                    "members": payload.get("members", []),
                }
            )

            for key, value in payload.items():
                if key in SYNSET_META_KEYS or not isinstance(value, list):
                    continue
                rel_type = _sanitize_rel_type(key)
                for target_id in value:
                    if isinstance(target_id, str):
                        synset_rels[rel_type].append(
                            {"source": synset_id, "target": target_id}
                        )

    with psycopg.connect(CONNINFO) as conn:
        with conn.cursor() as cur:
            _init_age(cur)
            _run_cypher_batched(
                cur,
                """
                UNWIND $batch AS row
                CREATE (:Synset {
                    id: row.id,
                    pos: row.pos,
                    ili: row.ili,
                    wikidata: row.wikidata,
                    definitions: row.definitions,
                    examples: row.examples,
                    members: row.members
                })
                """,
                synsets,
                "Synsets",
            )

            for rel_type, rows in sorted(synset_rels.items()):
                _run_cypher_batched(
                    cur,
                    f"""
                    UNWIND $batch AS row
                    MATCH (a:Synset {{id: row.source}}), (b:Synset {{id: row.target}})
                    CREATE (a)-[:{rel_type}]->(b)
                    """,
                    rows,
                    f"Synset-[:{rel_type}]->Synset",
                )
        conn.commit()


def import_entries():
    words = []
    senses = []
    word_sense_links = []
    sense_synset_links = []
    sense_frame_links = []
    sense_to_sense_rels = defaultdict(list)
    sense_to_synset_rels = defaultdict(list)

    entry_files = sorted(data_file for data_file in DATA_DIR.glob("entries-*.json"))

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
                    {
                        "id": word_id,
                        "lemma": lemma,
                        "pos": pos,
                        "pronunciations": pronunciations,
                        "forms": forms,
                    }
                )

                for sense in entry_data.get("sense", []):
                    sense_id = sense["id"]
                    senses.append(
                        {
                            "id": sense_id,
                            "adjposition": sense.get("adjposition"),
                            "examples": sense.get("sent", []),
                        }
                    )
                    word_sense_links.append({"word_id": word_id, "sense_id": sense_id})

                    if "synset" in sense:
                        sense_synset_links.append(
                            {"sense_id": sense_id, "synset_id": sense["synset"]}
                        )

                    for frame_id in sense.get("subcat", []):
                        sense_frame_links.append(
                            {"sense_id": sense_id, "frame_id": frame_id}
                        )

                    for key, value in sense.items():
                        if key in SENSE_META_KEYS or not isinstance(value, list):
                            continue
                        rel_type = _sanitize_rel_type(key)
                        for target_id in value:
                            if not isinstance(target_id, str):
                                continue
                            if SYNSET_ID_RE.match(target_id):
                                sense_to_synset_rels[rel_type].append(
                                    {"source": sense_id, "target": target_id}
                                )
                            else:
                                sense_to_sense_rels[rel_type].append(
                                    {"source": sense_id, "target": target_id}
                                )

    with psycopg.connect(CONNINFO) as conn:
        with conn.cursor() as cur:
            _init_age(cur)
            _run_cypher_batched(
                cur,
                """
                UNWIND $batch AS row
                CREATE (:Word {
                    id: row.id,
                    lemma: row.lemma,
                    pos: row.pos,
                    pronunciations: row.pronunciations,
                    forms: row.forms
                })
                """,
                words,
                "Words",
            )
            _run_cypher_batched(
                cur,
                """
                UNWIND $batch AS row
                CREATE (:Sense {
                    id: row.id,
                    adjposition: row.adjposition,
                    examples: row.examples
                })
                """,
                senses,
                "Senses",
            )
            _run_cypher_batched(
                cur,
                """
                UNWIND $batch AS row
                MATCH (w:Word {id: row.word_id}), (s:Sense {id: row.sense_id})
                CREATE (w)-[:HAS_SENSE]->(s)
                """,
                word_sense_links,
                "HAS_SENSE",
            )
            _run_cypher_batched(
                cur,
                """
                UNWIND $batch AS row
                MATCH (s:Sense {id: row.sense_id}), (syn:Synset {id: row.synset_id})
                CREATE (s)-[:IN_SYNSET]->(syn)
                """,
                sense_synset_links,
                "IN_SYNSET",
            )
            _run_cypher_batched(
                cur,
                """
                UNWIND $batch AS row
                MATCH (s:Sense {id: row.sense_id}), (f:Frame {id: row.frame_id})
                CREATE (s)-[:HAS_FRAME]->(f)
                """,
                sense_frame_links,
                "HAS_FRAME",
            )

            for rel_type, rows in sorted(sense_to_sense_rels.items()):
                _run_cypher_batched(
                    cur,
                    f"""
                    UNWIND $batch AS row
                    MATCH (a:Sense {{id: row.source}}), (b:Sense {{id: row.target}})
                    CREATE (a)-[:{rel_type}]->(b)
                    """,
                    rows,
                    f"Sense-[:{rel_type}]->Sense",
                )

            for rel_type, rows in sorted(sense_to_synset_rels.items()):
                _run_cypher_batched(
                    cur,
                    f"""
                    UNWIND $batch AS row
                    MATCH (a:Sense {{id: row.source}}), (b:Synset {{id: row.target}})
                    CREATE (a)-[:{rel_type}]->(b)
                    """,
                    rows,
                    f"Sense-[:{rel_type}]->Synset",
                )
        conn.commit()


def import_all():
    import_frames()
    import_synsets()
    import_entries()
