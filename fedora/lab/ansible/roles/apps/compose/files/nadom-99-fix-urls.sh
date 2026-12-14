#!/bin/bash
# Выполняется после импорта дампа (только при первом старте пустой БД).
# Заменяет старый домен в настройках магазина на SITE_URL.
set -e

PREFIX="${DB_PREFIX:-m_}"
OLD_URL="${OLD_SITE_URL:-https://housemaster.od.ua/}"
NEW_URL="${SITE_URL:-http://localhost/}"

# Дампа нет — нечего исправлять
HAS_TABLE=$(mariadb -N -B -uroot -p"${MYSQL_ROOT_PASSWORD}" "${MYSQL_DATABASE}" \
  -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${MYSQL_DATABASE}' AND table_name='${PREFIX}setting'")
if [ "$HAS_TABLE" = "0" ]; then
  echo "[fix-urls] таблица ${PREFIX}setting не найдена, пропускаю"
  exit 0
fi

SECURE=0
case "$NEW_URL" in https://*) SECURE=1 ;; esac

echo "[fix-urls] ${OLD_URL} -> ${NEW_URL} (config_secure=${SECURE})"
mariadb -uroot -p"${MYSQL_ROOT_PASSWORD}" "${MYSQL_DATABASE}" <<SQL
UPDATE \`${PREFIX}setting\`
   SET \`value\` = REPLACE(\`value\`, '${OLD_URL}', '${NEW_URL}')
 WHERE \`key\` IN ('config_url', 'config_ssl');
UPDATE \`${PREFIX}setting\` SET \`value\` = '${SECURE}' WHERE \`key\` = 'config_secure';
SQL
