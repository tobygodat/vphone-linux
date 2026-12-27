"""Read --responses FILE.json: the answers an app gets for its URLSession requests. Nothing here is fetched."""

import json
import os
import re
import stat
from pathlib import Path
from urllib.parse import urlsplit

from resources import FILE_LIMIT, MIB, TOTAL_LIMIT, describe, read, write_json

COUNT_LIMIT = 1000
WAIT_LIMIT = 60000
KEYS = {"status", "headers", "file", "text", "json", "wait", "error"}
ERRORS = {
    "badServerResponse": -1011, "badURL": -1000, "cancelled": -999, "cannotConnectToHost": -1004,
    "cannotFindHost": -1003, "dataNotAllowed": -1020, "networkConnectionLost": -1005,
    "notConnectedToInternet": -1009, "secureConnectionFailed": -1200, "timedOut": -1001, "unknown": -1,
}


def unique(pairs):
    found = {}
    for key, value in pairs:
        if key in found:
            raise ValueError(f"{key!r} is listed twice")
        found[key] = value
    return found


def request_key(text):
    """Write a request as the app's support module does, so that both compare as plain text."""
    method, space, url = text.partition(" ")
    if not space or not re.fullmatch(r"[A-Z]+", method):
        raise ValueError(f'{text!r}: start with the method, for example "GET https://example.com/items"')
    if not re.fullmatch(r"[!-~]+", url):
        raise ValueError(f"{text!r}: write the URL percent-encoded, without spaces")
    parts = urlsplit(url)
    if parts.scheme.lower() not in ("http", "https") or not parts.hostname:
        raise ValueError(f"{text!r}: expected an http or https URL")
    if "#" in url or "@" in parts.netloc:
        raise ValueError(f"{text!r}: leave out the fragment and any user name")
    scheme, host = parts.scheme.lower(), parts.netloc.lower()
    host = host.removesuffix({"http": ":80", "https": ":443"}[scheme])
    query = "?" + "&".join(sorted(parts.query.split("&"))) if parts.query else ""
    return f"{method} {scheme}://{host}{parts.path or '/'}{query}"


def body_path(root, name):
    if not isinstance(name, str) or not name.isprintable() or "\\" in name:
        raise ValueError(f"unsafe file name {name!r}")
    if any(part in ("", ".", "..") for part in name.split("/")):
        raise ValueError(f"{name!r} must stay inside the folder of the responses file")
    path = root
    for part in name.split("/"):
        path /= part
        if path.is_symlink():
            raise ValueError(f"{name!r} is or goes through a symlink")
    return path


def answer(item, root):
    """Check one answer. Returns what the app needs and the body's bytes."""
    if not isinstance(item, dict) or item.keys() - KEYS:
        raise ValueError(f"expected an object with only {', '.join(sorted(KEYS))}")
    wait, body = item.get("wait", 0), [key for key in ("file", "text", "json") if key in item]
    if type(wait) is not int or not 0 <= wait <= WAIT_LIMIT:
        raise ValueError(f"wait needs 0 to {WAIT_LIMIT} milliseconds")
    if "error" in item:
        if item.keys() - {"error", "wait"}:
            raise ValueError("error goes only with wait")
        if not isinstance(item["error"], str) or item["error"] not in ERRORS:
            raise ValueError(f"unknown error {item['error']!r}. Use one of {', '.join(ERRORS)}")
        return {"error": ERRORS[item["error"]], "wait": wait}, None
    if len(body) > 1:
        raise ValueError("use only one of file, text and json")
    status, headers = item.get("status", 200), item.get("headers", {})
    if type(status) is not int or not 200 <= status <= 599:
        raise ValueError("status needs a number from 200 to 599")
    if not isinstance(headers, dict):
        raise ValueError("headers needs an object")
    for name, value in headers.items():
        if not re.fullmatch(r"[!#$%&'*+.^_`|~0-9A-Za-z-]+", name) or not isinstance(value, str) or not value.isprintable():
            raise ValueError(f"invalid header {name!r}")
        if name.lower() == "www-authenticate":
            raise ValueError("WWW-Authenticate is not supported. Send the 401 without it")
    data = b""
    if "file" in item:
        path = body_path(root, item["file"])
        try:
            data = read(path, FILE_LIMIT)
        except (OSError, ValueError) as error:
            raise ValueError(f"{item['file']}: {describe(error)}") from None
    elif "text" in item:
        if not isinstance(item["text"], str):
            raise ValueError("text needs a string")
        data = item["text"].encode()
    elif "json" in item:
        data = json.dumps(item["json"], ensure_ascii=False).encode()
    return {"status": status, "headers": headers, "wait": wait}, data


def load(path):
    try:
        if path.is_symlink():
            raise ValueError("is a symlink")
        table = json.loads(read(path, MIB), object_pairs_hook=unique)
    except (OSError, ValueError, RecursionError) as error:
        raise ValueError(f"--responses {path}: {describe(error)}") from None
    if not isinstance(table, dict) or not table:
        raise ValueError(f'--responses {path}: expected an object such as {{"GET https://example.com/": {{"text": "Hi"}}}}')
    return table


def compile_responses(path, bundle):
    """Write the answers and their bodies beside the executable. Returns how many requests they cover."""
    table, folder, total = {}, bundle / "vphone-responses", 0
    folder.mkdir()
    entries = load(path)
    root = path.parent.resolve()
    for name, items in entries.items():
        try:
            key = request_key(name)
            if key in table:
                raise ValueError("the same request is listed twice")
            table[key] = []
            for item in items if isinstance(items, list) and items else [items]:
                reply, data = answer(item, root)
                if data is not None:
                    total += len(data)
                    reply["body"] = f"{sum(map(len, table.values())) + 1}"
                    (folder / reply["body"]).write_bytes(data)
                table[key].append(reply)
        except ValueError as error:
            raise ValueError(f"--responses {path.name}, {name}: {error}") from None
        if total > TOTAL_LIMIT or sum(map(len, table.values())) > COUNT_LIMIT:
            raise ValueError(f"--responses {path.name}: more than {COUNT_LIMIT} answers or {TOTAL_LIMIT // MIB} MiB")
    write_json(bundle / "vphone-responses.json", [{"request": key, "answers": items} for key, items in table.items()])
    return len(table)


def files(path):
    """The responses file and its bodies, whose changes make a build stale."""
    yield path
    try:
        table = load(path)
    except ValueError:
        return
    for items in table.values():
        for item in items if isinstance(items, list) else [items]:
            if isinstance(item, dict) and "file" in item:
                try:
                    yield body_path(path.parent.resolve(), item["file"])
                except ValueError:
                    pass
