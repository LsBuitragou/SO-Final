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
opcion_top_archivos() {
    titulo "3. Diez archivos más grandes de un filesystem"

    local -a puntos
    mapfile -t puntos < <(LC_ALL=C df -P -T 2>/dev/null | awk -v re="$FS_VIRTUALES" '
        NR > 1 && $2 !~ re {
            mp = $7
            for (i = 8; i <= NF; i++) mp = mp " " $i
            print mp
        }')

    if (( ${#puntos[@]} == 0 )); then
        msg_error "No se encontraron filesystems montados."
        return
    fi

    echo "Filesystems disponibles:"
    local i
    for i in "${!puntos[@]}"; do
        printf '  %2d) %s\n' $((i + 1)) "${puntos[i]}"
    done
    echo

    local sel objetivo
    read -rep "Elija un número o escriba la ruta de un punto de montaje: " sel
    sel=$(limpiar_ruta "$sel")
    if [[ $sel =~ ^[0-9]+$ ]] && (( sel >= 1 && sel <= ${#puntos[@]} )); then
        objetivo=${puntos[sel - 1]}
    elif [[ -n $sel && -d $sel ]]; then
        objetivo=$sel
    else
        msg_error "Selección inválida: '$sel'."
        return
    fi

    # Ruta absoluta para que los resultados muestren la trayectoria completa.
    objetivo=$(cd -- "$objetivo" && pwd -P) || { msg_error "No se puede acceder a '$sel'."; return; }

    if command -v mountpoint >/dev/null 2>&1 && ! mountpoint -q -- "$objetivo"; then
        msg_aviso "'$objetivo' no es un punto de montaje: se buscará desde esa carpeta sin salir de su filesystem."
    fi
    (( EUID != 0 )) && msg_aviso "Sin root se omitirán los directorios sin permiso de lectura."

    echo
    echo "Buscando en '$objetivo'... (puede tardar varios minutos en discos grandes)"
    echo

    # find -xdev: no cruza a otros filesystems montados dentro del elegido.
    # Se ordena por tamaño (descendente) y AWK toma y formatea los 10 primeros.
    find "$objetivo" -xdev -type f -printf '%s\t%p\n' 2>/dev/null |
    sort -t $'\t' -k1,1nr |
    awk -F'\t' "$AWK_LEGIBLE"'
        BEGIN { printf "%3s  %18s %12s  %s\n", "#", "TAMAÑO (B)", "LEGIBLE", "RUTA COMPLETA" }
        NR <= 10 {
            ruta = substr($0, index($0, "\t") + 1)
            printf "%3d  %18.0f %12s  %s\n", NR, $1, legible($1), ruta
        }
        NR == 10 { exit }
        END { if (NR == 0) print "No se encontraron archivos (o no hay permisos de lectura)." }'
}

#------------------------------------------------------------------------------
# Opción 4: memoria libre y swap en uso
#------------------------------------------------------------------------------
opcion_memoria() {
    titulo "4. Memoria libre y swap en uso"

    # /proc/meminfo entrega los valores en kB; AWK los convierte a bytes (x1024)
    # y calcula los porcentajes en un solo recorrido del archivo.
    awk "$AWK_LEGIBLE"'
        /^MemTotal:/     { mt = $2 * 1024 }
        /^MemFree:/      { mf = $2 * 1024 }
        /^MemAvailable:/ { ma = $2 * 1024 }
        /^SwapTotal:/    { st = $2 * 1024 }
        /^SwapFree:/     { sf = $2 * 1024 }
        END {
            fmt = "  %-28s %18.0f bytes  %12s  %7.2f%%\n"
            print "MEMORIA RAM"
            printf "  %-28s %18.0f bytes  %12s\n", "Total:", mt, legible(mt)
            printf fmt, "Libre (MemFree):", mf, legible(mf), mf * 100 / mt
            printf fmt, "Disponible (MemAvailable):", ma, legible(ma), ma * 100 / mt
            print ""
            print "SWAP"
            if (st == 0) {
                print "  No hay espacio de swap configurado en el sistema."
                exit
            }
            su = st - sf
            printf "  %-28s %18.0f bytes  %12s\n", "Total:", st, legible(st)
            printf fmt, "En uso:", su, legible(su), su * 100 / st
            printf fmt, "Libre:", sf, legible(sf), sf * 100 / st
        }' /proc/meminfo

    echo
    echo "Nota: MemFree es memoria sin ningún uso; MemAvailable estima la memoria"
    echo "utilizable sin recurrir a swap (incluye caché que el kernel puede liberar)."
}

#------------------------------------------------------------------------------
# Opción 5: copia de seguridad a memoria USB con catálogo
#------------------------------------------------------------------------------

# Imprime, uno por línea, los puntos de montaje de memorias USB conectadas.
# lsblk -P da pares CLAVE="valor": $2 nombre, $4 disco padre, $6 bus, $8 montaje.
# Un dispositivo es USB si su bus es "usb" o si su disco padre lo es.
detectar_usb() {
    lsblk -P -o NAME,PKNAME,TRAN,MOUNTPOINT 2>/dev/null | awk -F'"' '
        $6 == "usb" { usb[$2] = 1 }
        ($6 == "usb" || ($4 in usb)) && substr($8, 1, 1) == "/" { print $8 }'
}

opcion_backup() {
    titulo "5. Copia de seguridad a memoria USB"

    # 1) Directorio de origen
    local origen
    read -rep "Directorio a respaldar (TAB autocompleta): " origen
    origen=$(limpiar_ruta "$origen")
    if [[ -z $origen || ! -d $origen ]]; then
        msg_error "El directorio '$origen' no existe."
        return
    fi
    if [[ ! -r $origen || ! -x $origen ]]; then
        msg_error "No hay permisos de lectura sobre '$origen'."
        return
    fi
    origen=$(cd -- "$origen" && pwd -P)

    # 2) Memoria USB de destino
    local -a usbs=()
    local m destino_base sel
    while IFS= read -r m; do
        usbs+=("$(printf '%b' "$m")")      # decodifica escapes como \x20
    done < <(detectar_usb)

    if (( ${#usbs[@]} == 0 )); then
        msg_aviso "No se detectó ninguna memoria USB montada."
        read -rep "Escriba el punto de montaje de la USB (Enter para cancelar): " destino_base
        destino_base=$(limpiar_ruta "$destino_base")
        if [[ -z $destino_base ]]; then
            echo "Operación cancelada."
            return
        fi
    else
        echo
        echo "Memorias USB detectadas:"
        local i
        for i in "${!usbs[@]}"; do
            printf '  %2d) %s\n' $((i + 1)) "${usbs[i]}"
        done
        echo
        read -rp "Elija la USB de destino [1-${#usbs[@]}]: " sel
        if [[ $sel =~ ^[0-9]+$ ]] && (( sel >= 1 && sel <= ${#usbs[@]} )); then
            destino_base=${usbs[sel - 1]}
        else
            msg_error "Selección inválida: '$sel'."
            return
        fi
    fi

    if [[ ! -d $destino_base || ! -w $destino_base ]]; then
        msg_error "'$destino_base' no existe o no tiene permisos de escritura."
        return
    fi
    destino_base=$(cd -- "$destino_base" && pwd -P)

    if [[ $destino_base == "$origen" || $destino_base == "$origen"/* ]]; then
        msg_error "La USB está dentro del directorio a respaldar; la copia sería recursiva."
        return
    fi

    # 3) Verificación de espacio disponible
    local requerido libre
    requerido=$(du -sb -- "$origen" 2>/dev/null | awk '{ print $1 }')
    libre=$(LC_ALL=C df -B1 -P -- "$destino_base" | awk 'NR == 2 { print $4 }')
    awk -v r="$requerido" -v l="$libre" "$AWK_LEGIBLE"'
        BEGIN {
            printf "\nTamaño a copiar: %.0f bytes (%s)\n", r, legible(r)
            printf "Libre en la USB: %.0f bytes (%s)\n\n", l, legible(l)
        }'
    if (( requerido > libre )); then
        msg_error "Espacio insuficiente en la USB."
        return
    fi

    # 4) Copia de los archivos
    local nombre destino catalogo
    nombre=$(basename -- "$origen")
    [[ $nombre == / ]] && nombre=raiz
    destino="$destino_base/backup_${nombre}_$(date +%Y%m%d_%H%M%S)"
    catalogo="$destino/catalogo.csv"

    if ! mkdir -p -- "$destino"; then
        msg_error "No se pudo crear '$destino'."
        return
    fi

    echo "Copiando archivos a '$destino'..."
    # --preserve=timestamps conserva la fecha de modificación (coherente con el
    # catálogo) y funciona en USB con FAT32/exFAT, que no admiten dueños ni permisos.
    if cp -r --preserve=timestamps -- "$origen" "$destino/"; then
        msg_ok "Archivos copiados."
    else
        msg_aviso "Algunos archivos no se copiaron (permisos, enlaces simbólicos o límite de 4 GB por archivo en FAT32)."
    fi

    # 5) Catálogo: nombre (ruta relativa al origen) y fecha de última modificación.
    # find entrega "fecha<TAB>ruta"; AWK quita la fracción de segundos, escapa
    # comillas y arma el CSV con separador ';'.
    find "$origen" -type f -printf '%TY-%Tm-%Td %TT\t%P\n' 2>/dev/null |
    sort -t $'\t' -k2 |
    awk -F'\t' '
        BEGIN { print "Archivo;Ultima_modificacion" }
        {
            fecha = $1
            sub(/\.[0-9]+$/, "", fecha)
            ruta = substr($0, index($0, "\t") + 1)
            gsub(/"/, "\"\"", ruta)
            printf "\"%s\";%s\n", ruta, fecha
        }' > "$catalogo"

    sync    # asegura que los datos queden escritos en la USB antes de retirarla

    local total
    total=$(awk 'END { print NR - 1 }' "$catalogo")
    msg_ok "Catálogo generado con $total archivos: $catalogo"
    echo
    echo "Primeras líneas del catálogo:"
    awk 'NR <= 6 { print "  " $0 }' "$catalogo"
}

#------------------------------------------------------------------------------
# Menú principal
#------------------------------------------------------------------------------
mostrar_menu() {
    clear 2>/dev/null || true
    printf '%s' "$C_TIT"
    echo "=============================================================="
    echo "        HERRAMIENTA DE ADMINISTRACIÓN - DATA CENTER (Linux)"
    echo "=============================================================="
    printf '%s' "$C_RST"
    echo " Equipo: $(hostname) | Usuario: $(whoami) | $(date '+%Y-%m-%d %H:%M')"
    if (( EUID != 0 )); then
        msg_aviso "Sin privilegios de root: algunos resultados pueden ser incompletos."
    fi
    echo
    echo "  1) Usuarios del sistema y último ingreso"
    echo "  2) Filesystems y discos conectados"
    echo "  3) Diez archivos más grandes de un filesystem"
    echo "  4) Memoria libre y swap en uso"
    echo "  5) Copia de seguridad a memoria USB"
    echo "  0) Salir"
    echo
}

main() {
    verificar_sistema
    trap 'echo; msg_aviso "Interrumpido por el usuario."; exit 130' INT

    local opcion
    while true; do
        mostrar_menu
        read -rp "Seleccione una opción [0-5]: " opcion || { echo; exit 0; }
        case $opcion in
            1) opcion_usuarios ;;
            2) opcion_discos ;;
            3) opcion_top_archivos ;;
            4) opcion_memoria ;;
            5) opcion_backup ;;
            0) echo "Hasta luego."; exit 0 ;;
            *) msg_error "Opción inválida: '$opcion'. Ingrese un número entre 0 y 5." ;;
        esac
        pausar
    done
}

main "$@"
