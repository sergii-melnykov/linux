#!/usr/bin/env python3
"""Point the login user's npm and cargo clients at infra-vm."""

import json
import os
import pathlib
import re
import sys

NPM_REGISTRY = "https://npm.lab.local"
CARGO_PUBLISH = "sparse+https://cargo.lab.local/api/v1/crates/"
CARGO_PROXY = "sparse+https://cargo.lab.local/api/v1/cratesio/"
TABLE_HEADER = re.compile(r"^\[[^\[\]]+\]$")


def main():
    ca = pathlib.Path(sys.argv[1])
    if not ca.is_file():
        raise SystemExit(f"missing {ca}")
    home = pathlib.Path(os.environ["HOME"])
    changed = False
    changed |= install_npm(home / ".npmrc", ca)
    changed |= install_cargo(home / ".cargo" / "config.toml", ca)
    print("changed" if changed else "unchanged")


def assignment(line):
    body = line.strip()
    if not body or body[0] in "#;" or "=" not in body:
        return None
    key, value = body.split("=", 1)
    return key.strip(), value.strip()


def install_npm(path, ca):
    wanted = {
        "registry": NPM_REGISTRY,
        "@me1a:registry": NPM_REGISTRY,
        "//npm.lab.local/:cafile": str(ca),
    }
    previous = path.read_text() if path.exists() else ""
    seen = set()
    out = []
    for line in previous.splitlines():
        parsed = assignment(line)
        if parsed is None:
            out.append(line)
            continue
        key, value = parsed
        if key == "cafile" and value == str(ca):
            continue
        if key in wanted:
            if key in seen:
                continue
            seen.add(key)
            out.append(f"{key}={wanted[key]}")
            continue
        out.append(line)
    for key, value in wanted.items():
        if key not in seen:
            out.append(f"{key}={value}")
    text = "\n".join(out).rstrip("\n") + "\n"
    mode = 0o600 if "_authToken" in text else 0o644
    return write_if_changed(path, text, mode)


def install_cargo(path, ca):
    previous = path.read_text() if path.exists() else ""
    preamble, tables = parse_tables(previous)
    bodies = {name: body for name, body in tables}
    http_body = render_http(bodies.get("http", []), ca)
    owned = {
        "http": http_body,
        "registries.kellnr": [
            f'index = "{CARGO_PUBLISH}"',
            'credential-provider = ["cargo:token"]',
        ],
        "source.crates-io": ['replace-with = "kellnr-cratesio"'],
        "source.kellnr-cratesio": [f'registry = "{CARGO_PROXY}"'],
    }
    blocks = []
    if any(line.strip() for line in preamble):
        blocks.append("\n".join(preamble).rstrip("\n"))
    for name in owned:
        blocks.append("[" + name + "]\n" + "\n".join(owned[name]))
    for name, body in tables:
        if name in owned:
            continue
        body_text = "\n".join(body).rstrip("\n")
        blocks.append("[" + name + "]" + (("\n" + body_text) if body_text else ""))
    text = "\n\n".join(blocks).rstrip("\n") + "\n"
    return write_if_changed(path, text)


def render_http(body, ca):
    kept = []
    for line in body:
        parsed = assignment(line)
        if parsed is not None and parsed[0] == "cainfo":
            continue
        kept.append(line)
    while kept and not kept[-1].strip():
        kept.pop()
    kept.append("cainfo = " + json.dumps(str(ca)))
    return kept


def parse_tables(text):
    preamble = []
    tables = []
    current = None
    for line in text.splitlines():
        if TABLE_HEADER.match(line.strip()):
            current = line.strip()[1:-1].strip()
            tables.append((current, []))
            continue
        if current is None:
            preamble.append(line)
        else:
            tables[-1][1].append(line)
    return preamble, tables


def write_if_changed(path, text, mode=0o644):
    previous = path.read_text() if path.exists() else None
    if previous == text:
        if path.exists():
            path.chmod(mode)
        return False
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(text)
    path.chmod(mode)
    return True


if __name__ == "__main__":
    main()
