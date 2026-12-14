# Backup

Part of [../SPEC.md](../SPEC.md).

## Scope

Only the two public Compose apps on apps-vm are backed up.

| Artifact | Source |
| --- | --- |
| `notebook.sql.gz` | `pg_dump` from the notebook Postgres container |
| `nadom.sql.gz` | `mariadb-dump --single-transaction --routines` from the nadom `db` container |
| `nadom-image.tar` | volume `nadom-image` (uploaded product images; not in git) |

Not backed up, on purpose:

- infra-vm: Gitea, Verdaccio, Kellnr, Zot. Git history is on GitHub; the rest is rebuilt.
- k3s on apps-vm: the datastore and local-path volumes. Staging and test data.

## Mechanism

- Role `backup` runs only in the apps play.
- `lab-backup.timer` (03:00, `Persistent=true`) runs `/usr/local/sbin/lab-backup`, which writes the three artifacts to a staging directory and runs `rclone copy` to `r2:lab-backup/lab/apps/<UTC timestamp>/`.
- A project that is not deployed is skipped. When neither is deployed the run uploads nothing and exits 0.
- A failed dump of a deployed project fails the unit. Nothing partial is uploaded as a success.
- `/etc/lab/backup/rclone.conf`, mode `0600`, is rendered from the vault. The R2 key is scoped to bucket `lab-backup`, object read and write, because it sits next to a public app.
- The apps play starts the service once when a project is deployed and the prefix holds no object.
- Until `vault_r2_account_id` is a real account ID (32 hex digits), backups are off: the role installs nothing, stops a timer left by an earlier run, and `verify.yml` skips the R2 check.

## Retention

A lifecycle rule on bucket `lab-backup`, set once in the Cloudflare dashboard: expire objects under `lab/` after 30 days, abort incomplete multipart uploads after 7 days. Ansible does not apply it. No script deletes objects.

## Restore

Manual. The play never restores, because a repeated run could overwrite a live database. The same steps move live data from the host at cutover: take the dumps on the host instead of from R2.

On apps-vm, as root:

```bash
rclone copy --config /etc/lab/backup/rclone.conf r2:lab-backup/lab/apps/<timestamp>/ /root/restore/

gunzip -c /root/restore/notebook.sql.gz \
  | docker-compose -f /etc/lab/notebook/compose.yml exec -T postgres psql -U "$POSTGRES_USER" "$POSTGRES_DB"

gunzip -c /root/restore/nadom.sql.gz \
  | docker-compose -f /etc/lab/nadom/compose.yml exec -T db sh -c 'mariadb -uroot -p"$MYSQL_ROOT_PASSWORD" "$MYSQL_DATABASE"'

tar -C "$(docker volume inspect --format '{{.Mountpoint}}' nadom_nadom-image)" -xf /root/restore/nadom-image.tar
```

Service and variable names follow the Compose files; check them before the first restore.
