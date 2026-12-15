#!/usr/bin/env python3
"""Keep the two env files of nadom (spec/ci-deploy.md, Compose apps).

/etc/lab/nadom.env is for php and cron: APP_TAG, the site URLs, and the
database name, user, and password. /etc/lab/nadom-db.env is for db: the same
three as MYSQL_* and the root password. The PHP containers never hold the
root password.

With no file, both are generated with new passwords, and the script prints
"changed". With both files, nothing is written. One file without the other
is an error.
"""

import os
import pathlib
import secrets
import sys

APP = pathlib.Path("/etc/lab/nadom.env")
DB = pathlib.Path("/etc/lab/nadom-db.env")
DB_KEYS = ("MYSQL_DATABASE", "MYSQL_USER", "MYSQL_PASSWORD", "MYSQL_ROOT_PASSWORD")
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

    if not DB.exists():
        sys.exit(f"{APP} exists without {DB}: the root password of the database is lost")
    have = read_env(DB.read_text().splitlines())
    missing = [key for key in DB_KEYS if not have.get(key)]
    if missing:
        sys.exit(f"{DB} has no {', '.join(missing)}")


if __name__ == "__main__":
    main()
