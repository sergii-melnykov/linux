#!/usr/bin/env python3
"""Keep the two env files of nadom (spec/ci-deploy.md, Compose apps).

/etc/lab/nadom.env is for php and cron: APP_TAG, the site URLs, and the
database name, user, and password. /etc/lab/nadom-db.env is for db: the same
three as MYSQL_* and the root password. The PHP containers never hold the
root password.

Three states:
- No file: both are generated with new passwords.
- Only nadom.env, with the root password in it (the old single file): the
  MYSQL_* lines move to nadom-db.env and the root password leaves nadom.env.
  No password is rotated.
- Both files, split: nothing is written.

Prints "changed" when it wrote a file.
"""

import os
import pathlib
import secrets
import sys

APP = pathlib.Path("/etc/lab/nadom.env")
DB = pathlib.Path("/etc/lab/nadom-db.env")
DB_KEYS = ("MYSQL_DATABASE", "MYSQL_USER", "MYSQL_PASSWORD", "MYSQL_ROOT_PASSWORD")
# Keys that must not stay in the file of the PHP containers.
NOT_FOR_APP = DB_KEYS + ("DB_ROOT_PASSWORD",)


def key_of(line):
    return line.split("=", 1)[0] if "=" in line else ""


def read_env(lines):
    return dict(line.split("=", 1) for line in lines if "=" in line)


def write(path, lines):
    tmp = path.with_name(path.name + ".tmp")
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as handle:
        handle.write("\n".join(lines) + "\n")
    os.chown(tmp, 0, 0)
    tmp.replace(path)


def generate():
    password = secrets.token_hex(24)
    root = secrets.token_hex(24)
    write(
        DB,
        [
            "MYSQL_DATABASE=opencart",
            "MYSQL_USER=opencart",
            f"MYSQL_PASSWORD={password}",
            f"MYSQL_ROOT_PASSWORD={root}",
        ],
    )
    write(
        APP,
        [
            "APP_TAG=pending",
            "SITE_URL=https://housemaster.od.ua/",
            "SITE_URL_ALIASES=https://nadom.lab.local/",
            "OLD_SITE_URL=https://housemaster.od.ua/",
            "DB_DATABASE=opencart",
            "DB_USERNAME=opencart",
            f"DB_PASSWORD={password}",
            "DB_PREFIX=m_",
        ],
    )


def main():
    if not APP.exists():
        if DB.exists():
            sys.exit(f"{DB} exists without {APP}: the database password of the app is lost")
        generate()
        print("changed")
        return

    lines = [line for line in APP.read_text().splitlines() if line.strip()]
    changed = False

    if not DB.exists():
        old = read_env(lines)
        missing = [key for key in DB_KEYS if not old.get(key)]
        if missing:
            sys.exit(f"{APP} has no {', '.join(missing)} and {DB} does not exist")
        # The db file goes first: a stop after it loses no password.
        write(DB, [f"{key}={old[key]}" for key in DB_KEYS])
        changed = True

    have = read_env(DB.read_text().splitlines())
    missing = [key for key in DB_KEYS if not have.get(key)]
    if missing:
        sys.exit(f"{DB} has no {', '.join(missing)}")

    kept = [line for line in lines if key_of(line) not in NOT_FOR_APP]
    if kept != lines:
        write(APP, kept)
        changed = True

    if changed:
        print("changed")


if __name__ == "__main__":
    main()
