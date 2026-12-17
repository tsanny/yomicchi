#!/usr/bin/env python3
"""A stand-in for AnkiConnect, for tests that must not touch a real collection.

Usage: tools/mock-ankiconnect.py <port> [--log requests.jsonl] [--api-key KEY] [--delay ACTION=SECONDS]...
       [--ignore ACTION]...

POST / takes {action, version, params, key?} and returns {result, error}, like AnkiConnect 6:
version, deckNames, modelNames, modelFieldNames, canAddNotes, canAddNotesWithErrorDetail, addNote,
storeMediaFile, findNotes, notesInfo, updateNoteFields, guiBrowse, multi. Notes live in memory. A note is a duplicate when its first
field's value was added before. GET /audio?term=&reading= returns a Yomitan audioSourceList, and
GET /audio/<name>.mp3 a small audio file. Every request is appended to the log as one JSON line.
--delay makes an action wait before it answers, like a real Anki with a large collection.
--ignore makes an action report success without doing anything, like updateNoteFields on a note open in the browser.
It refuses port 8765, where a real AnkiConnect listens.
"""
import argparse
import json
import re
import threading
import time
import urllib.parse
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

FIELDS = {
    "Lapis": ["Expression", "ExpressionFurigana", "ExpressionReading", "ExpressionAudio", "SelectionText",
              "MainDefinition", "DefinitionPicture", "Sentence", "SentenceFurigana", "SentenceAudio", "Picture",
              "Glossary", "Hint", "IsWordAndSentenceCard", "IsClickCard", "IsSentenceCard", "IsAudioCard",
              "PitchPosition", "PitchCategories", "Frequency", "FreqSort", "MiscInfo"],
    "Basic": ["Front", "Back"],
}
DECKS = ["Default", "Japanese::Vocabulary::Mining Deck"]
# An MPEG audio frame header followed by silence: enough to be a non-empty .mp3.
AUDIO = bytes([0xFF, 0xFB, 0x90, 0x64]) + bytes(413)

args = argparse.ArgumentParser()
args.add_argument("port", type=int)
args.add_argument("--log", default="mock-ankiconnect.jsonl")
args.add_argument("--api-key", default="")
args.add_argument("--delay", action="append", default=[], metavar="ACTION=SECONDS")
args.add_argument("--ignore", action="append", default=[], metavar="ACTION")
opts = args.parse_args()
if opts.port == 8765:
    raise SystemExit("refusing port 8765: that is where a real AnkiConnect listens")
delays = {action: float(seconds) for action, _, seconds in (d.partition("=") for d in opts.delay)}

lock = threading.Lock()  # notes and media
log_lock = threading.Lock()  # separate: storeMediaFile by URL fetches from this server while holding `lock`
notes = []  # {id, deck, model, fields, tags}
media = {}  # filename -> size


class AnkiError(Exception):
    pass


def first_field(note):
    order = FIELDS.get(note.get("modelName"), list(note.get("fields", {})))
    fields = note.get("fields", {})
    name = next((f for f in order if f in fields), next(iter(fields), None))
    return name, fields.get(name, "") if name else ""


def check(note):
    if note.get("modelName") not in FIELDS:
        raise AnkiError(f"model was not found: {note.get('modelName')}")
    if note.get("deckName") not in DECKS:
        raise AnkiError(f"deck was not found: {note.get('deckName')}")
    name, value = first_field(note)
    if not value.strip():
        raise AnkiError("cannot create note because it is empty")
    allow = note.get("options", {}).get("allowDuplicate", False)
    if not allow and any(first_field(n["note"])[1] == value for n in notes):
        raise AnkiError("cannot create note because it is a duplicate")


def find(query):
    ids = None
    for term in re.findall(r'"([^"]*)"|(\S+)', query):
        term = term[0] or term[1]
        key, _, value = term.partition(":")
        key = key.lower()
        if key == "nid":
            match = {n["id"] for n in notes if str(n["id"]) in value.split(",")}
        elif key == "deck":
            match = {n["id"] for n in notes if n["note"]["deckName"] == value or n["note"]["deckName"].startswith(value + "::")}
        elif key == "note":
            match = {n["id"] for n in notes if n["note"]["modelName"] == value}
        else:
            match = {n["id"] for n in notes
                     if any(k.lower() == key and v == value for k, v in n["note"]["fields"].items())}
        ids = match if ids is None else ids & match
    return sorted(ids or [])


def run(action, params):
    if action == "version":
        return 6
    if action == "deckNames":
        return DECKS
    if action == "modelNames":
        return list(FIELDS)
    if action == "modelFieldNames":
        if params.get("modelName") not in FIELDS:
            raise AnkiError(f"model was not found: {params.get('modelName')}")
        return FIELDS[params["modelName"]]
    if action in ("canAddNotes", "canAddNotesWithErrorDetail"):
        out = []
        for note in params.get("notes", []):
            try:
                check(note)
                out.append(True if action == "canAddNotes" else {"canAdd": True})
            except AnkiError as e:
                out.append(False if action == "canAddNotes" else {"canAdd": False, "error": str(e)})
        return out
    if action == "addNote":
        note = params["note"]
        check(note)
        note_id = int(time.time() * 1000) + len(notes)
        notes.append({"id": note_id, "note": note})
        return note_id
    if action == "storeMediaFile":
        name = params["filename"]
        if "data" in params:
            import base64
            media[name] = len(base64.b64decode(params["data"]))
        elif "url" in params:
            with urllib.request.urlopen(params["url"], timeout=5) as r:
                media[name] = len(r.read())
        else:
            raise AnkiError("storeMediaFile needs data, url or path")
        return name
    if action == "findNotes":
        return find(params.get("query", ""))
    if action == "notesInfo":
        by_id = {n["id"]: n["note"] for n in notes}
        return [{"noteId": i, "modelName": by_id[i]["modelName"], "tags": by_id[i].get("tags", []),
                 "fields": {k: {"value": v, "order": o} for o, (k, v) in enumerate(by_id[i]["fields"].items())}}
                if i in by_id else {} for i in params.get("notes", [])]
    if action == "updateNoteFields":
        target = next((n["note"] for n in notes if n["id"] == params["note"]["id"]), None)
        if target is None:
            raise AnkiError("note was not found")
        target["fields"].update(params["note"].get("fields", {}))
        return None
    if action == "guiBrowse":
        return find(params.get("query", ""))
    if action == "multi":
        out = []
        for a in params.get("actions", []):
            try:
                out.append({"result": run(a["action"], a.get("params", {})), "error": None})
            except AnkiError as e:
                out.append({"result": None, "error": str(e)})
        return out
    raise AnkiError("unsupported action")


def log(entry):
    with log_lock, open(opts.log, "a") as f:
        f.write(json.dumps(entry, ensure_ascii=False) + "\n")


class Handler(BaseHTTPRequestHandler):
    def reply(self, status, body, content_type="application/json"):
        data = body if isinstance(body, bytes) else json.dumps(body, ensure_ascii=False).encode()
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_POST(self):
        raw = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        try:
            request = json.loads(raw)
        except ValueError:
            log({"time": time.time(), "method": "POST", "path": self.path, "body": raw.decode(errors="replace")})
            return self.reply(200, {"result": None, "error": "invalid JSON"})
        params = request.get("params", {})
        shown = json.loads(json.dumps(params))
        if isinstance(shown.get("data"), str):
            shown["data"] = f"<base64, {len(shown['data'])} chars>"
        log({"time": time.time(), "method": "POST", "action": request.get("action"), "version": request.get("version"),
             "key": "<set>" if request.get("key") else None, "params": shown})
        if opts.api_key and request.get("key") != opts.api_key:
            return self.reply(200, {"result": None, "error": "valid api key must be provided"})
        time.sleep(delays.get(request.get("action"), 0))
        try:
            with lock:
                result = None if request.get("action") in opts.ignore else run(request.get("action"), params)
            self.reply(200, {"result": result, "error": None})
        except AnkiError as e:
            self.reply(200, {"result": None, "error": str(e)})
        except Exception as e:  # report like AnkiConnect does, never drop the connection
            self.reply(200, {"result": None, "error": f"{type(e).__name__}: {e}"})

    def do_GET(self):
        url = urllib.parse.urlparse(self.path)
        log({"time": time.time(), "method": "GET", "path": self.path})
        if url.path == "/audio":
            q = urllib.parse.parse_qs(url.query)
            term = q.get("term", [""])[0]
            reading = q.get("reading", [""])[0]
            name = urllib.parse.quote(f"{term}_{reading}")
            return self.reply(200, {"type": "audioSourceList", "audioSources": [
                {"name": "mock", "url": f"http://127.0.0.1:{opts.port}/audio/{name}.mp3"}]})
        if url.path.startswith("/audio/") and url.path.endswith(".mp3"):
            return self.reply(200, AUDIO, "audio/mpeg")
        self.reply(404, {"error": "not found"})

    def log_message(self, *_):
        pass


print(f"mock AnkiConnect on 127.0.0.1:{opts.port}, log {opts.log}", flush=True)
ThreadingHTTPServer(("127.0.0.1", opts.port), Handler).serve_forever()
