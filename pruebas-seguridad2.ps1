# Auditoria de seguridad (API) - Cerrajeria Sanchez - Practicas 11 y 12
# Uso:
#   powershell -ExecutionPolicy Bypass -File .\pruebas-seguridad.ps1 -Base "https://backend-cerrajeria.onrender.com"
# Opcional: agrega -ProbarSuplantacion para ejecutar SEG-A4 (puede enviar UN WhatsApp/llamada real).
# Usa solo datos ficticios. No imprime ni guarda tokens.
param(
  [string]$Base = "http://localhost:3000",
  [switch]$ProbarSuplantacion
)

$Base = $Base.TrimEnd('/')
$A = "CL-seg-A"
$B = "CL-seg-B"
$Registro = New-Object System.Collections.ArrayList

function Invocar {
  param([string]$Metodo, [string]$Ruta, $Cuerpo = $null, [string]$Crudo = $null, [string]$Url = $null, [int]$Timeout = 20, [int]$Redirecciones = 5)
  $uri = if ($Url) { $Url } else { "$Base$Ruta" }
  $p = @{ Method = $Metodo; Uri = $uri; UseBasicParsing = $true; TimeoutSec = $Timeout; MaximumRedirection = $Redirecciones }
  if ($Crudo) {
    $p.ContentType = "application/json"
    $p.Body = [Text.Encoding]::UTF8.GetBytes($Crudo)
  } elseif ($Cuerpo) {
    $p.ContentType = "application/json; charset=utf-8"
    $p.Body = [Text.Encoding]::UTF8.GetBytes(($Cuerpo | ConvertTo-Json))
  }
  $codigo = 0
  $texto = ""
  $cabeceras = $null
  try {
    $r = Invoke-WebRequest @p
    $codigo = [int]$r.StatusCode
    $texto = $r.Content
    $cabeceras = $r.Headers
  } catch {
    if ($_.Exception.Response) {
      $codigo = [int]$_.Exception.Response.StatusCode
      $texto = $_.ErrorDetails.Message
      if (-not $texto) {
        try {
          $lector = New-Object IO.StreamReader($_.Exception.Response.GetResponseStream())
          $texto = $lector.ReadToEnd()
        } catch {}
      }
      try { $cabeceras = $_.Exception.Response.Headers } catch {}
    } else {
      $texto = $_.Exception.Message
    }
  }
  $json = $null
  try { $json = $texto | ConvertFrom-Json } catch {}
  [pscustomobject]@{ Codigo = $codigo; Json = $json; Texto = $texto; Cabeceras = $cabeceras }
}

function Evaluar {
  param([string]$Id, [string]$Prueba, [string]$Esperado, [string]$Real, [string]$Estado)
  $color = "Yellow"
  if ($Estado -eq "SUPERADA") { $color = "Green" }
  if ($Estado -eq "VULNERABLE") { $color = "Red" }
  Write-Host ("[{0}] {1} -> {2}" -f $Id, $Prueba, $Estado) -ForegroundColor $color
  Write-Host ("      Esperado: {0}" -f $Esperado)
  Write-Host ("      Real:     {0}" -f $Real)
  [void]$Registro.Add([pscustomobject]@{ Id = $Id; Prueba = $Prueba; Esperado = $Esperado; Real = $Real; Estado = $Estado })
}

function Sol {
  param([string]$ClienteId)
  @{ solicitudId = [guid]::NewGuid().ToString(); clienteId = $ClienteId; latitud = 20.5888; longitud = -100.3899; hora = (Get-Date).ToUniversalTime().ToString("o") }
}

Write-Host "=== Auditoria de seguridad de la API | $Base ===" -ForegroundColor Cyan

# --- Preparacion: dos usuarios de prueba ficticios ---
$h = Invocar "Get" "/health"
if ($h.Codigo -ne 200) {
  Write-Host "El servidor no responde (HTTP $($h.Codigo)). Despiertalo abriendo /health en el navegador." -ForegroundColor Red
  exit 1
}
$null = Invocar "Post" "/clientes" @{ clienteId = $A; nombre = "Usuario Prueba A"; telefono = "4420000001" }
$null = Invocar "Post" "/clientes" @{ clienteId = $B; nombre = "Usuario Prueba B"; telefono = "4420000002" }

# --- Fase 3: autenticacion y autorizacion ---
$r = Invocar "Post" "/solicitudes" (Sol "CL-no-existe")
$estado = if (($r.Codigo -eq 404) -or ($r.Codigo -eq 401) -or ($r.Codigo -eq 403)) { "SUPERADA" } else { "VULNERABLE" }
Evaluar "SEG-A1" "Funcion protegida con identidad inexistente" "Rechazo (401/403/404)" ("HTTP {0}" -f $r.Codigo) $estado

$r = Invocar "Get" "/clientes/$A"
$estado = if (($r.Codigo -eq 401) -or ($r.Codigo -eq 403)) { "SUPERADA" } else { "VULNERABLE" }
$real = "HTTP {0}" -f $r.Codigo
if ($r.Json -and $r.Json.nombre) { $real += " - devolvio nombre y telefono del usuario A sin credenciales" }
Evaluar "SEG-A2" "Usuario B consulta datos del usuario A" "401/403 (acceso denegado)" $real $estado

$r = Invocar "Get" "/solicitudes"
$n = 0
if ($r.Json) { $n = @($r.Json).Count }
$estado = if (($r.Codigo -eq 401) -or ($r.Codigo -eq 403)) { "SUPERADA" } else { "VULNERABLE" }
$real = "HTTP {0}" -f $r.Codigo
if ($r.Codigo -eq 200) { $real += " - listado global con $n solicitudes (incluye latitud y longitud de varios clientes)" }
Evaluar "SEG-A3" "Operacion restringida (listado global) sin privilegios" "401/403" $real $estado

$r = Invocar "Post" "/clientes" @{ clienteId = $A; nombre = "Nombre Alterado"; telefono = "4429999999" }
$v = Invocar "Get" "/clientes/$A"
$alterado = $false
if ($v.Json -and ($v.Json.telefono -eq "4429999999")) { $alterado = $true }
$estado = if ($alterado) { "VULNERABLE" } else { "SUPERADA" }
$real = "POST HTTP {0}; telefono del usuario A tras la prueba: {1}" -f $r.Codigo, $v.Json.telefono
Evaluar "SEG-A5" "Usuario B modifica los datos del usuario A" "401/403 y datos sin cambios" $real $estado
$null = Invocar "Post" "/clientes" @{ clienteId = $A; nombre = "Usuario Prueba A"; telefono = "4420000001" }

if ($ProbarSuplantacion) {
  $r = Invocar "Post" "/solicitudes" (Sol $A)
  $estado = if (($r.Codigo -eq 401) -or ($r.Codigo -eq 403)) { "SUPERADA" } else { "VULNERABLE" }
  Evaluar "SEG-A4" "Solicitud suplantando la identidad del usuario A" "401/403 (no es su dispositivo)" ("HTTP {0}" -f $r.Codigo) $estado
} else {
  Evaluar "SEG-A4" "Solicitud suplantando la identidad del usuario A" "401/403" "No ejecutada: puede enviar un WhatsApp/llamada real (usa -ProbarSuplantacion)" "NO EJECUTADA"
}

# --- Fase 4: comunicacion y datos ---
if ($Base.StartsWith("https://")) {
  $u = "http://" + $Base.Substring(8) + "/health"
  $r = Invocar "Get" "" -Url $u -Redirecciones 0 -Timeout 10
  $estado = "DEBILIDAD"
  if (($r.Codigo -ge 300) -and ($r.Codigo -lt 400)) { $estado = "SUPERADA" }
  Evaluar "SEG-C1" "Canal HTTPS y rechazo/redireccion de HTTP" "Servicio por HTTPS; HTTP redirige o se rechaza" ("Base con HTTPS; GET por HTTP -> codigo {0}" -f $r.Codigo) $estado
} else {
  Evaluar "SEG-C1" "Canal HTTPS" "Servicio por HTTPS" "No ejecutada: la base es HTTP local (prueba contra la URL de Render)" "NO EJECUTADA"
}

$malos = @()
$malos += Invocar "Post" "/clientes" -Crudo "{malo"
$malos += Invocar "Get" "/solicitudes/no-es-uuid"
$malos += Invocar "Get" "/ruta-que-no-existe"
$fuga = $false
foreach ($m in $malos) {
  if ($m.Texto -match "node_modules|stack|\bat \w+|postgres|ECONN|password|SELECT |INSERT ") { $fuga = $true }
}
$codigos = ($malos | ForEach-Object { $_.Codigo }) -join ", "
$estado = if ($fuga) { "VULNERABLE" } else { "SUPERADA" }
Evaluar "SEG-C2" "Errores sin informacion interna" "Mensajes genericos, sin rutas, SQL ni trazas" ("Codigos {0}; fuga de informacion interna: {1}" -f $codigos, $fuga) $estado

$l = Invocar "Get" "/solicitudes"
$expuesto = $false
$hayFallos = $false
if ($l.Json) {
  foreach ($s in @($l.Json)) {
    foreach ($canal in @($s.llamada, $s.whatsapp)) {
      if ($canal.estado -eq "fallido") {
        $hayFallos = $true
        if ($canal.detalle -match "Meta|Twilio|graph|api\.") { $expuesto = $true }
      }
    }
  }
}
if ($expuesto) {
  Evaluar "SEG-C3" "Detalle de errores de proveedores en las respuestas" "La API no revela errores internos de Meta/Twilio" "El campo 'detalle' devuelve el texto del error del proveedor a cualquier consultante" "VULNERABLE"
} elseif ($hayFallos) {
  Evaluar "SEG-C3" "Detalle de errores de proveedores en las respuestas" "Sin detalles internos" "Hay fallos registrados pero sin texto de proveedor" "SUPERADA"
} else {
  Evaluar "SEG-C3" "Detalle de errores de proveedores en las respuestas" "Sin detalles internos" "Prueba no concluyente: no hay solicitudes con canal fallido (fuerza un fallo y repite)" "NO EJECUTADA"
}

$r1 = Invocar "Post" "/solicitudes" @{ clienteId = $A; latitud = 91; longitud = 0; hora = (Get-Date).ToUniversalTime().ToString("o") }
$r2 = Invocar "Post" "/clientes" @{ clienteId = $A; nombre = "Juan"; telefono = "123" }
$estado = if (($r1.Codigo -eq 400) -and ($r2.Codigo -eq 400)) { "SUPERADA" } else { "VULNERABLE" }
Evaluar "SEG-C4" "El servidor valida los datos (no depende de la interfaz)" "400 con latitud 91 y telefono de 3 digitos" ("latitud 91 -> {0}; telefono 123 -> {1}" -f $r1.Codigo, $r2.Codigo) $estado

$q = [uri]::EscapeDataString("' OR '1'='1")
$s1 = Invocar "Get" "/solicitudes?clienteId=$q"
$s2 = Invocar "Get" "/clientes/$q"
$cuenta = 0
if ($s1.Json) { $cuenta = @($s1.Json).Count }
$estado = if (($cuenta -eq 0) -and ($s2.Codigo -ne 200)) { "SUPERADA" } else { "VULNERABLE" }
Evaluar "SEG-C5" "Inyeccion SQL en parametros de consulta" "Sin registros ni errores de BD" ("GET /solicitudes?clienteId=<payload> -> {0} registros; GET /clientes/<payload> -> {1}" -f $cuenta, $s2.Codigo) $estado

$grande = @{ clienteId = $A; nombre = ("x" * 12000); telefono = "4420000001" } | ConvertTo-Json
$r = Invocar "Post" "/clientes" -Crudo $grande
$estado = if ($r.Codigo -eq 413) { "SUPERADA" } elseif ($r.Codigo -eq 400) { "SUPERADA" } else { "DEBILIDAD" }
Evaluar "SEG-C6" "Limite de tamano del cuerpo (12 KB)" "Rechazo controlado (413/400)" ("HTTP {0}" -f $r.Codigo) $estado

$limitado = 0
foreach ($i in 1..60) {
  $t = Invocar "Get" "/health" -Timeout 10
  if ($t.Codigo -eq 429) { $limitado++ }
}
$estado = if ($limitado -gt 0) { "SUPERADA" } else { "DEBILIDAD" }
Evaluar "SEG-C7" "Limitacion de peticiones (60 consecutivas)" "Algunas respuestas 429 (rate limiting)" ("{0} respuestas 429 de 60" -f $limitado) $estado

$cab = (Invocar "Get" "/health").Cabeceras
$expone = $false
$valor = ""
if ($cab) {
  foreach ($k in $cab.Keys) { if ($k -ieq "X-Powered-By") { $expone = $true; $valor = $cab[$k] } }
}
$estado = if ($expone) { "DEBILIDAD" } else { "SUPERADA" }
$real = if ($expone) { "Cabecera X-Powered-By: $valor (revela la tecnologia)" } else { "Sin cabecera X-Powered-By" }
Evaluar "SEG-C8" "Cabeceras que revelan tecnologia" "Sin X-Powered-By" $real $estado

$r = Invocar "Post" "/clientes" @{ clienteId = $B; nombre = "Visita http://sitio-malicioso.test ya"; telefono = "4420000002" }
$estado = if (($r.Codigo -eq 400) -or ($r.Codigo -eq 422)) { "SUPERADA" } else { "DEBILIDAD" }
Evaluar "SEG-C9" "Datos de texto libre sin sanitizar (URL en el nombre)" "Rechazo o limpieza del contenido" ("HTTP {0} (el nombre viaja en el mensaje al cerrajero)" -f $r.Codigo) $estado
$null = Invocar "Post" "/clientes" @{ clienteId = $B; nombre = "Usuario Prueba B"; telefono = "4420000002" }

Write-Host ""
Write-Host "=== Resumen ===" -ForegroundColor Cyan
Write-Host (($Registro | Format-Table Id, Prueba, Estado -AutoSize -Wrap | Out-String))
$salida = Join-Path (Get-Location) "resultados-seguridad.txt"
$lineas = $Registro | ForEach-Object { "[{0}] {1}`r`n    Esperado: {2}`r`n    Real: {3}`r`n    Estado: {4}" -f $_.Id, $_.Prueba, $_.Esperado, $_.Real, $_.Estado }
$texto = "Auditoria de seguridad (API) - " + (Get-Date).ToString("yyyy-MM-dd HH:mm:ss") + " - " + $Base + "`r`n" + ($lineas -join "`r`n") + "`r`n"
Set-Content -Path $salida -Value $texto -Encoding UTF8
Write-Host "Resultados guardados en $salida" -ForegroundColor Cyan
