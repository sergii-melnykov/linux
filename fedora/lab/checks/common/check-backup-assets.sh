#!/usr/bin/env bash
set -euo pipefail

LAB_DIR="$(CDPATH= builtin cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"

python3 - "${LAB_DIR}" <<'PY'
import pathlib
import re
import sys

root = pathlib.Path(sys.argv[1])
errors = []

def text(path):
    file = root / path
    if not file.is_file():
        errors.append(f"{path} missing")
        return ""
    return file.read_text()

example = text("ansible/roles/common/backup/files/rclone.conf.example")
script = text("ansible/roles/common/backup/files/lab-backup")
timer = text("ansible/roles/common/backup/files/lab-backup.timer")
service = text("ansible/roles/common/backup/templates/lab-backup.service.j2")
lifecycle = text("ansible/roles/common/backup/templates/lifecycle.json.j2")
tasks = text("ansible/roles/common/backup/tasks/main.yml")
infra = text("ansible/playbooks/infra/main.yml")
apps = text("ansible/playbooks/apps/main.yml")
group_vars = text("ansible/group_vars/all.yml")

for needle in (
    "[r2]",
    "type = s3",
    "provider = Cloudflare",
    "access_key_id = ACCESS_KEY",
    "secret_access_key = SECRET_ACCESS_KEY",
    "region = auto",
    "endpoint = https://ACCOUNT_ID.r2.cloudflarestorage.com",
    "acl = private",
    "no_check_bucket = true",
):
    if example and needle not in example:
        errors.append(f"rclone.conf.example missing {needle!r}")

if example and re.search(
    r"https://(?!ACCOUNT_ID\.)[0-9a-f]{32}\.r2\.cloudflarestorage\.com",
    example,
):
    errors.append("rclone.conf.example contains a real R2 account id")

role = root / "ansible/roles/common/backup"
if role.is_dir():
    for path in role.rglob("*"):
        if not path.is_file():
            continue
        rel = path.relative_to(root).as_posix()
        if path.name == "rclone.conf":
            errors.append(f"{rel} is a filled rclone.conf")
        body = path.read_text()
        for match in re.finditer(r"(?m)^access_key_id\s*=\s*(\S+)", body):
            if match.group(1) != "ACCESS_KEY":
                errors.append(f"{rel} has a live access_key_id")
        for match in re.finditer(r"(?m)^secret_access_key\s*=\s*(\S+)", body):
            if match.group(1) != "SECRET_ACCESS_KEY":
                errors.append(f"{rel} has a live secret_access_key")

for needle in (
    "set -euo pipefail",
    "docker-compose -f /etc/lab/gitea/compose.yml exec -T postgres",
    "pg_dump -U gitea gitea",
    "gitea_gitea",
    "verdaccio_verdaccio",
    "kellnr_kellnr",
    "zot_zot",
    'sqlite3 /var/lib/rancher/k3s/server/db/state.db ".backup',
    "/var/lib/rancher/k3s/storage",
    "rclone copy",
    '--header-upload "Cache-Control: no-transform"',
    "r2:${LAB_R2_BUCKET}/${LAB_R2_PREFIX}/${role}/${stamp}/",
):
    if script and needle not in script:
        errors.append(f"lab-backup missing {needle!r}")

if script and re.search(r"rclone\s+(sync|delete|purge)|--delete|etcd-snapshot", script):
    errors.append("lab-backup deletes remote objects or uses etcd-snapshot")

for needle in (
    "OnCalendar=*-*-* 03:00:00",
    "Persistent=true",
    "WantedBy=timers.target",
):
    if timer and needle not in timer:
        errors.append(f"lab-backup.timer missing {needle!r}")

for needle in ("lifecycle", "aws", "put-bucket", "rclone"):
    if timer and needle in timer:
        errors.append(f"lab-backup.timer contains {needle!r}")

for needle in (
    "Type=oneshot",
    "Environment=LAB_R2_BUCKET={{ lab_r2_bucket }}",
    "Environment=LAB_R2_PREFIX={{ lab_r2_prefix }}",
    "ExecStart=/usr/local/sbin/lab-backup {{ lab_backup_role }}",
):
    if service and needle not in service:
        errors.append(f"lab-backup.service.j2 missing {needle!r}")

if service and ("WantedBy=" in service or "[Install]" in service):
    errors.append("lab-backup.service.j2 enables the service")

if service and re.search(r"lifecycle|put-bucket|rclone\s+(sync|delete|purge)", service):
    errors.append("lab-backup.service.j2 contains lifecycle or a remote delete")

if lifecycle and not re.search(
    r'"Expiration"\s*:\s*\{\s*"Days"\s*:\s*\{\{\s*lab_backup_expire_days\s*\}\}',
    lifecycle,
):
    errors.append("lifecycle.json.j2 Expiration does not use lab_backup_expire_days")

if lifecycle and not re.search(
    r'"AbortIncompleteMultipartUpload"\s*:\s*\{\s*"DaysAfterInitiation"\s*:\s*\{\{\s*lab_backup_abort_multipart_days\s*\}\}',
    lifecycle,
):
    errors.append("lifecycle.json.j2 missing abort incomplete multipart")

if lifecycle and '"Prefix": "{{ lab_r2_prefix }}/"' not in lifecycle:
    errors.append("lifecycle.json.j2 prefix is not lab_r2_prefix")

for needle in (
    "lab_r2_bucket: lab-backup",
    "lab_r2_prefix: lab",
    "lab_backup_expire_days: 30",
    "lab_backup_abort_multipart_days: 7",
):
    if group_vars and needle not in group_vars:
        errors.append(f"group_vars/all.yml missing {needle!r}")

for needle in (
    "lab_backup_role: \"{{ 'infra' if 'infra' in group_names else 'apps' }}\"",
    "name: \"{{ ['rclone', 'awscli'] if lab_backup_role == 'infra' else ['rclone', 'sqlite3'] }}\"",
    "path: /etc/lab/backup/rclone.conf",
    "not rclone_conf.stat.exists",
    'mode: "0600"',
    "src: lab-backup",
    "dest: /usr/local/sbin/lab-backup",
    "src: lab-backup.service.j2",
    "dest: /etc/systemd/system/lab-backup.service",
    "src: lab-backup.timer",
    "dest: /etc/systemd/system/lab-backup.timer",
    "name: lab-backup.timer",
    "daemon_reload: true",
    "enabled: true",
    "state: started",
    "when: lab_backup_role == 'infra'",
    "src: lifecycle.json.j2",
    "dest: /etc/lab/backup/lifecycle.json",
    "put-bucket-lifecycle-configuration",
    "--region",
    '"auto"',
    "file:///etc/lab/backup/lifecycle.json",
    "no_log: true",
    "{{ lab_r2_bucket | to_json }}",
):
    if tasks and needle not in tasks:
        errors.append(f"tasks/main.yml missing {needle!r}")

if tasks and "src: rclone.conf" in tasks:
    errors.append("tasks/main.yml copies a filled rclone.conf from the role")

if tasks and "name: lab-backup.service" in tasks:
    errors.append("tasks/main.yml enables lab-backup.service")

if tasks:
    conf_at = tasks.find("path: /etc/lab/backup/rclone.conf")
    lifecycle_at = tasks.find("put-bucket-lifecycle-configuration")
    timer_at = tasks.find("name: lab-backup.timer")
    if conf_at < 0 or lifecycle_at < 0 or conf_at > lifecycle_at:
        errors.append("tasks/main.yml applies lifecycle before the guest rclone.conf check")
    if timer_at < 0 or lifecycle_at < 0 or timer_at > lifecycle_at:
        errors.append("tasks/main.yml applies lifecycle from the timer unit")

if infra:
    runner_at = infra.find("\n    - runner\n")
    backup_at = infra.find("\n    - backup\n")
    if backup_at < 0:
        errors.append("infra.yml does not apply the backup role")
    elif runner_at < 0 or runner_at > backup_at:
        errors.append("infra.yml applies backup before runner")

if apps:
    k3s_at = apps.find("\n    - k3s\n")
    backup_at = apps.find("\n    - backup\n")
    if backup_at < 0:
        errors.append("apps.yml does not apply the backup role")
    elif k3s_at < 0 or k3s_at > backup_at:
        errors.append("apps.yml applies backup before k3s")

if errors:
    print("\n".join(errors), file=sys.stderr)
    sys.exit(1)
print("backup assets ok")
PY
