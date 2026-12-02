# Herramientas de administración para Data Center

**Universidad Icesi** · Facultad de Ingeniería, Diseño y Ciencias Aplicadas
**Curso:** Sistemas Operacionales · **Proyecto final**

**Integrantes:**

| Nombre | Código |
|---|---|
| Jose David Loaiza | A00404821 |
| Laura Sofía Buitrago| _Código_ |
| Juan Pablo Bello | _Código_ |

---

## Tabla de contenido

1. [Descripción](#descripción)
2. [Estructura del proyecto](#estructura-del-proyecto)
3. [Requisitos](#requisitos)
4. [Ejecución](#ejecución)
5. [Funcionalidades](#funcionalidades)
6. [Decisiones técnicas](#decisiones-técnicas)
7. [Validaciones y manejo de errores](#validaciones-y-manejo-de-errores)
8. [Pruebas](#pruebas)
9. [Limitaciones conocidas](#limitaciones-conocidas)

---

## Descripción

El proyecto consiste en dos herramientas de línea de comandos que facilitan las labores del administrador de un data center:

| Herramienta | Sistema | Lenguaje | Archivo |
|---|---|---|---|
| Herramienta Linux | Linux (Ubuntu, Debian, Fedora…) | Bash + AWK | [`bash/admin_tool.sh`](bash/admin_tool.sh) |
| Herramienta Windows | Windows 10 / 11 / Server | PowerShell 5.1 o superior | [`powershell/admin_tool.ps1`](powershell/admin_tool.ps1) |

Ambas despliegan el mismo menú interactivo:

```
==============================================================
        HERRAMIENTA DE ADMINISTRACIÓN - DATA CENTER
==============================================================
 Equipo: servidor01 | Usuario: admin | 2026-12-03 09:00

  1) Usuarios del sistema y último ingreso
  2) Filesystems y discos conectados
  3) Diez archivos más grandes de un filesystem
  4) Memoria libre y swap en uso
  5) Copia de seguridad a memoria USB
  0) Salir

Seleccione una opción [0-5]:
```

Después de cada opción se muestra el resultado y se espera a que el usuario presione Enter para volver al menú.

---

## Estructura del proyecto

```
ProyectoFinal/
├── README.md                  # Esta documentación
├── bash/
│   └── admin_tool.sh          # Herramienta para Linux (Bash + AWK)
├── powershell/
│   └── admin_tool.ps1         # Herramienta para Windows (PowerShell)
└── docs/
    └── capturas/              # Capturas de pantalla de cada opción
```

---

## Requisitos

### Linux (`admin_tool.sh`)

- Bash 4 o superior.
- Comandos estándar: `awk` (gawk o mawk), `df`, `find`, `sort`, `du`, `cp`, `lsblk`. Vienen instalados en cualquier distribución moderna; el script verifica que existan al iniciar.
- Para el último ingreso: `lastlog` o `last` (se usa el que esté disponible).
- **Recomendado:** ejecutar con `sudo` para que las opciones 1, 3 y 5 tengan acceso a todos los archivos.

### Windows (`admin_tool.ps1`)

- Windows PowerShell 5.1 (incluido en Windows 10/11) o PowerShell 7.
- `robocopy` (incluido en Windows).
- **Recomendado:** abrir la consola **como Administrador** para que las opciones 1, 3 y 5 tengan acceso completo.

---

## Ejecución

### Linux

```bash
cd bash
chmod +x admin_tool.sh
sudo ./admin_tool.sh
```

### Windows

Abrir PowerShell **como Administrador** y ejecutar:

```powershell
cd powershell
powershell -ExecutionPolicy Bypass -File .\admin_tool.ps1
```

> `-ExecutionPolicy Bypass` permite ejecutar el script sin cambiar la política de ejecución del sistema de forma permanente.

---

## Funcionalidades

### 1. Usuarios del sistema y último ingreso

Lista los usuarios creados en el sistema y la fecha y hora de su último ingreso (login), en formato `AAAA-MM-DD HH:MM:SS`. Si un usuario nunca ha iniciado sesión se muestra **"Nunca ha ingresado"**.

| | Linux | Windows |
|---|---|---|
| **Usuarios** | `/etc/passwd`, filtrado con AWK: `root` (UID 0) y los usuarios con UID ≥ `UID_MIN` (leído de `/etc/login.defs`, normalmente 1000), excluyendo `nobody` (65534). | `Get-LocalUser` (usuarios locales). Si el módulo no está disponible, se usa `Win32_UserAccount`. |
| **Último ingreso** | `lastlog -u <usuario>`; si no hay registro, `last -F <usuario>`. AWK localiza la fecha dentro de la línea y la reordena. | La fecha más reciente entre `LastLogon` de la cuenta y la hora de carga del perfil al iniciar sesión (registro `ProfileList`). |

**¿Por qué UID ≥ 1000 en Linux?** Los UID menores corresponden a cuentas de sistema creadas por servicios (`daemon`, `www-data`, `sshd`…), que no son "usuarios creados" por el administrador.

**¿Por qué dos fuentes en Windows?** En las cuentas vinculadas a una cuenta Microsoft, Windows no actualiza `LastLogon` y queda vacío aunque el usuario inicie sesión a diario. La hora de carga del perfil sí se actualiza en cada inicio de sesión.

Ejemplo (Linux):

```
USUARIO                  UID   ÚLTIMO INGRESO
-------                  ---   --------------
root                       0   2026-11-30 08:14:02
admin                   1000   2026-12-02 17:45:10
operador                1001   Nunca ha ingresado

Total: 3 usuarios (root y UID >= 1000), 1 sin ingresos registrados.
```

### 2. Filesystems y discos conectados

Muestra, para cada disco o filesystem, su **tamaño total y espacio libre en bytes**. Además incluye el porcentaje libre, un valor legible (GB, MB) y una tabla con los discos físicos.

| | Linux | Windows |
|---|---|---|
| **Filesystems** | `df -B1 -P -T` (valores en bytes). AWK descarta los filesystems virtuales (`tmpfs`, `devtmpfs`, `squashfs`, `overlay`…), calcula el % libre y los totales. | `Win32_LogicalDisk` (campos `Size` y `FreeSpace`, ya en bytes), con su tipo: Local, Extraíble, Red, CD/DVD. |
| **Discos físicos** | `lsblk -b -d -P` procesado con AWK. | `Win32_DiskDrive`. |

Ejemplo (Linux):

```
DISPOSITIVO              TIPO              TOTAL (B)          LIBRE (B)  %LIBRE  MONTADO EN
/dev/sda2                ext4           105089261568        59600000000   56.7%  /
/dev/sdb1                vfat            31000000000        30000000000   96.8%  /media/admin/MI USB

2 filesystems. Total: 136089261568 bytes (126.74 GB) | Libre: 89600000000 bytes (83.45 GB)
```

### 3. Diez archivos más grandes de un filesystem

El usuario elige un filesystem o unidad de la lista (por número) o escribe una ruta. Se muestran los 10 archivos más grandes con su tamaño en bytes y su **trayectoria completa**.

| | Linux | Windows |
|---|---|---|
| **Búsqueda** | `find <punto> -xdev -type f -printf '%s\t%p\n'` → `sort -nr` → AWK toma los 10 primeros, los numera y les da formato. | Recorrido propio de directorios con .NET (`DirectoryInfo`), conservando solo los 10 mayores. |
| **No cruzar a otros discos** | `-xdev` evita entrar en otros filesystems montados dentro del elegido. | No se entra en *junctions*, enlaces simbólicos ni volúmenes montados en carpetas. |

**¿Por qué un recorrido propio en Windows?** `Get-ChildItem -Recurse | Sort-Object` guarda en memoria **todos** los archivos del disco (pueden ser millones) antes de ordenarlos. El recorrido propio guarda solo los 10 mayores vistos hasta el momento. En las pruebas revisó un disco de 2,6 millones de archivos en unos 2 minutos.

Ejemplo (Windows):

```
 # Tamaño (bytes) Legible  Ruta completa
 - -------------- -------  -------------
 1    25072500736 23.35 GB C:\VMs\servidor\disco.vhdx
 2     8321499136 7.75 GB  C:\pagefile.sys
 3     6781059072 6.32 GB  C:\hiberfil.sys
 ...

2663151 archivos revisados en 123.0 s.
```

### 4. Memoria libre y swap en uso

Muestra la memoria libre y el espacio de swap en uso, **en bytes y en porcentaje**.

| | Linux | Windows |
|---|---|---|
| **Fuente** | `/proc/meminfo`, procesado en una sola pasada de AWK. Los valores vienen en kB y se multiplican por 1024. | Memoria: `Win32_OperatingSystem` (en KB). Swap: `Win32_PageFileUsage` (en MB). |
| **Swap** | Partición o archivo de swap: en uso = `SwapTotal − SwapFree`. | Archivo de paginación `pagefile.sys`: en uso = `CurrentUsage`. |

**MemFree vs. MemAvailable (Linux):** `MemFree` es memoria sin ningún uso. `MemAvailable` estima cuánta memoria pueden usar las aplicaciones sin recurrir al swap, porque incluye la caché que el kernel puede liberar. La herramienta muestra ambas.

Si el sistema no tiene swap configurado, se informa en lugar de dividir por cero.

Ejemplo (Linux):

```
MEMORIA RAM
  Total:                               8192000000 bytes       7.63 GB
  Libre (MemFree):                     2048000000 bytes       1.91 GB    25.00%
  Disponible (MemAvailable):           5120000000 bytes       4.77 GB    62.50%

SWAP
  Total:                               2147479552 bytes       2.00 GB
  En uso:                               536869888 bytes     512.00 MB    25.00%
  Libre:                               1610609664 bytes       1.50 GB    75.00%
```

### 5. Copia de seguridad a memoria USB

Copia un directorio indicado por el usuario a una memoria USB y guarda junto a la copia un **catálogo** con el nombre de cada archivo y su fecha de última modificación.

**Flujo:**

1. El usuario escribe el directorio a respaldar.
2. Se detectan las memorias USB conectadas y el usuario elige una. Si no se detecta ninguna, puede escribir la ruta de destino manualmente.
3. Se verifica que haya espacio suficiente en la USB.
4. Se copian los archivos a `<USB>/backup_<directorio>_<AAAAMMDD_HHMMSS>/`.
5. Se genera `catalogo.csv` en la misma carpeta.

| | Linux | Windows |
|---|---|---|
| **Detección de USB** | `lsblk -P -o NAME,PKNAME,TRAN,MOUNTPOINT` + AWK: particiones montadas cuyo disco tiene bus `usb`. | Unidades extraíbles (`DriveType = 2`) y unidades de discos con bus USB (`Win32_DiskDrive` → partición → unidad lógica). |
| **Copia** | `cp -r --preserve=timestamps` | `robocopy /E /COPY:DAT /DCOPY:T /XJ` |
| **Catálogo** | `find -printf` + AWK | `Export-Csv` |

**Formato del catálogo** (`catalogo.csv`, separado por `;`, abre directamente en Excel):

```
"Archivo";"Ultima_modificacion"
"informe.docx";"2026-11-20 14:32:10"
"fotos/servidor.png";"2026-11-18 09:05:44"
```

La columna `Archivo` contiene la ruta relativa al directorio respaldado, de modo que coincide con la estructura de la copia.

**Estructura resultante en la USB:**

```
MI USB/
└── backup_documentos_20261203_091500/
    ├── catalogo.csv
    └── documentos/
        ├── informe.docx
        └── fotos/
            └── servidor.png
```

---

## Decisiones técnicas

### Uso de AWK en la herramienta Linux

Los comandos del sistema (`df`, `find`, `lsblk`, `lastlog`) solo entregan los datos crudos. AWK se encarga de **filtrar, calcular y dar formato**:

| Recurso de AWK | Dónde se usa |
|---|---|
| `-F` (separador de campos) | `-F:` para `/etc/passwd`, `-F'\t'` para la salida de `find`, `-F'"'` para los pares `CLAVE="valor"` de `lsblk -P`. |
| Patrones (`$3 >= min`, `/^MemFree:/`) | Filtrar usuarios por UID y extraer valores de `/proc/meminfo`. |
| `-v` (variables externas) | Pasar `UID_MIN`, la expresión de filesystems virtuales y el nombre del usuario. |
| Bloques `BEGIN` / `END` | Encabezados de tablas, totales y cálculo de porcentajes. |
| `NR`, `NF` | Numerar resultados, saltar encabezados y reconstruir rutas con espacios. |
| Arreglos asociativos | Tabla de meses (`Nov` → `11`) y conjunto de discos USB. |
| Funciones definidas por el usuario | `legible()`: convierte bytes a KB/MB/GB; se comparte entre opciones. |
| `printf`, `sub`, `gsub` | Tablas alineadas, quitar fracciones de segundo y escapar comillas en el CSV. |

### Compatibilidad con mawk

Ubuntu y Debian traen **mawk** por defecto, no gawk. Para que el script funcione sin instalar nada:

- No se usa `strftime` (exclusivo de gawk). Las fechas se formatean con `find -printf '%TY-%Tm-%Td %TT'`.
- Los bytes se imprimen con `%.0f` en lugar de `%d`, porque algunas versiones de mawk desbordan `%d` con valores mayores a 2³¹ (≈ 2 GB).
- Se fija `LC_NUMERIC=C` para que el separador decimal sea siempre el punto.

### Copia de seguridad compatible con FAT32 / exFAT

Las memorias USB suelen usar FAT32 o exFAT, que no admiten dueños ni permisos de Linux. Por eso:

- En Linux se usa `cp -r --preserve=timestamps` en lugar de `cp -a`, que intentaría conservar dueños y permisos y generaría errores.
- En ambas herramientas se conserva la **fecha de modificación**, para que los archivos copiados coincidan con el catálogo.

### Codificación del script de PowerShell

`admin_tool.ps1` está guardado en **UTF-8 con BOM**. Windows PowerShell 5.1 interpreta los archivos sin BOM con la codificación regional, y las tildes y la ñ se mostrarían mal.

---

## Validaciones y manejo de errores

| Situación | Comportamiento |
|---|---|
| Opción de menú inválida (letras, número fuera de rango, vacía) | Mensaje de error y regreso al menú. |
| Ejecución sin privilegios de root / Administrador | Aviso en el menú; las opciones funcionan con los datos accesibles. |
| Filesystem o unidad inexistente (opción 3) | Mensaje "Selección inválida". |
| Directorio de origen inexistente o sin permisos (opción 5) | Mensaje de error, no se copia nada. |
| Ninguna USB conectada (opción 5) | Aviso y opción de escribir el destino manualmente o cancelar. |
| Espacio insuficiente en la USB | Se muestra el tamaño requerido y el disponible, y se cancela la copia. |
| La USB está dentro del directorio a respaldar | Se cancela para evitar una copia recursiva infinita. |
| Archivos que no se pudieron copiar | Aviso con la causa probable (permisos, enlaces, límite de 4 GB de FAT32). |
| Sistema sin swap | Mensaje informativo en lugar de un error de división por cero. |
| Rutas con espacios o pegadas entre comillas | Se manejan correctamente. |
| Ctrl+C durante una operación (Linux) | Se sale del programa con un mensaje. |

---

## Pruebas

### Entornos

| Herramienta | Entorno |
|---|---|
| `admin_tool.ps1` | Windows 11, Windows PowerShell 5.1 |
| `admin_tool.sh` | _Completar: distribución y versión de la máquina virtual_ |

### Casos probados

| # | Caso | Linux | Windows |
|---|---|:---:|:---:|
| 1 | Listado de usuarios con y sin ingresos registrados | ☐ | ✅ |
| 2 | Listado de discos con totales en bytes | ☐ | ✅ |
| 3 | Top 10 de un disco completo (rutas completas) | ☐ | ✅ |
| 4 | Memoria y swap en bytes y porcentaje | ☐ | ✅ |
| 5 | Backup a USB real con catálogo | ☐ | ☐ |
| 6 | Backup con destino manual | ☐ | ✅ |
| 7 | Rutas con espacios y caracteres especiales | ☐ | ✅ |
| 8 | Opción de menú inválida | ☐ | ✅ |
| 9 | Directorio inexistente | ☐ | ✅ |
| 10 | Destino dentro del origen | ☐ | ✅ |
| 11 | Sin USB conectada | ☐ | ✅ |
| 12 | Ejecución sin privilegios | ☐ | ✅ |

### Capturas

_Agregar en `docs/capturas/` una captura por opción en cada herramienta y enlazarlas aquí, por ejemplo:_

```markdown
![Opción 1 - Linux](docs/capturas/linux_opcion1.png)
```

---

## Limitaciones conocidas

- **Opción 3:** en discos con millones de archivos la búsqueda puede tardar algunos minutos (en las pruebas, unos 2 minutos para 2,6 millones de archivos en Windows).
- **Opción 5 – FAT32:** no admite archivos mayores a 4 GB; esos archivos no se copian y se muestra un aviso.
- **Opción 5 – enlaces simbólicos (Linux):** FAT32/exFAT no los admiten, por lo que no se copian a ese tipo de USB.
- **Opción 1 – Linux:** en distribuciones recientes que reemplazaron `lastlog` por `lastlog2`/`wtmpdb`, el último ingreso se obtiene de `last`.
- **Opción 1 – Windows:** solo se listan usuarios **locales**; los usuarios de dominio (Active Directory) no se incluyen.
