#!/usr/bin/env bash
#==============================================================================
# admin_tool.sh
# Herramienta de apoyo para el administrador de un data center (Linux).
# Implementada en Bash, usando AWK para filtrar, calcular y formatear datos.
#
# Universidad Icesi - Sistemas Operacionales - Proyecto Final
# Integrantes: <Nombre 1>, <Nombre 2>, <Nombre 3>
#
# Uso:
#   chmod +x admin_tool.sh
#   sudo ./admin_tool.sh        # con root los resultados son completos
#==============================================================================

# Se fuerza el punto como separador decimal en los cálculos de AWK/printf,
# sin importar la configuración regional del equipo.
export LC_NUMERIC=C

#------------------------------------------------------------------------------
# Constantes compartidas
#------------------------------------------------------------------------------

# Tipos de filesystem "virtuales" (no son discos reales), se excluyen de los
# listados. Es una expresión regular que AWK recibe con -v.
readonly FS_VIRTUALES='^(tmpfs|devtmpfs|squashfs|overlay|proc|sysfs|cgroup2?|devpts|efivarfs|securityfs|debugfs|tracefs|fusectl|configfs|pstore|bpf|mqueue|hugetlbfs|autofs|binfmt_misc|ramfs|nsfs)$'

# Función AWK reutilizable: convierte bytes a una unidad legible (KB, MB, GB...).
# Se antepone al programa AWK de cada opción que la necesite.
# Nota: los bytes se imprimen con "%.0f" en lugar de "%d" porque algunas
# versiones de mawk desbordan "%d" con valores mayores a 2^31.
readonly AWK_LEGIBLE='
function legible(b,    u, i) {
    split("B KB MB GB TB PB", u, " ")
    i = 1
    while (b >= 1024 && i < 6) { b /= 1024; i++ }
    return sprintf("%.2f %s", b, u[i])
}
'

# Colores (solo si la salida es una terminal)
if [[ -t 1 ]]; then
    C_TIT=$'\e[1;36m'; C_OK=$'\e[1;32m'; C_ERR=$'\e[1;31m'
    C_AVI=$'\e[1;33m'; C_RST=$'\e[0m'
else
    C_TIT=''; C_OK=''; C_ERR=''; C_AVI=''; C_RST=''
fi

#------------------------------------------------------------------------------
# Utilidades de interfaz
#------------------------------------------------------------------------------
msg_error() { printf '%s[ERROR]%s %s\n' "$C_ERR" "$C_RST" "$1" >&2; }
msg_aviso() { printf '%s[AVISO]%s %s\n' "$C_AVI" "$C_RST" "$1"; }
msg_ok()    { printf '%s[OK]%s %s\n'    "$C_OK"  "$C_RST" "$1"; }
titulo()    { printf '\n%s=== %s ===%s\n\n' "$C_TIT" "$1" "$C_RST"; }
pausar()    { echo; read -rp "Presione Enter para volver al menú..." _ || true; }

# Normaliza una ruta escrita por el usuario: quita espacios al inicio y al
# final, comillas (comunes al pegar rutas) y expande ~ al directorio personal.
limpiar_ruta() {
    local ruta=$1
    ruta=$(printf '%s' "$ruta" | awk '{ gsub(/^[ \t]+|[ \t]+$/, ""); gsub(/^["'\'']|["'\'']$/, ""); print }')
    printf '%s' "${ruta/#\~/$HOME}"
}

# Verifica que el sistema sea Linux y que existan los comandos necesarios.
verificar_sistema() {
    if [[ $(uname -s) != Linux ]]; then
        msg_error "Esta herramienta está diseñada para Linux."
        exit 1
    fi
    local cmd faltantes=()
    for cmd in awk df find sort du cp lsblk; do
        command -v "$cmd" >/dev/null 2>&1 || faltantes+=("$cmd")
    done
    if (( ${#faltantes[@]} > 0 )); then
        msg_error "Faltan comandos requeridos: ${faltantes[*]}"
        exit 1
    fi
}

#------------------------------------------------------------------------------
# Opción 1: usuarios del sistema y su último ingreso
#------------------------------------------------------------------------------

# Devuelve la fecha del último login de un usuario en formato AAAA-MM-DD HH:MM:SS,
# o "Nunca ha ingresado". Usa lastlog y, si no hay registro, recurre a last.
obtener_ultimo_login() {
    local usuario=$1 salida=""

    if command -v lastlog >/dev/null 2>&1; then
        salida=$(LC_ALL=C lastlog -u "$usuario" 2>/dev/null | awk 'NR == 2')
    fi
    if [[ -z $salida || $salida == *"Never logged in"* ]] && command -v last >/dev/null 2>&1; then
        local alterna
        alterna=$(LC_ALL=C last -F -w "$usuario" 2>/dev/null </dev/null |
                  awk -v u="$usuario" '$1 == u { print; exit }')
        [[ -n $alterna ]] && salida=$alterna
    fi

    # AWK localiza el día de la semana dentro de la línea (las columnas Port y
    # From pueden estar vacías) y reordena la fecha. lastlog incluye la zona
    # horaria (-0500) antes del año; last no, por eso se revisa ese campo.
    printf '%s\n' "$salida" | awk '
        BEGIN {
            split("Jan Feb Mar Apr May Jun Jul Aug Sep Oct Nov Dec", m, " ")
            for (i = 1; i <= 12; i++) mes[m[i]] = sprintf("%02d", i)
        }
        /Never logged in/ { print "Nunca ha ingresado"; listo = 1; exit }
        {
            for (i = 1; i <= NF; i++) {
                if ($i ~ /^(Mon|Tue|Wed|Thu|Fri|Sat|Sun)$/ && ($(i + 1) in mes)) {
                    anio = ($(i + 4) ~ /^[+-][0-9][0-9][0-9][0-9]$/) ? $(i + 5) : $(i + 4)
                    printf "%s-%s-%02d %s\n", anio, mes[$(i + 1)], $(i + 2), $(i + 3)
                    listo = 1
                    exit
                }
            }
        }
        END { if (!listo) print "Nunca ha ingresado" }'
}

opcion_usuarios() {
    titulo "1. Usuarios del sistema y último ingreso"

    # UID mínimo de usuarios "creados" (normalmente 1000), tomado de login.defs.
    local uid_min
    uid_min=$(awk '$1 == "UID_MIN" { print $2; exit }' /etc/login.defs 2>/dev/null)
    [[ $uid_min =~ ^[0-9]+$ ]] || uid_min=1000

    # Se listan root (UID 0) y los usuarios con UID >= UID_MIN, excluyendo
    # "nobody" (65534). Luego AWK da formato de tabla al resultado.
    awk -F: -v min="$uid_min" '($3 >= min && $3 < 65534) || $3 == 0 { print $1 "\t" $3 }' /etc/passwd |
    while IFS=$'\t' read -r usuario uid; do
        printf '%s\t%s\t%s\n' "$usuario" "$uid" "$(obtener_ultimo_login "$usuario")"
    done |
    awk -F'\t' -v min="$uid_min" '
        BEGIN {
            printf "%-20s %7s   %s\n", "USUARIO", "UID", "ÚLTIMO INGRESO"
            printf "%-20s %7s   %s\n", "-------", "---", "--------------"
        }
        {
            printf "%-20s %7d   %s\n", $1, $2, $3
            if ($3 ~ /^Nunca/) nunca++
        }
        END {
            printf "\nTotal: %d usuarios (root y UID >= %d), %d sin ingresos registrados.\n", NR, min, nunca
        }'
}

#------------------------------------------------------------------------------
# Opción 2: filesystems y discos conectados
#------------------------------------------------------------------------------
opcion_discos() {
    titulo "2. Filesystems y discos conectados"

    echo "Filesystems montados (valores en bytes):"
    echo
    # df -B1: tamaños en bytes; -P: una línea por filesystem; -T: tipo.
    # Columnas: 1 dispositivo, 2 tipo, 3 total, 4 usado, 5 libre, 6 %uso, 7+ punto de montaje.
    LC_ALL=C df -B1 -P -T 2>/dev/null | awk -v re="$FS_VIRTUALES" "$AWK_LEGIBLE"'
        BEGIN {
            printf "%-24s %-8s %18s %18s %7s  %s\n", "DISPOSITIVO", "TIPO", "TOTAL (B)", "LIBRE (B)", "%LIBRE", "MONTADO EN"
        }
        NR > 1 && $2 !~ re {
            mp = $7
            for (i = 8; i <= NF; i++) mp = mp " " $i     # rutas con espacios
            pct = ($3 > 0) ? $5 * 100 / $3 : 0
            printf "%-24s %-8s %18.0f %18.0f %6.1f%%  %s\n", $1, $2, $3, $5, pct, mp
            total += $3; libre += $5; n++
        }
        END {
            printf "\n%d filesystems. Total: %.0f bytes (%s) | Libre: %.0f bytes (%s)\n", n, total, legible(total), libre, legible(libre)
        }'

    echo
    echo "Discos físicos detectados:"
    echo
    # lsblk -P imprime pares CLAVE="valor"; con -F'"' los valores quedan en
    # los campos pares: $2 nombre, $4 tamaño, $6 tipo, $8 bus, $10 modelo.
    lsblk -b -d -n -P -o NAME,SIZE,TYPE,TRAN,MODEL 2>/dev/null | awk -F'"' "$AWK_LEGIBLE"'
        BEGIN { printf "%-10s %18s %12s  %-6s %s\n", "DISCO", "TOTAL (B)", "LEGIBLE", "BUS", "MODELO" }
        $6 == "disk" {
            printf "%-10s %18.0f %12s  %-6s %s\n", "/dev/" $2, $4, legible($4), ($8 == "" ? "-" : $8), ($10 == "" ? "-" : $10)
        }'
}

#------------------------------------------------------------------------------
# Opción 3: diez archivos más grandes de un filesystem
#------------------------------------------------------------------------------