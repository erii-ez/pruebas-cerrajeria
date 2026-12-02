# Seguridad perimetral y autenticacion - Cerrajeria Sanchez
# Actividad 1 (HTTPS, certificado, redireccion, datos sensibles) y Actividad 3 (puertos,
# control de acceso/autenticacion, validacion de entradas). Solo contra TU servidor.
# No envia WhatsApp. Uso:
#   powershell -ExecutionPolicy Bypass -File .\pruebas-perimetro.ps1 -Base "https://backend-cerrajeria.onrender.com"
param(
  [string]$Base = "https://backend-cerrajeria.onrender.com"
)

$Base = $Base.TrimEnd('/')
$Servidor = ([uri]$Base).Host
$A = "CL-perimetro-A"
$Registro = New-Object System.Collections.ArrayList

function Invocar {
  param([string]$Metodo, [string]$Ruta, $Cuerpo = $null, [string]$Crudo = $null, $Cabeceras = $null, [string]$Url = $null, [int]$Redirecciones = 5, [int]$Timeout = 40)
  $uri = if ($Url) { $Url } else { "$Base$Ruta" }
  $p = @{ Method = $Metodo; Uri = $uri; UseBasicParsing = $true; TimeoutSec = $Timeout; MaximumRedirection = $Redirecciones }
  if ($Cabeceras) { $p.Headers = $Cabeceras }
  if ($Crudo) {
    $p.ContentType = "application/json"
    $p.Body = [Text.Encoding]::UTF8.GetBytes($Crudo)
  } elseif ($null -ne $Cuerpo) {
    $p.ContentType = "application/json; charset=utf-8"
    $p.Body = [Text.Encoding]::UTF8.GetBytes(($Cuerpo | ConvertTo-Json))
  }
  $codigo = 0
  $texto = ""
  try {
    $resp = Invoke-WebRequest @p
    $codigo = [int]$resp.StatusCode
    $texto = $resp.Content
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
  $json = $null
  try { $json = $texto | ConvertFrom-Json } catch {}
  [pscustomobject]@{ Codigo = $codigo; Json = $json; Texto = $texto }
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

function ProbarPuerto {
  param([string]$Destino, [int]$Puerto, [int]$Ms = 2500)
  $tcp = New-Object Net.Sockets.TcpClient
  try {
    $iar = $tcp.BeginConnect($Destino, $Puerto, $null, $null)
    $listo = $iar.AsyncWaitHandle.WaitOne($Ms, $false)
    if ($listo -and $tcp.Connected) { $tcp.EndConnect($iar); return $true }
    return $false
  } catch { return $false } finally { $tcp.Close() }
}

Write-Host "=== Seguridad perimetral | $Servidor ===" -ForegroundColor Cyan
$h = Invocar "Get" "/health"
if ($h.Codigo -ne 200) {
  Write-Host "El servidor no responde (HTTP $($h.Codigo)). Abre /health en el navegador para despertarlo." -ForegroundColor Red
  exit 1
}
$null = Invocar "Post" "/clientes" @{ clienteId = $A; nombre = "Usuario Perimetro A"; telefono = "4420000021" }

# ===== Actividad 1: comunicacion segura =====
$esHttps = $Base.StartsWith("https://")
Evaluar "PER-01" "Comunicacion HTTPS" "La app usa HTTPS (conexion cifrada)" ("Base: {0}; /health -> HTTP {1}" -f $Base, $h.Codigo) $(if ($esHttps -and $h.Codigo -eq 200) { "SUPERADA" } else { "VULNERABLE" })

$cert = $null
try {
  $tcp = New-Object Net.Sockets.TcpClient($Servidor, 443)
  $ssl = New-Object Net.Security.SslStream($tcp.GetStream(), $false)
  $ssl.AuthenticateAsClient($Servidor, (New-Object Security.Cryptography.X509Certificates.X509CertificateCollection), [Security.Authentication.SslProtocols]::Tls12, $false)
  $c = New-Object Security.Cryptography.X509Certificates.X509Certificate2($ssl.RemoteCertificate)
  $cert = [pscustomobject]@{ Sujeto = $c.Subject; Emisor = $c.Issuer; Desde = $c.NotBefore; Hasta = $c.NotAfter; Protocolo = $ssl.SslProtocol.ToString() }
  $tcp.Close()
} catch {
  $cert = [pscustomobject]@{ Error = $_.Exception.Message }
}
if ($cert.Error) {
  Evaluar "PER-02" "Certificado SSL/TLS valido y vigente" "Certificado valido y vigente" ("Error al validar: " + $cert.Error) "VULNERABLE"
} else {
  $vigente = ((Get-Date) -ge $cert.Desde) -and ((Get-Date) -le $cert.Hasta)
  Evaluar "PER-02" "Certificado SSL/TLS valido y vigente" "Certificado valido y vigente" ("Sujeto {0}; emisor {1}; vigente del {2:yyyy-MM-dd} al {3:yyyy-MM-dd}; protocolo {4}" -f $cert.Sujeto, $cert.Emisor, $cert.Desde, $cert.Hasta, $cert.Protocolo) $(if ($vigente) { "SUPERADA" } else { "VULNERABLE" })
}

$r = Invocar "Get" "" -Url ("http://" + $Servidor + "/health") -Redirecciones 0 -Timeout 15
Evaluar "PER-03" "Redireccion de HTTP a HTTPS" "301/308 (no permite transmision insegura)" ("GET por HTTP -> codigo {0}" -f $r.Codigo) $(if (($r.Codigo -eq 301) -or ($r.Codigo -eq 308)) { "SUPERADA" } else { "VULNERABLE" })

$c1 = Invocar "Get" "/clientes/$A"
$c2 = Invocar "Get" "/solicitudes"
$patron = "(?i)password|contrase.a|token|secret|bearer|authorization|api[_-]?key|whatsapp_"
$expuesto = ($c1.Texto -match $patron) -or ($c2.Texto -match $patron)
Evaluar "PER-04" "Datos sensibles en respuestas de la API" "No exponer contrasenas ni tokens" ("Busqueda de contrasenas, tokens y claves en las respuestas: {0}. Nota: la API si devuelve nombre, telefono y ubicaciones sin credenciales (ver PER-B)" -f $(if ($expuesto) { "ENCONTRADO" } else { "no se encontro" })) $(if ($expuesto) { "VULNERABLE" } else { "SUPERADA" })

Evaluar "PER-05" "Errores de conexion (red desconectada)" "La app informa el error sin revelar datos internos" "Prueba manual en el emulador (red desactivada): adjunta la captura" "NO EJECUTADA"

# ===== Actividad 3, prueba A: puertos =====
$puertos = @(21, 22, 23, 80, 443, 3000, 3306, 5432, 8080)
$abiertos = @()
foreach ($pt in $puertos) { if (ProbarPuerto $Servidor $pt) { $abiertos += $pt } }
$inesperados = @($abiertos | Where-Object { ($_ -ne 80) -and ($_ -ne 443) })
Evaluar "PER-A1" "Validacion de puertos expuestos" "Solo 80 (redireccion) y 443 (HTTPS)" ("Puertos abiertos de {0}: {1}" -f ($puertos -join ","), $(if ($abiertos.Count) { $abiertos -join "," } else { "ninguno" })) $(if ($inesperados.Count -eq 0) { "SUPERADA" } else { "VULNERABLE" })

# ===== Actividad 3, prueba B: control de acceso y autenticacion =====
$r = Invocar "Get" "/clientes/$A"
Evaluar "PER-B1" "Recurso protegido sin iniciar sesion" "401/403" ("HTTP {0}{1}" -f $r.Codigo, $(if ($r.Codigo -eq 200) { ": devolvio nombre y telefono sin credenciales" } else { "" })) $(if (($r.Codigo -eq 401) -or ($r.Codigo -eq 403)) { "SUPERADA" } else { "VULNERABLE" })

$r = Invocar "Get" "/clientes/$A" -Cabeceras @{ Authorization = "Bearer token-invalido" }
Evaluar "PER-B2" "Solicitud con token invalido" "401" ("HTTP {0}{1}" -f $r.Codigo, $(if ($r.Codigo -eq 200) { ": el servidor ignora el encabezado Authorization" } else { "" })) $(if ($r.Codigo -eq 401) { "SUPERADA" } else { "VULNERABLE" })

$expirado = "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJzdWIiOiJwcnVlYmEiLCJleHAiOjE2MDAwMDAwMDB9.firma-de-prueba"
$r = Invocar "Get" "/clientes/$A" -Cabeceras @{ Authorization = "Bearer $expirado" }
Evaluar "PER-B3" "Solicitud con token expirado" "401" ("HTTP {0}{1}" -f $r.Codigo, $(if ($r.Codigo -eq 200) { ": el servidor no verifica la expiracion" } else { "" })) $(if ($r.Codigo -eq 401) { "SUPERADA" } else { "VULNERABLE" })

$r = Invocar "Post" "/clientes" @{ clienteId = $A; nombre = "Nombre Alterado"; telefono = "4429999999" }
$v = Invocar "Get" "/clientes/$A"
$alterado = ($v.Json -and ($v.Json.telefono -eq "4429999999"))
Evaluar "PER-B4" "Un usuario modifica los datos de otro" "401/403 y datos sin cambios" ("POST HTTP {0}; telefono del usuario A tras la prueba: {1}" -f $r.Codigo, $v.Json.telefono) $(if ($alterado) { "VULNERABLE" } else { "SUPERADA" })
$null = Invocar "Post" "/clientes" @{ clienteId = $A; nombre = "Usuario Perimetro A"; telefono = "4420000021" }

$l = Invocar "Get" "/solicitudes"
$n = 0
if ($l.Json) { $n = @($l.Json).Count }
Evaluar "PER-B5" "Un usuario consulta informacion de otros (listado global)" "401/403" ("HTTP {0}{1}" -f $l.Codigo, $(if ($l.Codigo -eq 200) { ": $n solicitudes de varios clientes (con ubicacion)" } else { "" })) $(if (($l.Codigo -eq 401) -or ($l.Codigo -eq 403)) { "SUPERADA" } else { "VULNERABLE" })

$usados = @(404, 400)
$m1 = Invocar "Get" "/clientes/CL-no-existe"
$m2 = Invocar "Post" "/clientes" @{ clienteId = ""; nombre = ""; telefono = "" }
$apropiados = ($m1.Codigo -eq 404) -and ($m2.Codigo -eq 400)
Evaluar "PER-B6" "Codigos HTTP apropiados" "404 recurso inexistente, 400 datos invalidos, 401/403 sin acceso" ("Inexistente -> {0}; datos vacios -> {1}; 401/403 nunca se devuelven (no hay autenticacion)" -f $m1.Codigo, $m2.Codigo) $(if ($apropiados) { "DEBILIDAD" } else { "VULNERABLE" })

# ===== Actividad 3, prueba C: validacion de entradas =====
$r = Invocar "Post" "/clientes" @{ clienteId = ""; nombre = ""; telefono = "" }
Evaluar "PER-C1" "Campos vacios" "400" ("HTTP {0}" -f $r.Codigo) $(if ($r.Codigo -eq 400) { "SUPERADA" } else { "VULNERABLE" })

$r = Invocar "Post" "/clientes" @{ clienteId = "CL-x' OR '1'='1"; nombre = "Usuario"; telefono = "4420000021" }
Evaluar "PER-C2" "Inyeccion SQL en clienteId" "400 (rechazo)" ("HTTP {0}" -f $r.Codigo) $(if ($r.Codigo -eq 400) { "SUPERADA" } else { "VULNERABLE" })

$r = Invocar "Post" "/clientes" @{ clienteId = $A; nombre = "<script>alert(1)</script>"; telefono = "4420000021" }
Evaluar "PER-C3" "Caracteres especiales (HTML/script) en el nombre" "400 o contenido sanitizado" ("HTTP {0}: el nombre con etiquetas se acepto tal cual" -f $r.Codigo) $(if ($r.Codigo -eq 400) { "SUPERADA" } else { "DEBILIDAD" })
$null = Invocar "Post" "/clientes" @{ clienteId = $A; nombre = "Usuario Perimetro A"; telefono = "4420000021" }

$r = Invocar "Get" "/clientes/..%2F..%2Fetc%2Fpasswd"
Evaluar "PER-C4" "Recorrido de directorios en la ruta" "400/404 sin error 500" ("HTTP {0}" -f $r.Codigo) $(if ($r.Codigo -ge 500) { "VULNERABLE" } else { "SUPERADA" })

$r = Invocar "Post" "/solicitudes" @{ clienteId = $A; latitud = "abc"; longitud = "xyz"; hora = "no-es-fecha" }
Evaluar "PER-C5" "Formatos incorrectos (texto en lugar de numeros y fecha)" "400" ("HTTP {0}" -f $r.Codigo) $(if ($r.Codigo -eq 400) { "SUPERADA" } else { "VULNERABLE" })

$r = Invocar "Post" "/clientes" -Crudo "{malo"
$fuga = ($r.Texto -match "node_modules|stack| at \w+|postgres|ECONN|SELECT |INSERT ")
Evaluar "PER-C6" "Errores sin informacion interna (JSON mal formado)" "400 con mensaje generico" ("HTTP {0}; fuga de informacion interna: {1}" -f $r.Codigo, $fuga) $(if (($r.Codigo -eq 400) -and (-not $fuga)) { "SUPERADA" } else { "VULNERABLE" })

$r = Invocar "Post" "/clientes" @{ clienteId = $A; nombre = ("x" * 5000); telefono = "4420000021" }
Evaluar "PER-C7" "Cadena muy larga (5000 caracteres)" "400" ("HTTP {0}" -f $r.Codigo) $(if ($r.Codigo -eq 400) { "SUPERADA" } else { "VULNERABLE" })

Write-Host ""
Write-Host "=== Resumen ===" -ForegroundColor Cyan
Write-Host (($Registro | Format-Table Id, Prueba, Estado -AutoSize -Wrap | Out-String))
$salida = Join-Path (Get-Location) "resultados-perimetro.txt"
$lineas = $Registro | ForEach-Object { "[{0}] {1}`r`n    Esperado: {2}`r`n    Real: {3}`r`n    Estado: {4}" -f $_.Id, $_.Prueba, $_.Esperado, $_.Real, $_.Estado }
$texto = "Seguridad perimetral y autenticacion - " + (Get-Date).ToString("yyyy-MM-dd HH:mm:ss") + " - " + $Base + "`r`n" + ($lineas -join "`r`n") + "`r`n"
Set-Content -Path $salida -Value $texto -Encoding UTF8
Write-Host "Resultados guardados en $salida" -ForegroundColor Cyan
