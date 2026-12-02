# Pruebas de transferencia de datos - Cerrajeria Sanchez
# Uso (con el backend corriendo):
#   powershell -ExecutionPolicy Bypass -File .\pruebas-transferencia.ps1                 # fase "todo"
#   powershell -ExecutionPolicy Bypass -File .\pruebas-transferencia.ps1 -Fase caida      # con el servidor DETENIDO
#   powershell -ExecutionPolicy Bypass -File .\pruebas-transferencia.ps1 -Fase recuperacion  # con el servidor de nuevo ARRIBA
param(
  [string]$Base = "http://localhost:3000",
  [ValidateSet("todo", "caida", "recuperacion")][string]$Fase = "todo"
)

$ClienteId = "CL-prueba-tc"
$Archivo = Join-Path $env:TEMP "solicitud-caida.json"
$Resultados = New-Object System.Collections.ArrayList

function Invocar {
  param([string]$Metodo, [string]$Ruta, $Cuerpo = $null, [string]$Crudo = $null, [int]$Timeout = 15)
  $p = @{ Method = $Metodo; Uri = "$Base$Ruta"; UseBasicParsing = $true; TimeoutSec = $Timeout }
  if ($Crudo) {
    $p.ContentType = "application/json"
    $p.Body = [Text.Encoding]::UTF8.GetBytes($Crudo)
  } elseif ($Cuerpo) {
    $p.ContentType = "application/json; charset=utf-8"
    $p.Body = [Text.Encoding]::UTF8.GetBytes(($Cuerpo | ConvertTo-Json))
  }
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $codigo = 0
  $texto = ""
  try {
    $r = Invoke-WebRequest @p
    $codigo = [int]$r.StatusCode
    $texto = $r.Content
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
    } else {
      $texto = $_.Exception.Message
    }
  }
  $sw.Stop()
  $json = $null
  try { $json = $texto | ConvertFrom-Json } catch {}
  [pscustomobject]@{ Codigo = $codigo; Json = $json; Texto = $texto; Ms = [int]$sw.ElapsedMilliseconds }
}

function Comprobar {
  param([string]$Caso, [string]$Nombre, [bool]$Ok, [string]$Detalle)
  $estado = if ($Ok) { "APROBADO" } else { "FALLIDO" }
  $color = if ($Ok) { "Green" } else { "Red" }
  Write-Host ("[{0}] {1,-34} {2}  {3}" -f $Caso, $Nombre, $estado, $Detalle) -ForegroundColor $color
  [void]$Resultados.Add([pscustomobject]@{ Caso = $Caso; Prueba = $Nombre; Resultado = $estado; Detalle = $Detalle })
}

function NuevaSolicitud {
  param([string]$Id)
  @{ solicitudId = $Id; clienteId = $ClienteId; latitud = 20.5888; longitud = -100.3899; hora = (Get-Date).ToUniversalTime().ToString("o") }
}

function ComoUtc {
  param($Valor)
  if ($Valor -is [datetime]) { return $Valor.ToUniversalTime() }
  return ([datetimeoffset]::Parse([string]$Valor, [Globalization.CultureInfo]::InvariantCulture)).UtcDateTime
}

Write-Host "=== Pruebas de transferencia de datos | $Base | fase: $Fase ===" -ForegroundColor Cyan

if ($Fase -eq "caida") {
  $id = [guid]::NewGuid().ToString()
  $sol = NuevaSolicitud $id
  ($sol | ConvertTo-Json) | Set-Content -Path $Archivo -Encoding UTF8
  $r = Invocar "Post" "/solicitudes" $sol -Timeout 5
  Comprobar "TC-05" "Interrupcion de conexion" ($r.Codigo -eq 0) ("Sin respuesta del servidor tras {0} ms (no se reporta como exito)" -f $r.Ms)
  Write-Host "Solicitud guardada para reintentarla en la fase 'recuperacion' (solicitudId $id)" -ForegroundColor Yellow
}

if ($Fase -eq "recuperacion") {
  if (-not (Test-Path $Archivo)) {
    Write-Host "Primero corre la fase 'caida'." -ForegroundColor Yellow
    exit 1
  }
  $crudo = Get-Content -Path $Archivo -Raw
  $r = Invocar "Post" "/solicitudes" -Crudo $crudo
  $dup = $null
  if ($r.Json) { $dup = $r.Json.duplicada }
  Comprobar "TC-06" "Recuperacion de conexion" (($r.Codigo -eq 201) -and ($dup -eq $false)) ("Mismo solicitudId reenviado: HTTP {0} en {1} ms, duplicada={2}" -f $r.Codigo, $r.Ms, $dup)
  $r2 = Invocar "Post" "/solicitudes" -Crudo $crudo
  $dup2 = $null
  if ($r2.Json) { $dup2 = $r2.Json.duplicada }
  Comprobar "TC-07" "Reintento sin duplicar" (($r2.Codigo -eq 200) -and ($dup2 -eq $true)) ("Segundo reenvio: HTTP {0}, duplicada={1}" -f $r2.Codigo, $dup2)
}

if ($Fase -eq "todo") {
  # TC-01 Conexion
  $r = Invocar "Get" "/health"
  $okHealth = ($r.Codigo -eq 200)
  Comprobar "TC-01" "Establecimiento de conexion" $okHealth ("GET /health -> {0} en {1} ms" -f $r.Codigo, $r.Ms)
  if (-not $okHealth) {
    Write-Host "El servidor no responde. Inicialo con: npm run dev" -ForegroundColor Red
    exit 1
  }

  # TC-02 Envio (cliente)
  $cliente = @{ clienteId = $ClienteId; nombre = "Juan Pérez"; telefono = "4421234567" }
  $r = Invocar "Post" "/clientes" $cliente
  Comprobar "TC-02" "Envio: registro de cliente" (($r.Codigo -eq 200) -or ($r.Codigo -eq 201)) ("POST /clientes -> {0} en {1} ms (201 = nuevo, 200 = actualizado)" -f $r.Codigo, $r.Ms)

  # TC-03 Recepcion y TC-04 Integridad (cliente)
  $g = Invocar "Get" "/clientes/$ClienteId"
  Comprobar "TC-03" "Recepcion: consulta de cliente" (($g.Codigo -eq 200) -and ($null -ne $g.Json)) ("GET /clientes/{0} -> {1} en {2} ms" -f $ClienteId, $g.Codigo, $g.Ms)
  $iguales = $false
  if ($g.Json) {
    $iguales = ($g.Json.clienteId -ceq $cliente.clienteId) -and ($g.Json.nombre -ceq $cliente.nombre) -and ($g.Json.telefono -ceq $cliente.telefono)
  }
  Comprobar "TC-04" "Integridad: cliente enviado = recibido" $iguales ("Enviado: {0} / {1} | Recibido: {2} / {3}" -f $cliente.nombre, $cliente.telefono, $g.Json.nombre, $g.Json.telefono)

  # TC-02 Envio (solicitud de auxilio) y TC-04 Integridad
  $id = [guid]::NewGuid().ToString()
  $sol = NuevaSolicitud $id
  $r = Invocar "Post" "/solicitudes" $sol
  $estL = ""
  $estW = ""
  if ($r.Json -and $r.Json.llamada) { $estL = $r.Json.llamada.estado; $estW = $r.Json.whatsapp.estado }
  Comprobar "TC-02" "Envio: solicitud de auxilio" ($r.Codigo -eq 201) ("POST /solicitudes -> {0} en {1} ms | llamada={2} whatsapp={3}" -f $r.Codigo, $r.Ms, $estL, $estW)

  $g = Invocar "Get" "/solicitudes/$id"
  $dif = @()
  if ($g.Json) {
    if ($g.Json.solicitudId -ne $id) { $dif += "solicitudId" }
    if ($g.Json.clienteId -ne $ClienteId) { $dif += "clienteId" }
    if ([double]$g.Json.latitud -ne [double]$sol.latitud) { $dif += "latitud" }
    if ([double]$g.Json.longitud -ne [double]$sol.longitud) { $dif += "longitud" }
    $seg = [math]::Abs((ComoUtc $g.Json.hora).Subtract((ComoUtc $sol.hora)).TotalSeconds)
    if ($seg -gt 1) { $dif += "hora" }
  } else {
    $dif += "sin respuesta"
  }
  $detalle = if ($dif.Count -eq 0) { "Sin campos perdidos ni alterados (id, cliente, latitud, longitud, hora)" } else { "Campos con diferencias: " + ($dif -join ", ") }
  Comprobar "TC-04" "Integridad: solicitud enviada = guardada" ($dif.Count -eq 0) $detalle

  # TC-07 Duplicados
  $r = Invocar "Post" "/clientes" $cliente
  Comprobar "TC-07" "Cliente repetido no se duplica" ($r.Codigo -eq 200) ("POST /clientes repetido -> {0} (200 = actualizado, no creado)" -f $r.Codigo)
  $r = Invocar "Post" "/solicitudes" $sol
  $dup = $null
  if ($r.Json) { $dup = $r.Json.duplicada }
  Comprobar "TC-07" "Solicitud repetida (mismo id)" (($r.Codigo -eq 200) -and ($dup -eq $true)) ("POST /solicitudes repetido -> {0}, duplicada={1}" -f $r.Codigo, $dup)
  $l = Invocar "Get" "/solicitudes?clienteId=$ClienteId"
  $n = @($l.Json | Where-Object { $_.solicitudId -eq $id }).Count
  Comprobar "TC-07" "Una sola fila en la base de datos" ($n -eq 1) ("Filas con el solicitudId {0}: {1}" -f $id, $n)

  # Validaciones y errores
  $mal = NuevaSolicitud ([guid]::NewGuid().ToString())
  $mal.latitud = 91
  $r = Invocar "Post" "/solicitudes" $mal
  Comprobar "VAL-01" "Latitud 91 rechazada" ($r.Codigo -eq 400) ("HTTP {0}" -f $r.Codigo)
  $sin = NuevaSolicitud ([guid]::NewGuid().ToString())
  $sin.clienteId = "CL-no-existe"
  $r = Invocar "Post" "/solicitudes" $sin
  Comprobar "VAL-02" "Cliente no registrado rechazado" ($r.Codigo -eq 404) ("HTTP {0}" -f $r.Codigo)
  $r = Invocar "Post" "/clientes" @{ clienteId = $ClienteId; nombre = "Juan"; telefono = "123" }
  Comprobar "VAL-03" "Telefono invalido rechazado" ($r.Codigo -eq 400) ("HTTP {0}" -f $r.Codigo)
  $r = Invocar "Post" "/clientes" -Crudo "{malo"
  Comprobar "VAL-04" "JSON mal formado rechazado" ($r.Codigo -eq 400) ("HTTP {0}" -f $r.Codigo)

  # Tiempos de respuesta (POST /clientes no envia mensajes)
  $tiempos = @()
  foreach ($i in 1..5) {
    $t = Invocar "Post" "/clientes" $cliente
    $tiempos += $t.Ms
  }
  $m = $tiempos | Measure-Object -Average -Minimum -Maximum
  Write-Host ("Tiempo de POST /clientes (5 repeticiones): promedio {0:N0} ms, minimo {1} ms, maximo {2} ms" -f $m.Average, $m.Minimum, $m.Maximum) -ForegroundColor Cyan
}

Write-Host ""
Write-Host "=== Resumen ===" -ForegroundColor Cyan
$tabla = $Resultados | Format-Table Caso, Prueba, Resultado -AutoSize | Out-String
Write-Host $tabla
$salida = Join-Path (Get-Location) "resultados-transferencia.txt"
$encabezado = "Pruebas de transferencia ($Fase) - " + (Get-Date).ToString("yyyy-MM-dd HH:mm:ss") + "`r`n"
$detalleTxt = ($Resultados | ForEach-Object { "[{0}] {1}: {2} - {3}" -f $_.Caso, $_.Prueba, $_.Resultado, $_.Detalle }) -join "`r`n"
Add-Content -Path $salida -Value ($encabezado + $detalleTxt + "`r`n") -Encoding UTF8
Write-Host "Resultados agregados a $salida" -ForegroundColor Cyan
