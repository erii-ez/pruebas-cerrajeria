# Pruebas de CAJA NEGRA de la API - Cerrajeria Sanchez
# Particiones de equivalencia y valores limite, sin conocer el codigo. No envia WhatsApp:
# los casos validos de /solicitudes usan un cliente inexistente (404 = paso la validacion).
# Uso:
#   powershell -ExecutionPolicy Bypass -File .\pruebas-cajanegra.ps1 -Base "https://backend-cerrajeria.onrender.com"
param(
  [string]$Base = "https://backend-cerrajeria.onrender.com"
)

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
[Threading.Thread]::CurrentThread.CurrentCulture = [Globalization.CultureInfo]::InvariantCulture

$Base = $Base.TrimEnd('/')
$Registro = New-Object System.Collections.ArrayList
$Cl = "CL-cajanegra"
$hora = (Get-Date).ToUniversalTime().ToString("o")

function Invocar {
  param([string]$Metodo, [string]$Ruta, $Cuerpo = $null, [string]$Crudo = $null, [int]$Timeout = 40)
  $uri = "$Base$Ruta"
  $bodyStr = $null
  if ($null -ne $Crudo) {
    $bodyStr = $Crudo
  } elseif ($null -ne $Cuerpo) {
    $bodyStr = ($Cuerpo | ConvertTo-Json -Depth 5 -Compress)
  }

  $tmpBody = $null
  $argsCurl = @("-s", "-S", "-X", $Metodo.ToUpper(), "--max-time", $Timeout, "-w", "`n%{http_code}", $uri)
  if ($null -ne $bodyStr) {
    $tmpBody = [IO.Path]::GetTempFileName()
    [IO.File]::WriteAllText($tmpBody, $bodyStr, [Text.UTF8Encoding]::new($false))
    $argsCurl += @("-H", "Content-Type: application/json; charset=utf-8", "--data-binary", "@$tmpBody")
  }

  try {
    $salida = & curl.exe @argsCurl 2>&1
    $lineas = ($salida -join "`n") -split "`n"
    $codigoStr = $lineas[-1].Trim()
    $codigo = 0
    [void][int]::TryParse($codigoStr, [ref]$codigo)
    $texto = if ($lineas.Count -gt 1) { ($lineas[0..($lineas.Count - 2)] -join "`n").Trim() } else { "" }
  } finally {
    if ($tmpBody -and (Test-Path $tmpBody)) { Remove-Item $tmpBody -Force }
  }

  $json = $null
  try { $json = $texto | ConvertFrom-Json } catch {}
  [pscustomobject]@{ Codigo = $codigo; Json = $json; Texto = $texto }
}
function Registrar {
  param([string]$Id, [string]$Req, [string]$Descripcion, [int[]]$Esperado, $Resp)
  $ok = $Esperado -contains $Resp.Codigo
  $estado = if ($ok) { "APROBADO" } else { "FALLIDO" }
  $color = if ($ok) { "Green" } else { "Red" }
  Write-Host ("[{0}] {1,-11} {2,-52} esperado {3} -> real {4}  {5}" -f $Id, $Req, $Descripcion, ($Esperado -join "/"), $Resp.Codigo, $estado) -ForegroundColor $color
  [void]$Registro.Add([pscustomobject]@{ Id = $Id; Requisito = $Req; Caso = $Descripcion; Esperado = ($Esperado -join "/"); Real = $Resp.Codigo; Estado = $estado })
  if (-not $ok) { Write-Host ("        -> {0}" -f $Resp.Texto) -ForegroundColor DarkYellow }
}

function Cli {
  param($Nombre, $Telefono, $Id = $Cl)
  @{ clienteId = $Id; nombre = $Nombre; telefono = $Telefono }
}

function Sol {
  param($Lat, $Lon, $Hora = $hora, $ClienteId = "CL-no-existe", $SolicitudId = $null)
  $s = @{ clienteId = $ClienteId; latitud = $Lat; longitud = $Lon; hora = $Hora }
  if ($SolicitudId) { $s.solicitudId = $SolicitudId }
  $s
}

Write-Host "=== Caja negra | $Base ===" -ForegroundColor Cyan
$h = Invocar "Get" "/health"
if ($h.Codigo -ne 200) {
  Write-Host "El servidor no responde (HTTP $($h.Codigo)). Abre /health en el navegador para despertarlo." -ForegroundColor Red
  exit 1
}

# --- Operaciones principales ---
$r = Invocar "Post" "/clientes" (Cli "Usuario Caja Negra" "4420000010")
Registrar "CN-01" "REQ-OP-01" "Registrar un cliente valido" @(200, 201) $r
$r = Invocar "Get" "/clientes/$Cl"
$coincide = ($r.Json -and $r.Json.nombre -ceq "Usuario Caja Negra" -and $r.Json.telefono -ceq "4420000010")
Registrar "CN-02" "REQ-OP-02" "Consultar el cliente y comparar los datos" @(200) $r
Write-Host ("        datos enviados = recibidos: {0}" -f $coincide)
$r = Invocar "Get" "/clientes/CL-no-existe"
Registrar "CN-03" "REQ-OP-03" "Consultar un cliente inexistente" @(404) $r

# --- Validaciones: nombre ---
$r = Invocar "Post" "/clientes" (Cli "Ju" "4420000010");                      Registrar "CN-04" "REQ-VAL-01" "Nombre de 2 caracteres (bajo el limite)" @(400) $r
$r = Invocar "Post" "/clientes" (Cli "Ana" "4420000010");                     Registrar "CN-05" "REQ-VAL-01" "Nombre de 3 caracteres (limite valido)" @(200, 201) $r
$r = Invocar "Post" "/clientes" (Cli ("x" * 100) "4420000010");               Registrar "CN-06" "REQ-VAL-01" "Nombre de 100 caracteres (limite valido)" @(200, 201) $r
$r = Invocar "Post" "/clientes" (Cli ("x" * 101) "4420000010");               Registrar "CN-07" "REQ-VAL-01" "Nombre de 101 caracteres (sobre el limite)" @(400) $r

# --- Validaciones: telefono ---
$r = Invocar "Post" "/clientes" (Cli "Usuario Caja Negra" "442000001");       Registrar "CN-08" "REQ-VAL-02" "Telefono de 9 digitos" @(400) $r
$r = Invocar "Post" "/clientes" (Cli "Usuario Caja Negra" "4420000010");      Registrar "CN-09" "REQ-VAL-02" "Telefono de 10 digitos (valido)" @(200, 201) $r
$r = Invocar "Post" "/clientes" (Cli "Usuario Caja Negra" "44200000101");     Registrar "CN-10" "REQ-VAL-02" "Telefono de 11 digitos" @(400) $r
$r = Invocar "Post" "/clientes" (Cli "Usuario Caja Negra" "44200000ab");      Registrar "CN-11" "REQ-VAL-02" "Telefono con letras" @(400) $r
$r = Invocar "Post" "/clientes" (Cli "Usuario Caja Negra" 4420000010);        Registrar "CN-12" "REQ-VAL-02" "Telefono enviado como numero (tipo incorrecto)" @(400) $r

# --- Validaciones: identificador y formato del cuerpo ---
$r = Invocar "Post" "/clientes" (Cli "Usuario Caja Negra" "4420000010" "<script>"); Registrar "CN-13" "REQ-VAL-03" "clienteId con caracteres especiales" @(400) $r
$r = Invocar "Post" "/clientes" @{};                                          Registrar "CN-14" "REQ-VAL-03" "Cuerpo vacio {}" @(400) $r
$r = Invocar "Post" "/clientes" -Crudo "{malo";                               Registrar "CN-15" "REQ-VAL-03" "JSON mal formado" @(400) $r

# --- Validaciones: solicitudes (coordenadas y hora) ---
$r = Invocar "Post" "/solicitudes" (Sol 91 0);                                Registrar "CN-16" "REQ-VAL-04" "Latitud 91 (fuera de rango)" @(400) $r
$r = Invocar "Post" "/solicitudes" (Sol 90 0);                                Registrar "CN-17" "REQ-VAL-04" "Latitud 90 (limite valido; paso la validacion)" @(404) $r
$r = Invocar "Post" "/solicitudes" (Sol -90.0001 0);                          Registrar "CN-18" "REQ-VAL-04" "Latitud -90.0001 (fuera de rango)" @(400) $r
$r = Invocar "Post" "/solicitudes" (Sol 0 180);                               Registrar "CN-19" "REQ-VAL-05" "Longitud 180 (limite valido; paso la validacion)" @(404) $r
$r = Invocar "Post" "/solicitudes" (Sol 0 180.0001);                          Registrar "CN-20" "REQ-VAL-05" "Longitud 180.0001 (fuera de rango)" @(400) $r
$r = Invocar "Post" "/solicitudes" (Sol "20.5" -100);                         Registrar "CN-21" "REQ-VAL-04" "Latitud como texto (tipo incorrecto)" @(400) $r
$r = Invocar "Post" "/solicitudes" (Sol 20.5 -100 "31/02/2026");              Registrar "CN-22" "REQ-VAL-06" "Hora con formato invalido" @(400) $r
$sinHora = Sol 20.5 -100; $sinHora.Remove("hora")
$r = Invocar "Post" "/solicitudes" $sinHora;                                  Registrar "CN-23" "REQ-VAL-06" "Hora ausente" @(400) $r
$r = Invocar "Post" "/solicitudes" (Sol 20.5 -100 $hora "CL-no-existe" "no-es-uuid"); Registrar "CN-24" "REQ-VAL-07" "solicitudId que no es UUID" @(400) $r
$r = Invocar "Post" "/solicitudes" (Sol 20.5 -100);                           Registrar "CN-25" "REQ-ROL-01" "Cliente no registrado" @(404) $r

# --- Consultas y errores ---
$r = Invocar "Get" ("/solicitudes/" + [guid]::NewGuid().ToString());         Registrar "CN-26" "REQ-ERR-01" "Solicitud inexistente (UUID valido)" @(404) $r
$r = Invocar "Get" "/solicitudes/no-es-uuid";                                 Registrar "CN-27" "REQ-ERR-01" "Identificador de solicitud mal formado" @(400) $r
$r = Invocar "Get" "/ruta-que-no-existe";                                     Registrar "CN-28" "REQ-ERR-01" "Ruta inexistente" @(404) $r

Write-Host ""
Write-Host "=== Resumen ===" -ForegroundColor Cyan
$aprobados = @($Registro | Where-Object { $_.Estado -eq "APROBADO" }).Count
Write-Host ("{0} de {1} casos aprobados" -f $aprobados, $Registro.Count) -ForegroundColor Cyan
$fallidos = @($Registro | Where-Object { $_.Estado -eq "FALLIDO" })
if ($fallidos.Count -gt 0) {
  Write-Host "Casos fallidos (hallazgos o defectos):" -ForegroundColor Yellow
  $fallidos | Format-Table Id, Requisito, Caso, Esperado, Real -AutoSize -Wrap | Out-String | Write-Host
}
$salida = Join-Path (Get-Location) "resultados-cajanegra.txt"
$lineas = $Registro | ForEach-Object { "[{0}] {1} | {2} | esperado {3} | real {4} | {5}" -f $_.Id, $_.Requisito, $_.Caso, $_.Esperado, $_.Real, $_.Estado }
$texto = "Caja negra - " + (Get-Date).ToString("yyyy-MM-dd HH:mm:ss") + " - " + $Base + "`r`n" + ($lineas -join "`r`n") + "`r`n" + ("{0} de {1} casos aprobados" -f $aprobados, $Registro.Count) + "`r`n"
Set-Content -Path $salida -Value $texto -Encoding UTF8
Write-Host "Resultados guardados en $salida" -ForegroundColor Cyan
