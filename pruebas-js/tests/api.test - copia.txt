// Caja blanca + integración: la aplicación Express real con un repositorio en memoria
// (sin base de datos ni servicios externos). Las pruebas marcadas "todo" documentan
// las vulnerabilidades del informe de seguridad: son el comportamiento seguro que falta.
import test, { before, after, mock } from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { crearApp } from '../src/app.js';

function crearRepoFalso() {
  const clientes = new Map();
  const solicitudes = new Map();
  return {
    async guardarCliente({ clienteId, nombre, telefono }) {
      const existe = clientes.has(clienteId);
      const fila = { cliente_id: clienteId, nombre, telefono, creado_en: new Date(), actualizado_en: new Date(), creado: !existe };
      clientes.set(clienteId, fila);
      return fila;
    },
    async obtenerCliente(id) { return clientes.get(id) ?? null; },
    async crearSolicitud(d) {
      if (solicitudes.has(d.solicitudId)) return { solicitud: solicitudes.get(d.solicitudId), duplicada: true };
      const fila = {
        solicitud_id: d.solicitudId, cliente_id: d.clienteId, latitud: d.latitud, longitud: d.longitud,
        hora_dispositivo: new Date(d.hora), recibida_en: new Date(),
        estado_llamada: 'pendiente', detalle_llamada: null, estado_whatsapp: 'pendiente', detalle_whatsapp: null,
      };
      solicitudes.set(d.solicitudId, fila);
      return { solicitud: fila, duplicada: false };
    },
    async actualizarEstados(id, { llamada, whatsapp }) {
      const f = solicitudes.get(id);
      Object.assign(f, {
        estado_llamada: llamada.estado, detalle_llamada: llamada.detalle,
        estado_whatsapp: whatsapp.estado, detalle_whatsapp: whatsapp.detalle,
      });
      return f;
    },
    async obtenerSolicitud(id) { return solicitudes.get(id) ?? null; },
    async listarSolicitudes({ clienteId }) {
      return [...solicitudes.values()].filter((s) => !clienteId || s.cliente_id === clienteId);
    },
  };
}

const OK = { llamada: { estado: 'manual', detalle: 'x' }, whatsapp: { estado: 'simulado', detalle: 'y' } };
let resultadoNotificacion = OK;
let avisos = [];
let servidor;
let base;

before(async () => {
  mock.method(console, 'log', () => {});
  mock.method(console, 'error', () => {});
  const app = crearApp({
    repo: crearRepoFalso(),
    notificar: async (contexto) => { avisos.push(contexto.solicitud.solicitud_id); return resultadoNotificacion; },
    cerrajeroTelefono: '+520000000000',
  });
  servidor = app.listen(0);
  await once(servidor, 'listening');
  base = `http://127.0.0.1:${servidor.address().port}`;
});

after(() => {
  servidor.close();
  mock.restoreAll();
});

async function pedir(metodo, ruta, cuerpo, cabeceras = {}) {
  const opciones = { method: metodo, headers: { ...cabeceras } };
  if (cuerpo !== undefined) {
    opciones.headers['Content-Type'] = 'application/json';
    opciones.body = typeof cuerpo === 'string' ? cuerpo : JSON.stringify(cuerpo);
  }
  const r = await fetch(base + ruta, opciones);
  const texto = await r.text();
  let json = null;
  try { json = JSON.parse(texto); } catch { /* no era JSON */ }
  return { status: r.status, json, texto, cabeceras: r.headers };
}

const cliente = { clienteId: 'CL-api-001', nombre: 'Juan Pérez', telefono: '4421234567' };
const nuevaSolicitud = (extra = {}) => ({
  solicitudId: crypto.randomUUID(), clienteId: cliente.clienteId,
  latitud: 20.5888, longitud: -100.3899, hora: new Date().toISOString(), ...extra,
});

test('GET /health responde 200', async () => {
  const r = await pedir('GET', '/health');
  assert.equal(r.status, 200);
  assert.equal(r.json.ok, true);
});

test('POST /clientes: crea (201) y repetido actualiza (200)', async () => {
  assert.equal((await pedir('POST', '/clientes', cliente)).status, 201);
  const repetido = await pedir('POST', '/clientes', cliente);
  assert.equal(repetido.status, 200);
  assert.equal(repetido.json.creado, false);
});

test('POST /clientes: datos inválidos devuelven 400 con detalles', async () => {
  const r = await pedir('POST', '/clientes', { ...cliente, telefono: '123' });
  assert.equal(r.status, 400);
  assert.equal(r.json.error, 'datos_invalidos');
  assert.ok(r.json.detalles.length >= 1);
});

test('POST /clientes: JSON mal formado devuelve 400 sin detalles internos', async () => {
  const r = await pedir('POST', '/clientes', '{malo');
  assert.equal(r.status, 400);
  assert.equal(r.json.error, 'json_invalido');
  assert.ok(!/at |node_modules/.test(r.texto));
});

test('GET /clientes/:id: existente 200 y los datos coinciden con lo enviado', async () => {
  const r = await pedir('GET', `/clientes/${cliente.clienteId}`);
  assert.equal(r.status, 200);
  assert.equal(r.json.nombre, cliente.nombre);
  assert.equal(r.json.telefono, cliente.telefono);
});

test('GET /clientes/:id: inexistente devuelve 404', async () => {
  assert.equal((await pedir('GET', '/clientes/CL-no-existe')).status, 404);
});

test('POST /solicitudes: cliente no registrado devuelve 404 y no avisa', async () => {
  avisos = [];
  const r = await pedir('POST', '/solicitudes', nuevaSolicitud({ clienteId: 'CL-no-existe' }));
  assert.equal(r.status, 404);
  assert.equal(avisos.length, 0);
});

test('POST /solicitudes: datos inválidos devuelven 400 y no avisan', async () => {
  avisos = [];
  const r = await pedir('POST', '/solicitudes', nuevaSolicitud({ latitud: 91 }));
  assert.equal(r.status, 400);
  assert.equal(avisos.length, 0);
});

test('POST /solicitudes: válida devuelve 201, avisa una vez y guarda los estados', async () => {
  avisos = [];
  const cuerpo = nuevaSolicitud();
  const r = await pedir('POST', '/solicitudes', cuerpo);
  assert.equal(r.status, 201);
  assert.equal(avisos.length, 1);
  assert.equal(r.json.solicitudId, cuerpo.solicitudId);
  assert.equal(r.json.whatsapp.estado, 'simulado');
  const consulta = await pedir('GET', `/solicitudes/${cuerpo.solicitudId}`);
  assert.equal(consulta.status, 200);
  assert.equal(consulta.json.latitud, cuerpo.latitud);
  assert.equal(consulta.json.longitud, cuerpo.longitud);
});

test('POST /solicitudes: el mismo solicitudId no duplica ni vuelve a avisar', async () => {
  avisos = [];
  const cuerpo = nuevaSolicitud();
  assert.equal((await pedir('POST', '/solicitudes', cuerpo)).status, 201);
  const repetida = await pedir('POST', '/solicitudes', cuerpo);
  assert.equal(repetida.status, 200);
  assert.equal(repetida.json.duplicada, true);
  assert.equal(avisos.length, 1);
});

test('POST /solicitudes: si falla WhatsApp la solicitud igual queda registrada (201)', async () => {
  resultadoNotificacion = { llamada: OK.llamada, whatsapp: { estado: 'fallido', detalle: 'error de Meta' } };
  try {
    const r = await pedir('POST', '/solicitudes', nuevaSolicitud());
    assert.equal(r.status, 201);
    assert.equal(r.json.whatsapp.estado, 'fallido');
  } finally {
    resultadoNotificacion = OK;
  }
});

test('GET /solicitudes/:id: inexistente devuelve 404', async () => {
  assert.equal((await pedir('GET', `/solicitudes/${crypto.randomUUID()}`)).status, 404);
});

test('GET /solicitudes?clienteId= filtra por cliente', async () => {
  const r = await pedir('GET', `/solicitudes?clienteId=${cliente.clienteId}`);
  assert.equal(r.status, 200);
  assert.ok(r.json.every((s) => s.clienteId === cliente.clienteId));
});

// ---- Comportamiento seguro que todavía no existe (hallazgos del informe) ----
test('V-01 GET /clientes/:id sin token debe devolver 401', { todo: 'La API no tiene autenticación' }, async () => {
  assert.equal((await pedir('GET', `/clientes/${cliente.clienteId}`)).status, 401);
});

test('V-01 GET /clientes/:id con token inválido debe devolver 401', { todo: 'La API ignora el encabezado Authorization' }, async () => {
  const r = await pedir('GET', `/clientes/${cliente.clienteId}`, undefined, { Authorization: 'Bearer token-invalido' });
  assert.equal(r.status, 401);
});

test('V-03 modificar un cliente ajeno debe devolver 403', { todo: 'POST /clientes sobrescribe sin verificar al dueño' }, async () => {
  const r = await pedir('POST', '/clientes', { ...cliente, telefono: '4429999999' });
  assert.equal(r.status, 403);
});

test('V-02 GET /solicitudes (listado global) debe exigir credenciales', { todo: 'Lista ubicaciones de todos los clientes' }, async () => {
  assert.ok([401, 403].includes((await pedir('GET', '/solicitudes')).status));
});

test('V-07 un cuerpo de 12 KB debe devolver 413', { todo: 'Hoy devuelve 500' }, async () => {
  const r = await pedir('POST', '/clientes', { ...cliente, nombre: 'x'.repeat(12000) });
  assert.equal(r.status, 413);
});

test('V-08 no debe exponer la cabecera X-Powered-By', { todo: 'Express la envía por defecto' }, async () => {
  assert.equal((await pedir('GET', '/health')).cabeceras.get('x-powered-by'), null);
});
