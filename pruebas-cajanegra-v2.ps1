param([string]$Base = "https://backend-cerrajeria.onrender.com")

[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$Base = $Base.TrimEnd('/')
$Registro = New-Object System.Collections.ArrayList
$Cl = "CL-cajanegra"

function J([string]$s) { ConvertTo-Json -InputObject $s -Compress }

function NuevoCliente {
  param([string]$Nombre, $Tel, [string]$Id = $Cl)
  $telJson = if ($Tel -is [string]) { J $Tel } else { "$Tel" }
  return ('{"clienteId":' + (J $Id) + ',"nombre":' + (J $Nombre) + ',"telefono":' + $telJson + '}')
}

function NuevaSolicitud {
  param($Lat, $Lon, $Hora = $null, [string]$Cid = "CL-no-existe", $Sid = $null)
  $latJson = if ($Lat -is [string]) { J $Lat } else { ([double]$Lat).ToString([Globalization.CultureInfo]::InvariantCulture) }
  $lonJson = if ($Lon -is [string]) { J $Lon } else { ([double]$Lon).ToString([Globalization.CultureInfo]::InvariantCulture) }
  $h = if ($null -eq $Hora) { (Get-Date).ToUniversalTime().ToString("yyyy-MM-ddTHH:mm:ss.fffZ") } else { [string]$Hora }
  $json = '{"clienteId":' + (J $Cid) + ',"latitud":' + $latJson + ',"longitud":' + $lonJson + ',"hora":' + (J $h)
  if (-not [string]::IsNullOrEmpty($Sid)) { $json += ',"solicitudId":' + (J $Sid) }
  return ($json + '}')
}

function Invocar {
  param([string]$Metodo, [string]$Ruta, [string]$Crudo = "")
  $p = @{ Method = $Metodo; Uri = "$Base$Ruta"; UseBasicParsing = $true; TimeoutSec = 30 }
  if (-not [string]::IsNullOrEmpty($Crudo)) {
    $p.ContentType = "application/json; charset=utf-8"
    $p.Body = [Text.Encoding]::UTF8.GetBytes($Crudo)
  }
  $codigo = 0; $texto = ""
  try {
    $resp = Invoke-WebRequest @p
    $codigo = [int]$resp.StatusCode; $texto = $resp.Content
  } catch {
    if ($_.Exception.Response) {
      $codigo = [int]$_.Exception.Response.StatusCode
      try { $texto = (New-Object IO.StreamReader($_.Exception.Response.GetResponseStream())).ReadToEnd() } catch {}
    } else { $texto = $_.Exception.Message }
  }
  $json = $null
  try { $json = $texto | ConvertFrom-Json } catch {}
  return [pscustomobject]@{ Codigo = $codigo; Json = $json; Texto = $texto }
}

function Registrar {
  param([string]$Id, [string]$Req, [string]$Desc, [int[]]$Esp, $Resp)
  $ok = $Esp -contains $Resp.Codigo
  $est = if ($ok) { "APROBADO" } else { "FALLIDO" }
  Write-Host ("[{0}] {1,-11} {2,-52} esperado {3} -> real {4}  {5}" -f $Id, $Req, $Desc, ($Esp -join "/"), $Resp.Codigo, $est) -ForegroundColor $(if ($ok) { "Green" } else { "Red" })
  if (-not $ok) { Write-Host ("        Detalle: {0}" -f $Resp.Texto) -ForegroundColor Yellow }
  [void]$Registro.Add([pscustomobject]@{ Id = $Id; Requisito = $Req; Caso = $Desc; Esperado = ($Esp -join "/"); Real = $Resp.Codigo; Estado = $est; Respuesta = $Resp.Texto })
}

Write-Host "=== Caja negra v2 | $Base ===" -ForegroundColor Cyan
if ((Invocar "Get" "/health").Codigo -ne 200) { Write-Host "Servidor no responde" -ForegroundColor Red; exit 1 }

# --- Operaciones principales ---
$r = Invocar "Post" "/clientes" (NuevoCliente "Usuario Caja Negra" "4420000010")
Registrar "CN-01" "REQ-OP-01" "Registrar un cliente valido" @(200, 201) $r
$r = Invocar "Get" "/clientes/$Cl"
$coincide = ($r.Json -and $r.Json.nombre -ceq "Usuario Caja Negra" -and $r.Json.telefono -ceq "4420000010")
Registrar "CN-02" "REQ-OP-02" "Consultar el cliente y comparar los datos" @(200) $r
Write-Host ("        datos enviados = recibidos: {0}" -f $coincide)
Registrar "CN-03" "REQ-OP-03" "Consultar un cliente inexistente" @(404) (Invocar "Get" "/clientes/CL-no-existe")

# --- Validaciones: nombre ---
Registrar "CN-04" "REQ-VAL-01" "Nombre de 2 caracteres (bajo el limite)" @(400) (Invocar "Post" "/clientes" (NuevoCliente "Ju" "4420000010"))
Registrar "CN-05" "REQ-VAL-01" "Nombre de 3 caracteres (limite valido)" @(200, 201) (Invocar "Post" "/clientes" (NuevoCliente "Ana" "4420000010"))
Registrar "CN-06" "REQ-VAL-01" "Nombre de 100 caracteres (limite valido)" @(200, 201) (Invocar "Post" "/clientes" (NuevoCliente ("x" * 100) "4420000010"))
Registrar "CN-07" "REQ-VAL-01" "Nombre de 101 caracteres (sobre el limite)" @(400) (Invocar "Post" "/clientes" (NuevoCliente ("x" * 101) "4420000010"))

# --- Validaciones: telefono ---
Registrar "CN-08" "REQ-VAL-02" "Telefono de 9 digitos" @(400) (Invocar "Post" "/clientes" (NuevoCliente "Usuario Caja Negra" "442000001"))
Registrar "CN-09" "REQ-VAL-02" "Telefono de 10 digitos (valido)" @(200, 201) (Invocar "Post" "/clientes" (NuevoCliente "Usuario Caja Negra" "4420000010"))
Registrar "CN-10" "REQ-VAL-02" "Telefono de 11 digitos" @(400) (Invocar "Post" "/clientes" (NuevoCliente "Usuario Caja Negra" "44200000101"))
Registrar "CN-11" "REQ-VAL-02" "Telefono con letras" @(400) (Invocar "Post" "/clientes" (NuevoCliente "Usuario Caja Negra" "44200000ab"))
Registrar "CN-12" "REQ-VAL-02" "Telefono enviado como numero (tipo incorrecto)" @(400) (Invocar "Post" "/clientes" (NuevoCliente "Usuario Caja Negra" 4420000010))

# --- Validaciones: identificador y formato ---
Registrar "CN-13" "REQ-VAL-03" "clienteId con caracteres especiales" @(400) (Invocar "Post" "/clientes" (NuevoCliente "Usuario Caja Negra" "4420000010" "<script>"))
Registrar "CN-14" "REQ-VAL-03" "Cuerpo vacio {}" @(400) (Invocar "Post" "/clientes" "{}")
Registrar "CN-15" "REQ-VAL-03" "JSON mal formado" @(400) (Invocar "Post" "/clientes" "{malo")

# --- Validaciones: solicitudes ---
Registrar "CN-16" "REQ-VAL-04" "Latitud 91 (fuera de rango)" @(400) (Invocar "Post" "/solicitudes" (NuevaSolicitud 91 0))
Registrar "CN-17" "REQ-VAL-04" "Latitud 90 (limite valido; paso la validacion)" @(404) (Invocar "Post" "/solicitudes" (NuevaSolicitud 90 0))
Registrar "CN-18" "REQ-VAL-04" "Latitud -90.0001 (fuera de rango)" @(400) (Invocar "Post" "/solicitudes" (NuevaSolicitud (-90.0001) 0))
Registrar "CN-19" "REQ-VAL-05" "Longitud 180 (limite valido; paso la validacion)" @(404) (Invocar "Post" "/solicitudes" (NuevaSolicitud 0 180))
Registrar "CN-20" "REQ-VAL-05" "Longitud 180.0001 (fuera de rango)" @(400) (Invocar "Post" "/solicitudes" (NuevaSolicitud 0 180.0001))
Registrar "CN-21" "REQ-VAL-04" "Latitud como texto (tipo incorrecto)" @(400) (Invocar "Post" "/solicitudes" (NuevaSolicitud "20.5" (-100)))
Registrar "CN-22" "REQ-VAL-06" "Hora con formato invalido" @(400) (Invocar "Post" "/solicitudes" (NuevaSolicitud 20.5 (-100) "31/02/2026"))
Registrar "CN-23" "REQ-VAL-06" "Hora ausente" @(400) (Invocar "Post" "/solicitudes" '{"clienteId":"CL-no-existe","latitud":20.5,"longitud":-100}')
Registrar "CN-24" "REQ-VAL-07" "solicitudId que no es UUID" @(400) (Invocar "Post" "/solicitudes" (NuevaSolicitud 20.5 (-100) $null "CL-no-existe" "no-es-uuid"))
Registrar "CN-25" "REQ-ROL-01" "Cliente no registrado" @(404) (Invocar "Post" "/solicitudes" (NuevaSolicitud 20.5 (-100)))

# --- Consultas y errores ---
Registrar "CN-26" "REQ-ERR-01" "Solicitud inexistente (UUID valido)" @(404) (Invocar "Get" ("/solicitudes/" + [guid]::NewGuid().ToString()))
Registrar "CN-27" "REQ-ERR-01" "Identificador de solicitud mal formado" @(400) (Invocar "Get" "/solicitudes/no-es-uuid")
Registrar "CN-28" "REQ-ERR-01" "Ruta inexistente" @(404) (Invocar "Get" "/ruta-que-no-existe")

$aprobados = @($Registro | Where-Object { $_.Estado -eq "APROBADO" }).Count
Write-Host ("`n=== Resumen: {0} de {1} casos aprobados ===" -f $aprobados, $Registro.Count) -ForegroundColor Cyan
# En Registrar, agrega Respuesta = $Resp.Texto al objeto:
# [void]$Registro.Add([pscustomobject]@{ Id = $Id; Requisito = $Req; Caso = $Desc; Esperado = ($Esp -join "/"); Real = $Resp.Codigo; Estado = $est; Respuesta = $Resp.Texto })

$salida = Join-Path (Get-Location) "resultados-cajanegra.txt"
$lineas = $Registro | ForEach-Object { "[{0}] {1} | {2} | esperado {3} | real {4} | {5}`r`n    Respuesta: {6}" -f $_.Id, $_.Requisito, $_.Caso, $_.Esperado, $_.Real, $_.Estado, $_.Respuesta }
Set-Content -Path $salida -Value ("Caja negra - " + (Get-Date).ToString("yyyy-MM-dd HH:mm:ss") + " - " + $Base + "`r`n" + ($lineas -join "`r`n") + "`r`n" + ("{0} de {1} casos aprobados" -f $aprobados, $Registro.Count)) -Encoding UTF8
Write-Host "Resultados guardados en $salida" -ForegroundColor Cyan