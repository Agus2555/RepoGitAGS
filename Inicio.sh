#!/usr/bin/env bash
# ─────────────────────────────────────────────────────────────────────────────
# Inicio.sh: prepara la base combate_api (si hace falta) y levanta la API.
#
# Uso (Linux, desde la carpeta del repo):
#   bash Inicio.sh          → pregunta usuario y contraseña de MySQL y arranca
#   bash Inicio.sh --sql    → además vuelve a cargar la base desde cero
#
# En el labo del colegio el usuario solo tiene todos los permisos (incluido
# UPDATE) en las bases que empiezan con 5to_. Ahí, cuando pregunta el nombre
# de la base, escribí: 5to_combate_api
#
# Qué hace:
#   1. Prueba el usuario y la contraseña de MySQL antes de seguir.
#   2. Si la base no existe (por ejemplo, en un clon nuevo), corre
#      sql/01_estructura.sql, sql/02_usuarios.sql y sql/03_datos_muestra.sql
#      (con el nombre de base elegido en lugar de combate_api).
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
BASE_POR_DEFECTO="combate_api"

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

# Corre un script .sql cambiando combate_api por el nombre de base elegido.
correr_sql() {
    local usuario="$1" clave="$2" archivo="$3"
    sed "s/combate_api/\`${BASE}\`/g" "$archivo" | mysql_como "$usuario" "$clave"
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

read -rp "Nombre de la base [${BASE_POR_DEFECTO}] (en el labo: 5to_combate_api): " BASE
BASE="${BASE:-$BASE_POR_DEFECTO}"

# ── 2. Base de datos ────────────────────────────────────────────────────────
CARGAR_SQL="n"
if [[ "${1:-}" == "--sql" ]]; then
    CARGAR_SQL="s"
elif ! mysql_como "$USUARIO" "$CLAVE" "$BASE" -e "SELECT 1 FROM personajes LIMIT 1" >/dev/null 2>&1; then
    echo "• La base ${BASE} no existe: la creo ahora."
    CARGAR_SQL="s"
fi

if [[ "$CARGAR_SQL" == "s" ]]; then
    correr_sql "$USUARIO" "$CLAVE" sql/01_estructura.sql
    echo "✓ Estructura creada (sql/01_estructura.sql)"
    if correr_sql "$USUARIO" "$CLAVE" sql/02_usuarios.sql 2>/dev/null; then
        echo "✓ Usuarios invitado y administrador listos (sql/02_usuarios.sql)"
    else
        echo "• ${USUARIO} no puede crear usuarios: se saltea sql/02_usuarios.sql"
    fi
    correr_sql "$USUARIO" "$CLAVE" sql/03_datos_muestra.sql
    echo "✓ Datos de muestra cargados (sql/03_datos_muestra.sql)"
fi

# ── 3. Conexiones de la API ─────────────────────────────────────────────────
CLAVE_INVITADO="$(clave_del_script invitado)"
CLAVE_ADMINISTRADOR="$(clave_del_script administrador)"

if mysql_como invitado "$CLAVE_INVITADO" "$BASE" -e "SELECT 1" >/dev/null 2>&1 &&
   mysql_como administrador "$CLAVE_ADMINISTRADOR" "$BASE" -e "SELECT 1" >/dev/null 2>&1; then
    export ConnectionStrings__Invitado="Server=localhost;Database=${BASE};Uid=invitado;Pwd=${CLAVE_INVITADO};"
    export ConnectionStrings__Administrador="Server=localhost;Database=${BASE};Uid=administrador;Pwd=${CLAVE_ADMINISTRADOR};"
    echo "✓ GET con invitado (solo lectura) y POST/PUT/DELETE con administrador"
else
    export ConnectionStrings__Invitado="Server=localhost;Database=${BASE};Uid=${USUARIO};Pwd=${CLAVE};"
    export ConnectionStrings__Administrador="Server=localhost;Database=${BASE};Uid=${USUARIO};Pwd=${CLAVE};"
    echo "• No están invitado/administrador: la API lee y escribe con ${USUARIO}"
fi

# ── 4. API ──────────────────────────────────────────────────────────────────
echo
echo "→ Base: ${BASE}"
echo "→ Swagger: http://localhost:5080/swagger   (Ctrl+C para frenar la API)"
echo
exec dotnet run --project src/API
