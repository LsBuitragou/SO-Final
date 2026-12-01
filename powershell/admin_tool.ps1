#Requires -Version 5.1
<#
.SYNOPSIS
    Herramienta de apoyo para el administrador de un data center (Windows).

.DESCRIPTION
    Menú con cinco opciones: usuarios y último ingreso, discos, diez archivos
    más grandes de una unidad, memoria libre y swap (pagefile), y copia de
    seguridad de un directorio a una memoria USB con catálogo.

.NOTES
    Universidad Icesi - Sistemas Operacionales - Proyecto Final
    Integrantes: <Nombre 1>, <Nombre 2>, <Nombre 3>

    Uso (en una consola de PowerShell abierta como Administrador):
        powershell -ExecutionPolicy Bypass -File .\admin_tool.ps1
#>

# Cualquier error no controlado detiene la opción actual y se informa en el menú.
$ErrorActionPreference = 'Stop'

# Cultura invariante: punto decimal en los números, sin importar la región.
$script:Inv = [System.Globalization.CultureInfo]::InvariantCulture

#------------------------------------------------------------------------------
# Utilidades de interfaz
#------------------------------------------------------------------------------
function Write-Titulo   { param([string]$Texto) Write-Host ""; Write-Host "=== $Texto ===" -ForegroundColor Cyan; Write-Host "" }
function Write-MsgError { param([string]$Texto) Write-Host "[ERROR] $Texto" -ForegroundColor Red }
function Write-MsgAviso { param([string]$Texto) Write-Host "[AVISO] $Texto" -ForegroundColor Yellow }

function Wait-Enter     { Write-Host ""; [void](Read-Host "Presione Enter para volver al menú") }

# Convierte bytes a una unidad legible (KB, MB, GB...).
function Format-Legible {
    param([double]$Bytes)
    $unidades = 'B', 'KB', 'MB', 'GB', 'TB', 'PB'
    $i = 0
    while ($Bytes -ge 1024 -and $i -lt $unidades.Count - 1) { $Bytes /= 1024; $i++ }
    [string]::Format($script:Inv, '{0:0.00} {1}', $Bytes, $unidades[$i])
}

# Formatea un porcentaje con dos decimales.
function Format-Porcentaje {
    param([double]$Parte, [double]$Total)
    if ($Total -le 0) { return 'N/A' }
    [string]::Format($script:Inv, '{0:0.00} %', $Parte * 100 / $Total)
}

function Test-EsAdministrador {
    $identidad = [Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()
    $identidad.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# Normaliza una ruta escrita por el usuario: quita espacios y comillas (comunes
# al pegar rutas desde el Explorador), expande ~ y completa "D:" como "D:\".
function ConvertTo-RutaUsuario {
    param([string]$Texto)
    if (-not $Texto) { return '' }
    $ruta = $Texto.Trim().Trim('"').Trim("'")
    if ($ruta -like '~*') { $ruta = $HOME + $ruta.Substring(1) }
    if ($ruta -match '^[A-Za-z]:$') { $ruta += '\' }
    $ruta
}

#------------------------------------------------------------------------------
# Opción 1: usuarios del sistema y último ingreso
#------------------------------------------------------------------------------
# Devuelve una tabla SID -> fecha en que se cargó el perfil del usuario al
# iniciar sesión, leída del registro (ProfileList). Es necesaria porque en
# cuentas vinculadas a una cuenta Microsoft, LastLogon suele quedar vacío.
# Los valores LocalProfileLoadTimeHigh/Low son las dos mitades de un FILETIME.
function Get-IngresosPorPerfil {
    $ingresos = @{}
    $claves = Get-ChildItem 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion\ProfileList' -ErrorAction SilentlyContinue
    foreach ($clave in $claves) {
        $alto = $clave.GetValue('LocalProfileLoadTimeHigh')
        $bajo = $clave.GetValue('LocalProfileLoadTimeLow')
        if ($null -ne $alto -and $null -ne $bajo) {
            # El registro entrega los DWORD como enteros con signo; la máscara
            # de 32 bits los convierte a su valor sin signo.
            $mascara = [int64]4294967295
            $filetime = (([int64]$alto -band $mascara) -shl 32) -bor ([int64]$bajo -band $mascara)
            $ingresos[$clave.PSChildName] = [DateTime]::FromFileTime($filetime)
        }
    }
    $ingresos
}

# Elige la fecha más reciente entre las fuentes disponibles.
function Format-UltimoIngreso {
    param($Fechas)
    $ultima = $Fechas | Where-Object { $_ } | Sort-Object -Descending | Select-Object -First 1
    if ($ultima) { $ultima.ToString('yyyy-MM-dd HH:mm:ss') } else { 'Nunca ha ingresado' }
}

function Show-Usuarios {
    Write-Titulo '1. Usuarios del sistema y último ingreso'

    # Fuentes del último ingreso: LastLogon de la cuenta y la hora de carga del perfil.
    $porPerfil = Get-IngresosPorPerfil

    try {
        # Fuente principal: módulo LocalAccounts (Windows 10/11 y Server 2016+).
        $usuarios = Get-LocalUser | ForEach-Object {
            [pscustomobject]@{
                'Usuario'        = $_.Name
                'Habilitado'     = if ($_.Enabled) { 'Sí' } else { 'No' }
                'Último ingreso' = Format-UltimoIngreso @($_.LastLogon, $porPerfil[$_.SID.Value])
                'Descripción'    = $_.Description
            }
        }
    }
    catch {
        # Alternativa vía CIM, por si el módulo no está disponible
        # (por ejemplo, en PowerShell de 32 bits).
        $porRed = @{}
        Get-CimInstance Win32_NetworkLoginProfile | ForEach-Object { $porRed[$_.Name] = $_.LastLogon }
        $usuarios = Get-CimInstance Win32_UserAccount -Filter 'LocalAccount=True' | ForEach-Object {
            [pscustomobject]@{
                'Usuario'        = $_.Name
                'Habilitado'     = if ($_.Disabled) { 'No' } else { 'Sí' }
                'Último ingreso' = Format-UltimoIngreso @($porRed["$($_.Domain)\$($_.Name)"], $porPerfil[$_.SID])
                'Descripción'    = $_.Description
            }
        }
    }

    $usuarios = @($usuarios | Sort-Object Usuario)
    $usuarios | Format-Table -AutoSize -Wrap | Out-Host

    $nunca = @($usuarios | Where-Object { $_.'Último ingreso' -eq 'Nunca ha ingresado' }).Count
    Write-Host ("Total: {0} usuarios locales, {1} sin ingresos registrados." -f $usuarios.Count, $nunca)
}

#------------------------------------------------------------------------------
# Opción 2: filesystems y discos conectados
#------------------------------------------------------------------------------
function Show-Discos {
    Write-Titulo '2. Filesystems y discos conectados'

    $tipos = @{ 0 = 'Desconocido'; 1 = 'Sin raíz'; 2 = 'Extraíble'; 3 = 'Local'; 4 = 'Red'; 5 = 'CD/DVD'; 6 = 'RAM' }
    $unidades = @(Get-CimInstance Win32_LogicalDisk | Sort-Object DeviceID)

    Write-Host 'Unidades lógicas (valores en bytes):'
    $unidades | Select-Object `
        @{ N = 'Unidad';        E = { $_.DeviceID } },
        @{ N = 'Etiqueta';      E = { $_.VolumeName } },
        @{ N = 'Tipo';          E = { $tipos[[int]$_.DriveType] } },
        @{ N = 'FS';            E = { $_.FileSystem } },
        @{ N = 'Total (bytes)'; E = { $_.Size } },
        @{ N = 'Libre (bytes)'; E = { $_.FreeSpace } },
        @{ N = '% Libre';       E = { Format-Porcentaje $_.FreeSpace $_.Size } },
        @{ N = 'Libre';         E = { if ($_.Size) { Format-Legible $_.FreeSpace } } } |
        Format-Table -AutoSize | Out-Host

    $conTamano = @($unidades | Where-Object { $_.Size })
    $total = ($conTamano | Measure-Object -Property Size -Sum).Sum
    $libre = ($conTamano | Measure-Object -Property FreeSpace -Sum).Sum
    Write-Host ("{0} unidades con medio. Total: {1} bytes ({2}) | Libre: {3} bytes ({4})" -f `
        $conTamano.Count, $total, (Format-Legible $total), $libre, (Format-Legible $libre))

    Write-Host ''
    Write-Host 'Discos físicos detectados:'
    Get-CimInstance Win32_DiskDrive | Sort-Object Index | Select-Object `
        @{ N = 'Disco';         E = { $_.Index } },
        @{ N = 'Modelo';        E = { $_.Model } },
        @{ N = 'Bus';           E = { $_.InterfaceType } },
        @{ N = 'Total (bytes)'; E = { $_.Size } },
        @{ N = 'Legible';       E = { Format-Legible $_.Size } } |
        Format-Table -AutoSize | Out-Host
}

#------------------------------------------------------------------------------
# Opción 3: diez archivos más grandes de una unidad
#------------------------------------------------------------------------------
function Show-ArchivosGrandes {
    Write-Titulo '3. Diez archivos más grandes de una unidad'

    # Solo unidades locales o extraíbles que tengan medio (Size no nulo).
    $unidades = @(Get-CimInstance Win32_LogicalDisk | Where-Object { $_.Size -and $_.DriveType -in 2, 3 } | Sort-Object DeviceID)
    if ($unidades.Count -eq 0) { Write-MsgError 'No se encontraron unidades disponibles.'; return }

    Write-Host 'Unidades disponibles:'
    for ($i = 0; $i -lt $unidades.Count; $i++) {
        Write-Host ("  {0,2}) {1}\  {2}" -f ($i + 1), $unidades[$i].DeviceID, $unidades[$i].VolumeName)
    }
    Write-Host ''

    $sel = Read-Host 'Elija un número o escriba una unidad o ruta (ej. D: o D:\datos)'
    $raiz = $null
    if ($sel -match '^\d+$' -and [int]$sel -ge 1 -and [int]$sel -le $unidades.Count) {
        $raiz = $unidades[[int]$sel - 1].DeviceID + '\'
    }
    else {
        $ruta = ConvertTo-RutaUsuario $sel
        if ($ruta -and (Test-Path -LiteralPath $ruta -PathType Container)) {
            $raiz = (Get-Item -LiteralPath $ruta -Force).FullName
        }
    }
    if (-not $raiz) { Write-MsgError "Selección inválida: '$sel'."; return }

    if (-not (Test-EsAdministrador)) { Write-MsgAviso 'Sin privilegios de Administrador se omitirán las carpetas protegidas.' }
    Write-Host ''
    Write-Host "Buscando en '$raiz'... (puede tardar varios minutos en discos grandes)"

    # recorrido sin entrar en junctions ni enlaces simbólicos (equivalente a find -xdev)
    # entrar en junctions ni enlaces) conservando solo los 10 archivos más
    # grandes vistos hasta el momento, en una lista ordenada de mayor a menor.
    # Así no se guardan en memoria todos los archivos del disco (pueden ser
    # millones). El recorrido está escrito en línea, sin pipeline, porque en
    # PowerShell 5.1 ForEach-Object por cada archivo es varias veces más lento.
    $top = New-Object 'System.Collections.Generic.List[System.IO.FileInfo]'
    $pila = New-Object 'System.Collections.Generic.Stack[System.IO.DirectoryInfo]'
    $pila.Push((New-Object System.IO.DirectoryInfo $raiz))
    $revisados = 0
    $minimo = -1        # tamaño del décimo archivo actual (umbral de entrada)
    $proximoAviso = 1000
    $reloj = [System.Diagnostics.Stopwatch]::StartNew()

    while ($pila.Count -gt 0) {
        $dir = $pila.Pop()
        try { $entradas = $dir.GetFileSystemInfos() } catch { continue }
        foreach ($e in $entradas) {
            if ($e -is [System.IO.DirectoryInfo]) {
                if (-not ($e.Attributes -band [System.IO.FileAttributes]::ReparsePoint)) { $pila.Push($e) }
                continue
            }
            $revisados++
            if ($e.Length -gt $minimo) {
                $pos = 0
                while ($pos -lt $top.Count -and $top[$pos].Length -ge $e.Length) { $pos++ }
                $top.Insert($pos, $e)
                if ($top.Count -gt 10) { $top.RemoveAt(10) }
                if ($top.Count -eq 10) { $minimo = $top[9].Length }
            }
        }
        if ($reloj.ElapsedMilliseconds -ge $proximoAviso) {     # progreso cada 1 s
            Write-Progress -Activity "Buscando en $raiz" -Status "$revisados archivos revisados"
            $proximoAviso += 1000
        }
    }
    Write-Progress -Activity "Buscando en $raiz" -Completed
    $reloj.Stop()

    if ($top.Count -eq 0) { Write-MsgAviso 'No se encontraron archivos (o no hay permisos de lectura).'; return }

    $filas = for ($i = 0; $i -lt $top.Count; $i++) {
        [pscustomobject]@{
            '#'              = $i + 1
            'Tamaño (bytes)' = $top[$i].Length
            'Legible'        = Format-Legible $top[$i].Length
            'Ruta completa'  = $top[$i].FullName
        }
    }
    $filas | Format-Table -AutoSize -Wrap | Out-Host

    Write-Host ([string]::Format($script:Inv, '{0} archivos revisados en {1:0.0} s.', $revisados, $reloj.Elapsed.TotalSeconds))
}



#------------------------------------------------------------------------------
# Menú principal
#------------------------------------------------------------------------------
function Show-Menu {
    Clear-Host
    Write-Host '==============================================================' -ForegroundColor Cyan
    Write-Host '      HERRAMIENTA DE ADMINISTRACIÓN - DATA CENTER (Windows)' -ForegroundColor Cyan
    Write-Host '==============================================================' -ForegroundColor Cyan
    Write-Host (" Equipo: {0} | Usuario: {1} | {2}" -f $env:COMPUTERNAME, $env:USERNAME, (Get-Date -Format 'yyyy-MM-dd HH:mm'))
    if (-not (Test-EsAdministrador)) {
        Write-MsgAviso 'Sin privilegios de Administrador: algunos resultados pueden ser incompletos.'
    }
    Write-Host ''
    Write-Host '  1) Usuarios del sistema y último ingreso'
    Write-Host '  2) Filesystems y discos conectados'
    Write-Host '  3) Diez archivos más grandes de una unidad'
    Write-Host '  4) Memoria libre y swap en uso'
    Write-Host '  5) Copia de seguridad a memoria USB'
    Write-Host '  0) Salir'
    Write-Host ''
}

function Start-Menu {
    while ($true) {
        Show-Menu
        $opcion = (Read-Host 'Seleccione una opción [0-5]').Trim()
        try {
            switch ($opcion) {
                '1' { Show-Usuarios }
                '2' { Show-Discos }
                '3' { Show-ArchivosGrandes }
                '4' { Show-Memoria }
                '5' { Invoke-Backup }
                '0' { Write-Host 'Hasta luego.'; return }
                default { Write-MsgError "Opción inválida: '$opcion'. Ingrese un número entre 0 y 5." }
            }
        }
        catch {
            Write-MsgError "Error inesperado: $($_.Exception.Message)"
        }
        Wait-Enter
    }
}

# El menú solo se inicia al ejecutar el script; si se carga con ". .\admin_tool.ps1"
# (por ejemplo, para probar funciones sueltas) no se muestra.
if ($MyInvocation.InvocationName -ne '.') { Start-Menu }
