// Caja blanca: ramas de whatsapp.js (simulado, fallo forzado, real) y de notificaciones.js
import test, { mock } from 'node:test';
import assert from 'node:assert/strict';
import { crearWhatsapp } from '../src/services/whatsapp.js';
import { crearNotificador } from '../src/services/notificaciones.js';

const contexto = {
  cliente: { nombre: 'Juan Pérez', telefono: '4421234567' },
  solicitud: { latitud: 20.5888, longitud: -100.3899, hora_dispositivo: new Date('2026-12-02T01:18:00.000Z') },
};
const cfgReal = {
  real: true, simularFallo: false, token: 'TOKEN-DE-PRUEBA', phoneNumberId: '123456',
  version: 'v21.0', destino: '520000000000', plantilla: 'hello_world', idioma: 'en_US',
};

test('whatsapp simulado: no llama a la red y devuelve "simulado"', async (t) => {
  t.mock.method(console, 'log', () => {});
  const fetchEspia = t.mock.method(globalThis, 'fetch', async () => { throw new Error('no debe llamarse'); });
  const r = await crearWhatsapp({ real: false, simularFallo: false }).enviar(contexto);
  assert.equal(r.estado, 'simulado');
  assert.equal(fetchEspia.mock.callCount(), 0);
});

test('whatsapp: el fallo forzado lanza error', async () => {
  await assert.rejects(crearWhatsapp({ real: true, simularFallo: true }).enviar(contexto), /Fallo simulado/);
});

test('whatsapp real: sin credenciales lanza error antes de llamar a Meta', async (t) => {
  const fetchEspia = t.mock.method(globalThis, 'fetch', async () => ({}));
  await assert.rejects(crearWhatsapp({ ...cfgReal, token: '' }).enviar(contexto), /Faltan WHATSAPP_TOKEN/);
  assert.equal(fetchEspia.mock.callCount(), 0);
});

test('whatsapp real: plantilla hello_world sin parámetros y token en el encabezado', async (t) => {
  const fetchEspia = t.mock.method(globalThis, 'fetch', async () => ({ ok: true, status: 200, text: async () => '{}' }));
  const r = await crearWhatsapp(cfgReal).enviar(contexto);
  assert.equal(r.estado, 'enviado');
  const [url, opciones] = fetchEspia.mock.calls[0].arguments;
  assert.match(url, /graph\.facebook\.com\/v21\.0\/123456\/messages/);
  assert.equal(opciones.headers.Authorization, 'Bearer TOKEN-DE-PRUEBA');
  const cuerpo = JSON.parse(opciones.body);
  assert.equal(cuerpo.template.name, 'hello_world');
  assert.equal(cuerpo.template.components, undefined);
});

test('whatsapp real: plantilla propia envía 4 parámetros en orden', async (t) => {
  const fetchEspia = t.mock.method(globalThis, 'fetch', async () => ({ ok: true, status: 200, text: async () => '{}' }));
  await crearWhatsapp({ ...cfgReal, plantilla: 'solicitud_cerrajeria', idioma: 'es_MX' }).enviar(contexto);
  const cuerpo = JSON.parse(fetchEspia.mock.calls[0].arguments[1].body);
  const parametros = cuerpo.template.components[0].parameters.map((p) => p.text);
  assert.equal(parametros.length, 4);
  assert.equal(parametros[0], 'Juan Pérez');
  assert.match(parametros[1], /maps\?q=20\.5888,-100\.3899/);
  assert.equal(parametros[2], '19:18');
  assert.equal(parametros[3], '4421234567');
});

test('whatsapp real: una respuesta de error de Meta lanza error con el código', async (t) => {
  t.mock.method(globalThis, 'fetch', async () => ({
    ok: false, status: 400, text: async () => '{"error":{"code":131030,"message":"Recipient phone number not in allowed list"}}',
  }));
  await assert.rejects(crearWhatsapp(cfgReal).enviar(contexto), /Meta respondió 400/);
});

test('notificaciones: los canales son independientes (uno falla, el otro se envía)', async () => {
  const notificar = crearNotificador({
    llamada: { enviar: async () => { throw new Error('caída'); } },
    whatsapp: { enviar: async () => ({ estado: 'enviado', detalle: 'ok' }) },
  });
  const r = await notificar(contexto);
  assert.equal(r.llamada.estado, 'fallido');
  assert.match(r.llamada.detalle, /caída/);
  assert.equal(r.whatsapp.estado, 'enviado');
});

test('notificaciones: ambos canales correctos', async () => {
  const notificar = crearNotificador({
    llamada: { enviar: async () => ({ estado: 'manual', detalle: 'x' }) },
    whatsapp: { enviar: async () => ({ estado: 'simulado', detalle: 'y' }) },
  });
  const r = await notificar(contexto);
  assert.equal(r.llamada.estado, 'manual');
  assert.equal(r.whatsapp.estado, 'simulado');
});
