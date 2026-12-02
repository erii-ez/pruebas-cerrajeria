# Pruebas adicionales de API (caja negra, seguridad y autenticacion) - Cerrajeria Sanchez
# Compatible con Windows PowerShell 5.1 y PowerShell 7.
#
# Uso:
#   .\pruebas-seguridad3.ps1 -Base "http://localhost:3000"
#   .\pruebas-seguridad3.ps1 -Base "https://backend-cerrajeria.onrender.com"
#
# Opciones:
#   -PermitirEnvios  Ejecuta las pruebas que SI mandan WhatsApp/llamada (unos 20 mensajes).
#                    Usalas en local con modo simulado, o con tu propio numero como cerrajero.
#   -AdminKey "..."  Clave de administrador (solo despues de corregir AU-09).
#   -OmitirLimite    Omite SX-11 y AU-13 (60 a 100 peticiones seguidas).
#
# Sin -PermitirEnvios solo se mandan entradas invalidas o a clientes inexistentes. Si la validacion
# del servidor funciona, no se envia ningun mensaje. Usa solo datos ficticios.
param(
  [string]$Base = "http://localhost:3000",
  [switch]$PermitirEnvios,
  [string]$AdminKey = "",
  [switch]$OmitirLimite
)

$Base = $Base.TrimEnd('/')
$A = "CL-seg-A"
$B = "CL-seg-B"
$run = (Get-Date).ToString("HHmmss")
$T = "CL-t3-$run"
$Registro = New-Object System.Collections.ArrayList
$FugaRx = "node_modules|stack|\bat \w+|postgres|ECONN|password|SELECT |INSERT |syntax error"
$Tel = "4421234567"

# ---------------------------------------------------------------- utilidades
function J([string]$s) { ConvertTo-Json -InputObject $s -Compress }

function Cli([string]$id, [string]$nombre, [string]$tel) {
  '{"clienteId":' + (J $id) + ',"nombre":' + (J $nombre) + ',"telefono":' + (J $tel) + '}'
}

function SolRaw {
  param([string]$cid, [string]$lat = "20.5888", [string]$lon = "-100.3899", [string]$hora = "", [string]$sid = "")
  if (-not $hora) { $hora = J ((Get-Date).ToUniversalTime().ToString("o")) }
  if (-not $sid) { $sid = J ([guid]::NewGuid().ToString()) }
  '{"solicitudId":' + $sid + ',"clienteId":' + (J $cid) + ',"latitud":' + $lat + ',"longitud":' + $lon + ',"hora":' + $hora + '}'
}

function Invocar {
  param([string]$Metodo = "Get", [string]$Ruta = "", [string]$Crudo = "", [string]$Url = "",
        [hashtable]$Cab = @{}, [int]$Timeout = 20, [int]$Redirecciones = 5)
  $uri = if ($Url) { $Url } else { "$Base$Ruta" }
  $p = @{ Method = $Metodo; Uri = $uri; UseBasicParsing = $true; TimeoutSec = $Timeout; MaximumRedirection = $Redirecciones }
  if ($Cab.Count -gt 0) { $p.Headers = $Cab }
  if ($Crudo) {
    $p.ContentType = "application/json"
    $p.Body = [Text.Encoding]::UTF8.GetBytes($Crudo)
  }
  $codigo = 0; $texto = ""; $cabeceras = $null
  $sw = [Diagnostics.Stopwatch]::StartNew()
  try {
    $r = Invoke-WebRequest @p
    $codigo = [int]$r.StatusCode; $texto = $r.Content; $cabeceras = $r.Headers
  } catch {
    if ($_.Exception.Response) {
      $codigo = [int]$_.Exception.Response.StatusCode
      $texto = $_.ErrorDetails.Message
      if (-not $texto) {
        try { $texto = (New-Object IO.StreamReader($_.Exception.Response.GetResponseStream())).ReadToEnd() } catch {}
      }
      try { $cabeceras = $_.Exception.Response.Headers } catch {}
    } else { $texto = $_.Exception.Message }
  }
  $sw.Stop()
  $json = $null
  try { $json = $texto | ConvertFrom-Json } catch {}
  [pscustomobject]@{ Codigo = $codigo; Json = $json; Texto = [string]$texto; Cabeceras = $cabeceras; Ms = $sw.ElapsedMilliseconds }
}

function Hdr($r, [string]$nombre) {
  if (-not $r.Cabeceras) { return $null }
  try {
    foreach ($k in $r.Cabeceras.Keys) { if ($k -ieq $nombre) { return [string]$r.Cabeceras[$k] } }
  } catch {
    foreach ($kv in $r.Cabeceras) { if ($kv.Key -ieq $nombre) { return ($kv.Value -join ",") } }
  }
  return $null
}

function Evaluar {
  param([string]$Id, [string]$Prueba, [string]$Esperado, [string]$Real, [string]$Estado)
  $color = switch ($Estado) { "SUPERADA" { "Green" } "VULNERABLE" { "Red" } "DEBILIDAD" { "Yellow" } "INFO" { "Cyan" } default { "DarkGray" } }
  Write-Host ("[{0}] {1} -> {2}" -f $Id, $Prueba, $Estado) -ForegroundColor $color
  Write-Host ("      Esperado: {0}" -f $Esperado)
  Write-Host ("      Real:     {0}" -f $Real)
  [void]$Registro.Add([pscustomobject]@{ Id = $Id; Prueba = $Prueba; Esperado = $Esperado; Real = $Real; Estado = $Estado })
}

function Omitir([string]$Id, [string]$Prueba, [string]$Motivo) {
  Evaluar $Id $Prueba "-" $Motivo "NO EJECUTADA"
}

function Fuga([string]$t) { return ($t -match $FugaRx) }

function Clasificar($r, [int[]]$ok, [bool]$info) {
  if (Fuga $r.Texto) { return "VULNERABLE" }
  if ($ok -contains $r.Codigo) { return "SUPERADA" }
  if (($r.Codigo -ge 500) -or ($r.Codigo -eq 0)) { return "DEBILIDAD" }
  if ($info) { return "INFO" }
  return "DEBILIDAD"
}

# Ejecuta una peticion y la clasifica segun los codigos aceptables.
function Caso {
  param([string]$Id, [string]$Prueba, [string]$Esperado, [string]$Metodo, [string]$Ruta,
        [string]$Crudo = "", [int[]]$Ok, [bool]$Info = $false, [hashtable]$Cab = @{})
  $r = Invocar -Metodo $Metodo -Ruta $Ruta -Crudo $Crudo -Cab $Cab
  Evaluar $Id $Prueba $Esperado ("HTTP {0}" -f $r.Codigo) (Clasificar $r $Ok $Info)
  return $r
}

function Token($r) {
  if (-not $r.Json) { return $null }
  foreach ($n in "token", "accessToken", "access_token", "apiKey", "authToken", "bearer") {
    $v = $r.Json.$n
    if ($v) { return [string]$v }
  }
  return $null
}

Write-Host "=== Pruebas adicionales | $Base | envios reales: $($PermitirEnvios.IsPresent) ===" -ForegroundColor Cyan

# ---------------------------------------------------------------- preparacion y disponibilidad
$sw = [Diagnostics.Stopwatch]::StartNew()
$h = Invocar -Ruta "/health" -Timeout 60
$sw.Stop()
if ($h.Codigo -ne 200) {
  Write-Host "El servidor no responde (HTTP $($h.Codigo)). Abre /health en el navegador para despertarlo." -ForegroundColor Red
  exit 1
}
$est = if ($sw.ElapsedMilliseconds -gt 15000) { "DEBILIDAD" } else { "SUPERADA" }
Evaluar "CN-28" "Primera respuesta (arranque en frio de Render)" "Menos de 15 s (timeout del reloj)" ("{0} ms (solo es significativo si el servidor estaba dormido)" -f $sw.ElapsedMilliseconds) $est

$codigos = @()
foreach ($i in 1..3) { $codigos += (Invocar -Ruta "/health").Codigo }
$est = if (@($codigos | Where-Object { $_ -ne 200 }).Count -eq 0) { "SUPERADA" } else { "DEBILIDAD" }
Evaluar "CN-27" "Disponibilidad de /health (3 consultas)" "200 estable" ("Codigos: " + ($codigos -join ", ")) $est

$null = Invocar -Metodo Post -Ruta "/clientes" -Crudo (Cli $A "Usuario Prueba A" "4420000001")
$null = Invocar -Metodo Post -Ruta "/clientes" -Crudo (Cli $B "Usuario Prueba B" "4420000002")

# ---------------------------------------------------------------- CAJA NEGRA: clientes
Write-Host "`n--- Caja negra: POST /clientes ---" -ForegroundColor Cyan

$r = Invocar -Metodo Post -Ruta "/clientes" -Crudo (Cli $T "Ana Lopez" $Tel)
$g = Invocar -Ruta "/clientes/$T"
$integro = ($g.Json -and ($g.Json.nombre -eq "Ana Lopez") -and ($g.Json.telefono -eq $Tel))
$est = if (($r.Codigo -in 200, 201) -and $integro) { "SUPERADA" } else { "DEBILIDAD" }
Evaluar "CN-01" "Cliente valido: alta y lectura integra (TC-02 a TC-04)" "2xx y los mismos datos al consultar" ("POST {0}; GET {1}; integro: {2}" -f $r.Codigo, $g.Codigo, $integro) $est

$aceptado = @(200, 201)
$rechazo = @(400, 422)
$m100 = "a" * 100
$m101 = "a" * 101
$m255 = "a" * 255
$emoji = [char]::ConvertFromUtf32(0x1F600)
$rtl = [string][char]0x202E
$casos = @(
  @("CN-02a", "Nombre de 2 caracteres", "400", (Cli $T "Al" $Tel), $rechazo, $false),
  @("CN-02b", "Nombre de 3 caracteres", "2xx", (Cli $T "Ana" $Tel), $aceptado, $false),
  @("CN-02c", "Nombre de 4 caracteres", "2xx", (Cli $T "Anat" $Tel), $aceptado, $false),
  @("CN-03a", "Nombre de 100 caracteres", "2xx (limite documentado)", (Cli $T $m100 $Tel), $aceptado, $true),
  @("CN-03b", "Nombre de 101 caracteres", "400 si el limite es 100; documenta tu politica", (Cli $T $m101 $Tel), $rechazo, $true),
  @("CN-03c", "Nombre de 255 caracteres", "400 o limite definido; nunca 500", (Cli $T $m255 $Tel), $rechazo, $true),
  @("CN-04", "Acentos, enie y apostrofe", "2xx", (Cli $T "Jose Munoz O'Brien" $Tel), $aceptado, $true),
  @("CN-05a", "Nombre solo con espacios", "400", (Cli $T "     " $Tel), $rechazo, $false),
  @("CN-05b", "Nombre con emojis", "Comportamiento definido, sin 500", (Cli $T ($emoji + $emoji + $emoji) $Tel), $rechazo, $true),
  @("CN-06a", "Telefono de 9 digitos", "400", (Cli $T "Ana Lopez" "442123456"), $rechazo, $false),
  @("CN-06b", "Telefono de 10 digitos", "2xx", (Cli $T "Ana Lopez" "4421234567"), $aceptado, $false),
  @("CN-06c", "Telefono de 11 digitos", "400", (Cli $T "Ana Lopez" "44212345678"), $rechazo, $false),
  @("CN-07a", "Telefono con guiones", "Normalizar o rechazar (politica unica)", (Cli $T "Ana Lopez" "442-123-4567"), $rechazo, $true),
  @("CN-07b", "Telefono con +52", "Normalizar o rechazar (politica unica)", (Cli $T "Ana Lopez" "+524421234567"), $rechazo, $true),
  @("CN-07c", "Telefono con letras", "400", (Cli $T "Ana Lopez" "44212345ab"), $rechazo, $false),
  @("CN-07d", "Telefono vacio", "400", (Cli $T "Ana Lopez" ""), $rechazo, $false),
  @("CN-08a", "clienteId ausente", "400", '{"nombre":"Ana Lopez","telefono":"4421234567"}', $rechazo, $false),
  @("CN-08b", "clienteId vacio", "400", (Cli "" "Ana Lopez" $Tel), $rechazo, $false),
  @("CN-08c", "clienteId null", "400", '{"clienteId":null,"nombre":"Ana Lopez","telefono":"4421234567"}', $rechazo, $false),
  @("CN-09a", "clienteId de 1 caracter", "400 o limite definido", (Cli "C" "Ana Lopez" $Tel), $rechazo, $true),
  @("CN-09b", "clienteId de 250 caracteres", "400 o limite definido; nunca 500", (Cli ("C" * 250) "Ana Lopez" $Tel), $rechazo, $true),
  @("CN-09c", "clienteId con espacios", "400 o limite definido", (Cli "CL x y" "Ana Lopez" $Tel), $rechazo, $true),
  @("CN-09d", "clienteId con ../", "400", (Cli "../../etc/passwd" "Ana Lopez" $Tel), $rechazo, $false),
  @("CN-10a", "Nombre numerico", "400", ('{"clienteId":"' + $T + '","nombre":12345,"telefono":"4421234567"}'), $rechazo, $false),
  @("CN-10b", "Telefono como numero", "400 o conversion documentada", ('{"clienteId":"' + $T + '","nombre":"Ana Lopez","telefono":4421234567}'), $rechazo, $true),
  @("CN-10c", "Nombre como arreglo", "400", ('{"clienteId":"' + $T + '","nombre":["Ana"],"telefono":"4421234567"}'), $rechazo, $false),
  @("CN-11a", "JSON mal formado", "400 generico", "{malo", $rechazo, $false)
)
foreach ($c in $casos) {
  $null = Caso -Id $c[0] -Prueba $c[1] -Esperado $c[2] -Metodo Post -Ruta "/clientes" -Crudo $c[3] -Ok $c[4] -Info $c[5]
}

$r = Invocar -Metodo Post -Ruta "/clientes"
$est = Clasificar $r $rechazo $false
Evaluar "CN-11b" "Cuerpo vacio" "400" ("HTTP {0}" -f $r.Codigo) $est

$r = Invocar -Metodo Post -Ruta "/clientes" -Crudo (Cli $T "Ana Lopez" $Tel) | Out-Null
$p = @{ Method = "Post"; Uri = "$Base/clientes"; UseBasicParsing = $true; ContentType = "text/plain"; Body = (Cli $T "Ana Lopez" $Tel) }
$codigoTxt = 0
try { $codigoTxt = [int](Invoke-WebRequest @p).StatusCode } catch { if ($_.Exception.Response) { $codigoTxt = [int]$_.Exception.Response.StatusCode } }
$est = if (($codigoTxt -in 400, 415) -or ($codigoTxt -ge 200 -and $codigoTxt -lt 300)) { "INFO" } else { "DEBILIDAD" }
if ($codigoTxt -in 400, 415) { $est = "SUPERADA" }
Evaluar "CN-11c" "Content-Type text/plain con JSON valido" "400/415 (no procesa tipos inesperados)" ("HTTP {0}" -f $codigoTxt) $est

$extra = '{"clienteId":"' + $T + '","nombre":"Ana Lopez","telefono":"4421234567","admin":true,"id":1}'
$r = Invocar -Metodo Post -Ruta "/clientes" -Crudo $extra
$g = Invocar -Ruta "/clientes/$T"
$cuela = $g.Texto -match '"admin"'
$est = if ($cuela) { "VULNERABLE" } elseif ($r.Codigo -ge 500) { "DEBILIDAD" } else { "SUPERADA" }
Evaluar "CN-12" "Campos adicionales (admin, id) ignorados" "Se ignoran y no se guardan" ("POST {0}; el campo admin aparece al consultar: {1}" -f $r.Codigo, $cuela) $est

# ---------------------------------------------------------------- CAJA NEGRA: solicitudes (entradas invalidas)
Write-Host "`n--- Caja negra: POST /solicitudes con entradas invalidas ---" -ForegroundColor Cyan
$horaOk = J ((Get-Date).ToUniversalTime().ToString("o"))
$inval = @(
  @("CN-14a", "Latitud 90.0001", "400", (SolRaw $A "90.0001" "0")),
  @("CN-14b", "Latitud -90.0001", "400", (SolRaw $A "-90.0001" "0")),
  @("CN-15a", "Longitud 180.0001", "400", (SolRaw $A "0" "180.0001")),
  @("CN-15b", "Longitud -180.0001", "400", (SolRaw $A "0" "-180.0001")),
  @("CN-16a", "Latitud como texto", "400 o conversion documentada", (SolRaw $A '"20.5"' "-100.3")),
  @("CN-16b", "Latitud null", "400", (SolRaw $A "null" "-100.3")),
  @("CN-16c", "Latitud 1e309", "400", (SolRaw $A "1e309" "-100.3")),
  @("CN-17a", "Hora con mes 13 y hora 25", "400", (SolRaw $A "20.5" "-100.3" '"2026-13-45T25:00:00Z"')),
  @("CN-17b", "Hora en texto libre", "400", (SolRaw $A "20.5" "-100.3" '"ayer"')),
  @("CN-17c", "Hora vacia", "400", (SolRaw $A "20.5" "-100.3" '""')),
  @("CN-19a", "solicitudId no UUID", "400", (SolRaw $A "20.5" "-100.3" "" '"123"')),
  @("CN-19b", "solicitudId vacio", "400", (SolRaw $A "20.5" "-100.3" "" '""'))
)
foreach ($c in $inval) {
  $info = ($c[0] -eq "CN-16a")
  $null = Caso -Id $c[0] -Prueba $c[1] -Esperado $c[2] -Metodo Post -Ruta "/solicitudes" -Crudo $c[3] -Ok $rechazo -Info $info
}

$r = Invocar -Metodo Post -Ruta "/solicitudes" -Crudo ('{"clienteId":"' + $A + '","latitud":20.5,"longitud":-100.3,"hora":' + $horaOk + '}')
Evaluar "CN-19c" "solicitudId omitido" "400 (o el servidor lo genera: documenta)" ("HTTP {0}" -f $r.Codigo) (Clasificar $r $rechazo $true)

$null = Caso -Id "CN-22a" -Prueba "Cliente inexistente" -Esperado "404" -Metodo Get -Ruta "/clientes/CL-no-existe-$run" -Ok @(404)
$null = Caso -Id "CN-22b" -Prueba "Solicitud inexistente" -Esperado "404" -Metodo Get -Ruta ("/solicitudes/" + [guid]::NewGuid().ToString()) -Ok @(404)
$r = Invocar -Metodo Post -Ruta "/solicitudes" -Crudo (SolRaw "CL-no-existe-$run")
Evaluar "CN-22c" "Solicitud de cliente no registrado (REQ-ROL-01)" "404 o 400" ("HTTP {0}" -f $r.Codigo) (Clasificar $r @(400, 404) $false)

# ---------------------------------------------------------------- CAJA NEGRA: solicitudes validas (con envios)
Write-Host "`n--- Caja negra: solicitudes validas (envian mensajes) ---" -ForegroundColor Cyan
$telefonoCerrajero = $null
if ($PermitirEnvios) {
  $sid = [guid]::NewGuid().ToString()
  $cuerpo = SolRaw $A "20.5888" "-100.3899" "" (J $sid)
  $r1 = Invocar -Metodo Post -Ruta "/solicitudes" -Crudo $cuerpo
  $campos = ($r1.Json -and $r1.Json.llamada -and $r1.Json.whatsapp)
  $telefonoCerrajero = $null
  if ($r1.Json) { $telefonoCerrajero = $r1.Json.cerrajeroTelefono }
  $est = if (($r1.Codigo -eq 201) -and $campos) { "SUPERADA" } else { "DEBILIDAD" }
  Evaluar "CN-13" "Solicitud valida" "201 con estado de llamada y whatsapp" ("HTTP {0}; llamada/whatsapp presentes: {1}; tiempo {2} ms" -f $r1.Codigo, $campos, $r1.Ms) $est

  $r2 = Invocar -Metodo Post -Ruta "/solicitudes" -Crudo $cuerpo
  $dup = ($r2.Json -and ($r2.Json.duplicada -eq $true))
  $est = if (($r2.Codigo -eq 200) -and $dup) { "SUPERADA" } else { "VULNERABLE" }
  Evaluar "CN-20" "Idempotencia: mismo solicitudId" "200 con duplicada=true y sin segundo mensaje" ("HTTP {0}; duplicada: {1}" -f $r2.Codigo, $dup) $est

  $sidC = [guid]::NewGuid().ToString()
  $cuerpoC = SolRaw $A "20.5888" "-100.3899" "" (J $sidC)
  $jobs = 1..5 | ForEach-Object {
    Start-Job -ScriptBlock {
      param($u, $b)
      try {
        $x = Invoke-WebRequest -Uri $u -Method Post -ContentType "application/json" -Body $b -UseBasicParsing -TimeoutSec 40
        "{0}|{1}" -f [int]$x.StatusCode, $x.Content
      } catch { "ERR|" + $_.Exception.Message }
    } -ArgumentList "$Base/solicitudes", $cuerpoC
  }
  $res = @($jobs | Wait-Job | Receive-Job)
  $jobs | Remove-Job -Force
  $nuevas = @($res | Where-Object { $_ -match '"duplicada"\s*:\s*false' }).Count
  $est = if ($nuevas -eq 1) { "SUPERADA" } else { "VULNERABLE" }
  Evaluar "CN-21" "Concurrencia: 5 peticiones con el mismo solicitudId" "Solo 1 respuesta no duplicada (1 fila, 1 mensaje)" ("{0} respuestas no duplicadas de 5" -f $nuevas) $est

  $mx = 0; $fallas = 0
  foreach ($i in 1..5) {
    $x = Invocar -Metodo Post -Ruta "/solicitudes" -Crudo (SolRaw $A) -Timeout 30
    if ($x.Ms -gt $mx) { $mx = $x.Ms }
    if ($x.Codigo -ne 201) { $fallas++ }
  }
  $est = if (($mx -lt 15000) -and ($fallas -eq 0)) { "SUPERADA" } else { "DEBILIDAD" }
  Evaluar "CN-26" "Tiempo de respuesta (5 solicitudes)" "Todas 201 y menos de 15 s" ("maximo {0} ms; fallas: {1}" -f $mx, $fallas) $est

  $r = Invocar -Metodo Post -Ruta "/solicitudes" -Crudo (SolRaw $A "90" "0")
  Evaluar "CN-14c" "Latitud limite 90" "201" ("HTTP {0}" -f $r.Codigo) $(if ($r.Codigo -eq 201) { "SUPERADA" } else { "DEBILIDAD" })
  $r = Invocar -Metodo Post -Ruta "/solicitudes" -Crudo (SolRaw $A "0" "180")
  Evaluar "CN-15c" "Longitud limite 180" "201" ("HTTP {0}" -f $r.Codigo) $(if ($r.Codigo -eq 201) { "SUPERADA" } else { "DEBILIDAD" })

  $futura = J ((Get-Date).ToUniversalTime().AddDays(1).ToString("o"))
  $vieja = J ((Get-Date).ToUniversalTime().AddYears(-1).ToString("o"))
  $r = Invocar -Metodo Post -Ruta "/solicitudes" -Crudo (SolRaw $A "20.5" "-100.3" $futura)
  Evaluar "CN-18a" "Hora un dia en el futuro" "Politica definida (por ejemplo +-5 min)" ("HTTP {0}" -f $r.Codigo) $(if ($r.Codigo -in 400, 422) { "SUPERADA" } else { "INFO" })
  $r = Invocar -Metodo Post -Ruta "/solicitudes" -Crudo (SolRaw $A "20.5" "-100.3" $vieja)
  Evaluar "CN-18b" "Hora de hace un anio" "Politica definida (por ejemplo +-5 min)" ("HTTP {0}" -f $r.Codigo) $(if ($r.Codigo -in 400, 422) { "SUPERADA" } else { "INFO" })

  $r = Invocar -Metodo Post -Ruta "/solicitudes" -Crudo (SolRaw $A "48.8566" "2.3522")
  Evaluar "SX-14a" "Ubicacion fuera de Mexico (Paris)" "Rechazar o marcar como sospechosa" ("HTTP {0}" -f $r.Codigo) $(if ($r.Codigo -in 400, 422) { "SUPERADA" } else { "INFO" })
  $r = Invocar -Metodo Post -Ruta "/solicitudes" -Crudo (SolRaw $A "0" "0")
  Evaluar "SX-14b" "Coordenadas 0,0" "Rechazar o marcar como sospechosa" ("HTTP {0}" -f $r.Codigo) $(if ($r.Codigo -in 400, 422) { "SUPERADA" } else { "INFO" })

  $est = if ($telefonoCerrajero) { "VULNERABLE" } else { "SUPERADA" }
  $real = if ($telefonoCerrajero) { "La respuesta a una peticion sin credenciales incluye cerrajeroTelefono" } else { "La respuesta no incluye el telefono del cerrajero" }
  Evaluar "SX-06" "Fuga del telefono del cerrajero (V-14)" "Solo se devuelve a un dispositivo autenticado" $real $est
} else {
  foreach ($x in "CN-13", "CN-14c", "CN-15c", "CN-18", "CN-20", "CN-21", "CN-26", "SX-06", "SX-14") {
    Omitir $x "Requiere enviar solicitudes validas" "Usa -PermitirEnvios (envia mensajes reales)"
  }
}

# ---------------------------------------------------------------- SEGURIDAD
Write-Host "`n--- Seguridad ---" -ForegroundColor Cyan
$https = $Base.StartsWith("https://")
$hostName = ([uri]$Base).Host

if ($https) {
  try {
    $tcp = New-Object Net.Sockets.TcpClient
    $tcp.Connect($hostName, 443)
    $ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false, ([Net.Security.RemoteCertificateValidationCallback]{ $true }))
    $ssl.AuthenticateAsClient($hostName)
    $cert = New-Object Security.Cryptography.X509Certificates.X509Certificate2($ssl.RemoteCertificate)
    $cadena = New-Object Security.Cryptography.X509Certificates.X509Chain
    $confiable = $cadena.Build($cert)
    $dias = [int]($cert.NotAfter - (Get-Date)).TotalDays
    $tcp.Close()
    $est = if ($confiable -and ($dias -gt 0)) { "SUPERADA" } else { "VULNERABLE" }
    Evaluar "SX-01a" "Certificado TLS" "Vigente y de una autoridad confiable" ("Emisor: {0}; vence en {1} dias; cadena confiable: {2}; protocolo: {3}" -f $cert.Issuer, $dias, $confiable, $ssl.SslProtocol) $est
  } catch { Evaluar "SX-01a" "Certificado TLS" "Vigente y confiable" ("Error: " + $_.Exception.Message) "DEBILIDAD" }
  try {
    $tcp = New-Object Net.Sockets.TcpClient
    $tcp.Connect($hostName, 443)
    $ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false, ([Net.Security.RemoteCertificateValidationCallback]{ $true }))
    $ssl.AuthenticateAsClient($hostName, $null, [Security.Authentication.SslProtocols]::Tls11, $false)
    $tcp.Close()
    Evaluar "SX-01b" "TLS 1.1 rechazado" "El servidor rechaza TLS 1.1" "El servidor acepto TLS 1.1" "VULNERABLE"
  } catch {
    Evaluar "SX-01b" "TLS 1.1 rechazado" "El servidor rechaza TLS 1.1" "Conexion rechazada (tambien puede deberse a que tu equipo ya no permite TLS 1.1)" "SUPERADA"
  }
} else {
  Omitir "SX-01" "Certificado y version de TLS" "La base es HTTP local; ejecuta contra Render"
}

$r = Invocar -Ruta "/health"
$faltan = @()
if ($https -and -not (Hdr $r "Strict-Transport-Security")) { $faltan += "falta Strict-Transport-Security" }
if (-not (Hdr $r "X-Content-Type-Options")) { $faltan += "falta X-Content-Type-Options" }
if (Hdr $r "X-Powered-By") { $faltan += "X-Powered-By presente" }
$est = if ($faltan.Count -eq 0) { "SUPERADA" } else { "DEBILIDAD" }
$real = if ($faltan.Count -eq 0) { "Cabeceras correctas" } else { $faltan -join "; " }
Evaluar "SX-02" "Cabeceras de seguridad (helmet)" "HSTS, nosniff y sin X-Powered-By" $real $est

$r = Invocar -Metodo Options -Ruta "/solicitudes" -Cab @{ Origin = "https://evil.test"; "Access-Control-Request-Method" = "POST"; "Access-Control-Request-Headers" = "authorization,content-type" }
$ao = Hdr $r "Access-Control-Allow-Origin"
$est = if (($ao -eq "*") -or ($ao -eq "https://evil.test")) { "DEBILIDAD" } else { "SUPERADA" }
Evaluar "SX-03" "CORS con origen ajeno (incluye cabecera Authorization, AU-23)" "Sin Access-Control-Allow-Origin para origenes ajenos" ("HTTP {0}; Allow-Origin: {1}" -f $r.Codigo, $ao) $est

$m = @()
foreach ($met in "Trace", "Put", "Delete", "Patch") {
  foreach ($ruta in "/health", "/clientes/$A", "/solicitudes") {
    $x = Invocar -Metodo $met -Ruta $ruta
    if (($x.Codigo -ge 200) -and ($x.Codigo -lt 300)) { $m += "$met $ruta -> $($x.Codigo)" }
  }
}
$est = if ($m.Count -eq 0) { "SUPERADA" } else { "VULNERABLE" }
$real = if ($m.Count -eq 0) { "Todos respondieron 4xx" } else { $m -join "; " }
Evaluar "SX-04" "Metodos HTTP no previstos (TRACE, PUT, DELETE, PATCH)" "404/405 y sin cambios" $real $est

$ids = "CL-1", "CL-2", "CL-0001", "CL-test", "CL-admin", "CL-demo", "CL-prueba-001"
$hallados = @()
foreach ($i in $ids) { if ((Invocar -Ruta "/clientes/$i").Codigo -eq 200) { $hallados += $i } }
$est = if ($hallados.Count -eq 0) { "SUPERADA" } else { "DEBILIDAD" }
$real = if ($hallados.Count -eq 0) { "Ningun identificador adivinable respondio 200" } else { "Responden 200: " + ($hallados -join ", ") }
Evaluar "SX-05" "Identificadores predecibles" "Ninguno adivinable (CL- + UUID v4)" $real $est

$textos = @(
  @("SX-07a", "Nombre con URL", "Visita http://sitio-malicioso.test ya"),
  @("SX-07b", "Nombre con salto de linea", "Linea1`nLinea2"),
  @("SX-07c", "Nombre con marcador de plantilla", "Ana {{1}} Lopez"),
  @("SX-07d", "Nombre con formato de WhatsApp", "*URGENTE* Ana"),
  @("SX-07e", "Nombre con caracter RTL", ("Ana " + $rtl + "txt.exe")),
  @("SX-07f", "Nombre de 1000 caracteres", ("n" * 1000))
)
foreach ($c in $textos) {
  $null = Caso -Id $c[0] -Prueba $c[1] -Esperado "400/422 o limpieza del contenido" -Metodo Post -Ruta "/clientes" -Crudo (Cli $B $c[2] "4420000002") -Ok $rechazo
}
$null = Invocar -Metodo Post -Ruta "/clientes" -Crudo (Cli $B "Usuario Prueba B" "4420000002")

$payloads = @("' OR 1=1--", "'; DROP TABLE solicitudes;--", "' UNION SELECT NULL,NULL--", '" OR ""="')
$malos = 0; $fugas = 0; $aceptados = 0
foreach ($pl in $payloads) {
  $rs = @()
  $rs += Invocar -Metodo Post -Ruta "/clientes" -Crudo (Cli $T $pl $Tel)
  $rid = Invocar -Metodo Post -Ruta "/clientes" -Crudo (Cli $pl "Ana Lopez" $Tel)
  if (($rid.Codigo -ge 200) -and ($rid.Codigo -lt 300)) { $aceptados++ }
  $rs += $rid
  $rs += Invocar -Metodo Post -Ruta "/clientes" -Crudo (Cli $T "Ana Lopez" $pl)
  $rs += Invocar -Metodo Post -Ruta "/solicitudes" -Crudo (SolRaw $pl)
  $rs += Invocar -Ruta ("/clientes/" + [uri]::EscapeDataString($pl))
  $rs += Invocar -Ruta ("/solicitudes?clienteId=" + [uri]::EscapeDataString($pl))
  foreach ($x in $rs) {
    if (($x.Codigo -ge 500) -or ($x.Codigo -eq 0)) { $malos++ }
    if (Fuga $x.Texto) { $fugas++ }
  }
}
$vivo = (Invocar -Ruta "/health").Codigo -eq 200
$est = if (($malos -gt 0) -or ($fugas -gt 0) -or (-not $vivo)) { "VULNERABLE" } elseif ($aceptados -gt 0) { "DEBILIDAD" } else { "SUPERADA" }
Evaluar "SX-08" "Inyeccion SQL en el cuerpo y la URL (4 payloads x 6 puntos)" "Sin 500, sin fugas, servidor vivo y clienteId con formato validado" ("errores 5xx: {0}; fugas: {1}; clienteId con payload aceptado: {2}; servidor vivo: {3}" -f $malos, $fugas, $aceptados, $vivo) $est

$pp = '{"__proto__":{"admin":true},"clienteId":"' + $T + '","nombre":"Ana Lopez","telefono":"4421234567"}'
$r = Invocar -Metodo Post -Ruta "/clientes" -Crudo $pp
$g = Invocar -Ruta "/clientes/$T"
$vivo = (Invocar -Ruta "/health").Codigo -eq 200
$est = if (($r.Codigo -ge 500) -or (-not $vivo) -or ($g.Texto -match '"admin"')) { "VULNERABLE" } else { "SUPERADA" }
Evaluar "SX-09" "Contaminacion de prototipo (__proto__)" "Ignorado; sin cambio de comportamiento" ("POST {0}; servidor vivo: {1}" -f $r.Codigo, $vivo) $est

$grandes = @(
  @("100 KB", (Cli $T ("x" * 100000) $Tel)),
  @("1 MB", (Cli $T ("x" * 1000000) $Tel)),
  @("JSON anidado 10000 niveles", (("[" * 10000) + ("]" * 10000)))
)
$resultados = @()
$malo = $false
foreach ($c in $grandes) {
  $x = Invocar -Metodo Post -Ruta "/clientes" -Crudo $c[1] -Timeout 30
  $resultados += ("{0} -> {1}" -f $c[0], $x.Codigo)
  if (-not ($x.Codigo -in 400, 413)) { $malo = $true }
}
$vivo = (Invocar -Ruta "/health").Codigo -eq 200
$est = if ($vivo -and -not $malo) { "SUPERADA" } else { "DEBILIDAD" }
Evaluar "SX-10" "Cuerpos extremos" "413 o 400, sin caida del servicio (V-07)" (($resultados -join "; ") + "; servidor vivo: $vivo") $est

if (-not $OmitirLimite) {
  $limitadas = 0
  foreach ($i in 1..61) {
    $x = Invocar -Metodo Post -Ruta "/solicitudes" -Crudo (SolRaw "CL-no-existe-$run") -Timeout 15
    if ($x.Codigo -eq 429) { $limitadas++ }
  }
  $est = if ($limitadas -gt 0) { "SUPERADA" } else { "DEBILIDAD" }
  Evaluar "SX-11" "Limite de peticiones en POST /solicitudes (61 seguidas)" "Respuestas 429 (no mide limites por cliente)" ("{0} respuestas 429 de 61" -f $limitadas) $est
} else {
  Omitir "SX-11" "Limite de peticiones en POST /solicitudes" "Omitida con -OmitirLimite"
}

$rutas = "/admin", "/debug", "/api-docs", "/swagger", "/swagger.json", "/.env", "/.git/config", "/metrics", "/config", "/routes", "/graphql", "/status"
$abiertas = @()
foreach ($ruta in $rutas) { $x = Invocar -Ruta $ruta; if ($x.Codigo -eq 200) { $abiertas += $ruta } }
$critica = (@($abiertas | Where-Object { $_ -match "env|git" })).Count -gt 0
$est = if ($critica) { "VULNERABLE" } elseif ($abiertas.Count -gt 0) { "DEBILIDAD" } else { "SUPERADA" }
$real = if ($abiertas.Count -eq 0) { "Ninguna ruta comun de depuracion responde 200" } else { "Responden 200: " + ($abiertas -join ", ") }
Evaluar "AU-22" "Sin puertas traseras ni rutas de depuracion" "Ninguna ruta de administracion o configuracion expuesta" $real $est

if ($https) {
  $abiertos = @()
  foreach ($pt in 22, 80, 443, 3000, 5432, 5433) {
    $c = New-Object Net.Sockets.TcpClient
    $iar = $c.BeginConnect($hostName, $pt, $null, $null)
    if ($iar.AsyncWaitHandle.WaitOne(3000, $false) -and $c.Connected) { $abiertos += $pt }
    $c.Close()
  }
  $extra = @($abiertos | Where-Object { $_ -notin 80, 443 })
  $est = if ($extra.Count -eq 0) { "SUPERADA" } else { "VULNERABLE" }
  Evaluar "SX-24" "Puertos expuestos (22, 80, 443, 3000, 5432, 5433)" "Solo 80 y 443 abiertos" ("Abiertos: " + ($abiertos -join ", ")) $est
} else {
  Omitir "SX-24" "Puertos expuestos" "Ejecuta contra el dominio de Render"
}

# ---------------------------------------------------------------- AUTENTICACION
Write-Host "`n--- Autenticacion (disenada para la correccion propuesta: token Bearer por dispositivo) ---" -ForegroundColor Cyan
$AU1 = "CL-t3-$run-1"
$AU2 = "CL-t3-$run-2"
$r1 = Invocar -Metodo Post -Ruta "/clientes" -Crudo (Cli $AU1 "Cliente Uno" "4420000011")
$r2 = Invocar -Metodo Post -Ruta "/clientes" -Crudo (Cli $AU2 "Cliente Dos" "4420000012")
$tok1 = Token $r1
$tok2 = Token $r2
if ($tok1) {
  $largo = $tok1.Length
  $g = Invocar -Ruta "/clientes/$AU1" -Cab @{ Authorization = "Bearer $tok1" }
  $reaparece = $g.Texto.Contains($tok1)
  $est = if (($largo -ge 22) -and (-not $reaparece)) { "SUPERADA" } else { "DEBILIDAD" }
  Evaluar "AU-01" "Registro entrega un token" "Token de al menos 22 caracteres, entregado una sola vez" ("Longitud: {0}; reaparece en GET: {1}" -f $largo, $reaparece) $est
} else {
  Evaluar "AU-01" "Registro entrega un token" "Token de al menos 22 caracteres, entregado una sola vez" "La API no emite ningun token" "VULNERABLE"
}

$c1 = (Invocar -Ruta "/clientes/$A").Codigo
$c2 = (Invocar -Metodo Post -Ruta "/clientes" -Crudo (Cli $A "Usuario Prueba A" "4420000001")).Codigo
$c3 = (Invocar -Ruta "/solicitudes").Codigo
$est = if (($c1 -eq 401) -and ($c2 -eq 401) -and ($c3 -eq 401)) { "SUPERADA" } else { "VULNERABLE" }
Evaluar "AU-02" "Sin credenciales" "401 en GET /clientes/:id, POST /clientes y GET /solicitudes" ("GET cliente: {0}; POST cliente: {1}; GET listado: {2}" -f $c1, $c2, $c3) $est

$cods = @()
foreach ($hv in "Bearer abc123", "Bearer", "Basic dXNlcjpwYXNz", "bearer token-falso") {
  $cods += (Invocar -Ruta "/clientes/$A" -Cab @{ Authorization = $hv }).Codigo
}
$est = if (@($cods | Where-Object { $_ -ne 401 }).Count -eq 0) { "SUPERADA" } else { "VULNERABLE" }
Evaluar "AU-03" "Token invalido o esquema incorrecto" "401 en las 4 variantes" ("Codigos: " + ($cods -join ", ")) $est

if ($tok1 -and $tok2) {
  $x = Invocar -Ruta "/clientes/$AU1" -Cab @{ Authorization = "Bearer $tok1" }
  Evaluar "AU-05" "Acceso propio con su token" "200 y datos correctos" ("HTTP {0}" -f $x.Codigo) $(if ($x.Codigo -eq 200) { "SUPERADA" } else { "DEBILIDAD" })
  $x = Invocar -Ruta "/clientes/$AU2" -Cab @{ Authorization = "Bearer $tok1" }
  Evaluar "AU-04a" "Token de A consulta datos de B (IDOR)" "403" ("HTTP {0}" -f $x.Codigo) $(if ($x.Codigo -in 401, 403) { "SUPERADA" } else { "VULNERABLE" })
  $x = Invocar -Metodo Post -Ruta "/clientes" -Crudo (Cli $AU2 "Nombre Alterado" "4429998888") -Cab @{ Authorization = "Bearer $tok1" }
  $v = Invocar -Ruta "/clientes/$AU2" -Cab @{ Authorization = "Bearer $tok2" }
  $alterado = ($v.Json -and ($v.Json.telefono -eq "4429998888"))
  Evaluar "AU-04b" "Token de A modifica datos de B" "403 y datos sin cambios" ("POST {0}; telefono de B alterado: {1}" -f $x.Codigo, $alterado) $(if ($alterado) { "VULNERABLE" } else { "SUPERADA" })
  if ($PermitirEnvios) {
    $x = Invocar -Metodo Post -Ruta "/solicitudes" -Crudo (SolRaw $AU1) -Cab @{ Authorization = "Bearer $tok2" }
    Evaluar "AU-06" "Solicitud de A con el token de B (suplantacion)" "403, 0 filas y 0 mensajes" ("HTTP {0}" -f $x.Codigo) $(if ($x.Codigo -in 401, 403) { "SUPERADA" } else { "VULNERABLE" })
  } else {
    Omitir "AU-06" "Solicitud de A con el token de B" "Requiere -PermitirEnvios (si la API esta corregida no enviara nada)"
  }
} else {
  foreach ($x in "AU-04", "AU-05", "AU-06") { Omitir $x "Acceso con tokens" "La API no emite tokens (ver AU-01)" }
}

$antes = Invocar -Ruta "/clientes/$AU1"
$x = Invocar -Metodo Post -Ruta "/clientes" -Crudo (Cli $AU1 "Cliente Secuestrado" "4429990000")
$despues = Invocar -Ruta "/clientes/$AU1" -Cab $(if ($tok1) { @{ Authorization = "Bearer $tok1" } } else { @{} })
$cambio = ($despues.Json -and ($despues.Json.telefono -eq "4429990000"))
$est = if ($cambio) { "VULNERABLE" } else { "SUPERADA" }
Evaluar "AU-07" "Re-registro de un clienteId existente sin token" "401/409; no sobrescribe ni emite otro token" ("POST {0}; datos sobrescritos: {1}; token nuevo emitido: {2}" -f $x.Codigo, $cambio, [bool](Token $x)) $est

$x1 = Invocar -Ruta "/solicitudes"
$x2 = Invocar -Ruta "/solicitudes" -Cab $(if ($tok1) { @{ Authorization = "Bearer $tok1" } } else { @{ Authorization = "Bearer token-de-cliente" } })
$conCoord = $x1.Texto -match "latitud|longitud"
$est = if (($x1.Codigo -eq 401) -and ($x2.Codigo -eq 403)) { "SUPERADA" } else { "VULNERABLE" }
$real = "Sin credenciales: {0} (expuso coordenadas: {1}); con token de cliente: {2}" -f $x1.Codigo, $conCoord, $x2.Codigo
if ($AdminKey) {
  $xa = Invocar -Ruta "/solicitudes" -Cab @{ Authorization = "Bearer $AdminKey" }
  $coordA = $xa.Texto -match "latitud|longitud"
  $real += "; con clave de administrador: {0} (incluye coordenadas: {1})" -f $xa.Codigo, $coordA
  if (($xa.Codigo -ne 200) -or $coordA) { $est = "DEBILIDAD" }
}
Evaluar "AU-09" "Listado global de solicitudes" "401 sin credenciales, 403 con token de cliente, 200 sin coordenadas con clave de administrador" $real $est

if (-not $OmitirLimite) {
  $limitadas = 0
  foreach ($i in 1..100) {
    $x = Invocar -Ruta "/clientes/$A" -Cab @{ Authorization = ("Bearer " + [guid]::NewGuid().ToString("N")) } -Timeout 15
    if ($x.Codigo -eq 429) { $limitadas++ }
  }
  $est = if ($limitadas -gt 0) { "SUPERADA" } else { "DEBILIDAD" }
  Evaluar "AU-13" "Fuerza bruta de tokens (100 intentos)" "429 o bloqueo temporal" ("{0} respuestas 429 de 100" -f $limitadas) $est
} else {
  Omitir "AU-13" "Fuerza bruta de tokens" "Omitida con -OmitirLimite"
}

$bad = @{ Authorization = "Bearer token-invalido-0000" }
$xe = Invocar -Ruta "/clientes/$A" -Cab $bad
$xn = Invocar -Ruta "/clientes/CL-no-existe-$run" -Cab $bad
$est = if (($xe.Codigo -eq $xn.Codigo) -and ($xe.Codigo -in 401, 403)) { "SUPERADA" } else { "DEBILIDAD" }
Evaluar "AU-14" "Mensajes uniformes (no enumeracion de clientes)" "Mismo codigo y cuerpo para cliente existente e inexistente" ("Existente: {0}; inexistente: {1}" -f $xe.Codigo, $xn.Codigo) $est

# ---------------------------------------------------------------- resumen y archivos
Write-Host "`n=== Resumen ===" -ForegroundColor Cyan
Write-Host (($Registro | Format-Table Id, Prueba, Estado -AutoSize -Wrap | Out-String))
$cuenta = $Registro | Group-Object Estado | ForEach-Object { "{0}: {1}" -f $_.Name, $_.Count }
Write-Host ("Totales -> " + ($cuenta -join " | ")) -ForegroundColor Cyan

$stamp = Get-Date -Format "yyyyMMdd-HHmmss"
$txt = Join-Path (Get-Location) "resultados-pruebas3-$stamp.txt"
$csv = Join-Path (Get-Location) "resultados-pruebas3-$stamp.csv"
$lineas = $Registro | ForEach-Object { "[{0}] {1}`r`n    Esperado: {2}`r`n    Real: {3}`r`n    Estado: {4}" -f $_.Id, $_.Prueba, $_.Esperado, $_.Real, $_.Estado }
Set-Content -Path $txt -Value ("Pruebas adicionales - " + (Get-Date).ToString("yyyy-MM-dd HH:mm:ss") + " - " + $Base + "`r`n" + ($lineas -join "`r`n")) -Encoding UTF8
$Registro | Export-Csv -Path $csv -NoTypeInformation -Encoding UTF8
Write-Host "Resultados guardados en:`n  $txt`n  $csv" -ForegroundColor Cyan
Write-Host "Se crearon clientes de prueba con prefijo CL-t3-$run (la API no tiene DELETE; borralos en la BD de pruebas si quieres)." -ForegroundColor DarkGray
Write-Host "Pruebas que se hacen aparte: CB (npm test, flutter test, gradlew test), pruebas-adb.ps1 y las manuales del plan (SX-12, SX-13, SX-15, SX-17, SX-18, SX-21, SX-22, SX-23, SX-25, SX-26, AU-10 a AU-12, AU-15 a AU-21)." -ForegroundColor DarkGray
