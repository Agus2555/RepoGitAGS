#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# iniciar.sh: prepara la base combate_api (si hace falta) y levanta la API.
#
# Uso (Linux, desde la carpeta del repo):
#   bash iniciar.sh          → pregunta usuario y contraseña de MySQL y arranca
#   bash iniciar.sh --sql    → además vuelve a cargar la base desde cero
#
# Qué hace:
#   1. Prueba el usuario y la contraseña de MySQL antes de seguir.
#   2. Si la base combate_api no existe (por ejemplo, en un clon nuevo), corre
#      sql/01_estructura.sql, sql/02_usuarios.sql y sql/03_datos_muestra.sql.
#   3. Si existen los usuarios invitado y administrador (sql/02_usuarios.sql),
#      la API lee con invitado y escribe con administrador. Si no, usa el
#      mismo usuario para las dos conexiones.
#   4. Carga las variables de entorno y ejecuta: dotnet run --project src/API
#
# Las contraseñas NO se guardan en ningún archivo: se escriben al arrancar.
# ─────────────────────────────────────────────────────────────────────────────
set -euo pipefail
cd "$(dirname "$0")"

USUARIO_POR_DEFECTO="5to_agbd"

# Ejecuta mysql con un usuario y una contraseña sin escribirlos en la línea de
# comandos (usa un archivo temporal que solo puede leer este usuario).
mysql_como() {
    local usuario="$1" clave="$2"; shift 2
    local cnf; cnf="$(mktemp)"; chmod 600 "$cnf"
    printf '[client]\nuser="%s"\npassword="%s"\nhost=localhost\n' "$usuario" "$clave" > "$cnf"
    local estado=0
    mysql --defaults-extra-file="$cnf" "$@" || estado=$?
    rm -f "$cnf"
    return "$estado"
}

# Saca de sql/02_usuarios.sql la contraseña de un usuario (invitado o administrador).
clave_del_script() {
    sed -nE "s/.*'$1'@'localhost' IDENTIFIED BY '([^']+)'.*/\1/p" sql/02_usuarios.sql
}

# ── 1. Usuario de MySQL ─────────────────────────────────────────────────────
read -rp "Usuario de MySQL [${USUARIO_POR_DEFECTO}]: " USUARIO
USUARIO="${USUARIO:-$USUARIO_POR_DEFECTO}"
read -rsp "Contraseña de ${USUARIO}: " CLAVE; echo

if ! mysql_como "$USUARIO" "$CLAVE" -e "SELECT 1" >/dev/null 2>&1; then
    echo "✗ MySQL rechazó a '${USUARIO}': revisá el usuario y la contraseña."
    exit 1
fi
echo "✓ Conectado a MySQL como ${USUARIO}"

# ── 2. Base de datos ────────────────────────────────────────────────────────
CARGAR_SQL="n"
if [[ "${1:-}" == "--sql" ]]; then
    CARGAR_SQL="s"
elif ! mysql_como "$USUARIO" "$CLAVE" combate_api -e "SELECT 1 FROM personajes LIMIT 1" >/dev/null 2>&1; then
    echo "• La base combate_api no existe: la creo ahora."
    CARGAR_SQL="s"
fi

if [[ "$CARGAR_SQL" == "s" ]]; then
    mysql_como "$USUARIO" "$CLAVE" < sql/01_estructura.sql
    echo "✓ Estructura creada (sql/01_estructura.sql)"
    if mysql_como "$USUARIO" "$CLAVE" < sql/02_usuarios.sql 2>/dev/null; then
        echo "✓ Usuarios invitado y administrador listos (sql/02_usuarios.sql)"
    else
        echo "• ${USUARIO} no puede crear usuarios: se saltea sql/02_usuarios.sql"
    fi
    mysql_como "$USUARIO" "$CLAVE" < sql/03_datos_muestra.sql
    echo "✓ Datos de muestra cargados (sql/03_datos_muestra.sql)"
fi

# ── 3. Conexiones de la API ─────────────────────────────────────────────────
CLAVE_INVITADO="$(clave_del_script invitado)"
CLAVE_ADMINISTRADOR="$(clave_del_script administrador)"

if mysql_como invitado "$CLAVE_INVITADO" combate_api -e "SELECT 1" >/dev/null 2>&1 &&
   mysql_como administrador "$CLAVE_ADMINISTRADOR" combate_api -e "SELECT 1" >/dev/null 2>&1; then
    export ConnectionStrings__Invitado="Server=localhost;Database=combate_api;Uid=invitado;Pwd=${CLAVE_INVITADO};"
    export ConnectionStrings__Administrador="Server=localhost;Database=combate_api;Uid=administrador;Pwd=${CLAVE_ADMINISTRADOR};"
    echo "✓ GET con invitado (solo lectura) y POST/PUT/DELETE con administrador"
else
    export ConnectionStrings__Invitado="Server=localhost;Database=combate_api;Uid=${USUARIO};Pwd=${CLAVE};"
    export ConnectionStrings__Administrador="Server=localhost;Database=combate_api;Uid=${USUARIO};Pwd=${CLAVE};"
    echo "• No están invitado/administrador: la API lee y escribe con ${USUARIO}"
fi

# ── 4. API ──────────────────────────────────────────────────────────────────
echo
echo "→ Swagger: http://localhost:5080/swagger   (Ctrl+C para frenar la API)"
echo
exec dotnet run --project src/API
