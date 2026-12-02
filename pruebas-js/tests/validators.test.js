// Caja blanca: pruebas unitarias de src/validators.js (cada rama de validación).
import test from 'node:test';
import assert from 'node:assert/strict';
import { validarCliente, validarSolicitud } from '../src/validators.js';

const cliente = { clienteId: 'CL-prueba-001', nombre: 'Juan Pérez', telefono: '4421234567' };
const solicitud = { clienteId: 'CL-prueba-001', latitud: 20.5888, longitud: -100.3899, hora: '2026-12-02T01:18:00.000Z' };

// ---------- validarCliente ----------
test('validarCliente: caso válido', () => {
  const r = validarCliente(cliente);
  assert.equal(r.ok, true);
  assert.deepEqual(r.datos, cliente);
});

test('validarCliente: recorta los espacios del nombre', () => {
  const r = validarCliente({ ...cliente, nombre: '  Juan Pérez  ' });
  assert.equal(r.ok, true);
  assert.equal(r.datos.nombre, 'Juan Pérez');
});

test('validarCliente: valores límite válidos', () => {
  assert.equal(validarCliente({ ...cliente, nombre: 'Ana' }).ok, true, 'nombre de 3 caracteres');
  assert.equal(validarCliente({ ...cliente, nombre: 'x'.repeat(100) }).ok, true, 'nombre de 100 caracteres');
  assert.equal(validarCliente({ ...cliente, clienteId: 'a'.repeat(64) }).ok, true, 'clienteId de 64 caracteres');
});

const clientesInvalidos = [
  ['sin cuerpo', undefined],
  ['cuerpo vacío', {}],
  ['clienteId vacío', { ...cliente, clienteId: '' }],
  ['clienteId de 65 caracteres', { ...cliente, clienteId: 'a'.repeat(65) }],
  ['clienteId con inyección SQL', { ...cliente, clienteId: "CL' OR '1'='1" }],
  ['clienteId con etiqueta HTML', { ...cliente, clienteId: '<script>' }],
  ['clienteId que no es texto', { ...cliente, clienteId: 12345 }],
  ['nombre de 2 caracteres', { ...cliente, nombre: 'Ju' }],
  ['nombre solo con espacios', { ...cliente, nombre: '      ' }],
  ['nombre de 101 caracteres', { ...cliente, nombre: 'x'.repeat(101) }],
  ['nombre que no es texto', { ...cliente, nombre: 123 }],
  ['teléfono de 9 dígitos', { ...cliente, telefono: '442123456' }],
  ['teléfono de 11 dígitos', { ...cliente, telefono: '44212345678' }],
  ['teléfono con letras', { ...cliente, telefono: '44212345ab' }],
  ['teléfono numérico (no texto)', { ...cliente, telefono: 4421234567 }],
];
for (const [descripcion, cuerpo] of clientesInvalidos) {
  test(`validarCliente: rechaza ${descripcion}`, () => {
    const r = validarCliente(cuerpo);
    assert.equal(r.ok, false);
    assert.ok(r.errores.length >= 1);
  });
}

// ---------- validarSolicitud ----------
test('validarSolicitud: caso válido y hora normalizada a ISO', () => {
  const r = validarSolicitud(solicitud);
  assert.equal(r.ok, true);
  assert.equal(r.datos.latitud, 20.5888);
  assert.equal(r.datos.hora, '2026-12-02T01:18:00.000Z');
});

test('validarSolicitud: genera un solicitudId UUID si no llega', () => {
  const r = validarSolicitud(solicitud);
  assert.match(r.datos.solicitudId, /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i);
});

test('validarSolicitud: conserva el solicitudId del reloj', () => {
  const id = '723bf9e8-7956-4511-8bbd-c9facc2d7145';
  assert.equal(validarSolicitud({ ...solicitud, solicitudId: id }).datos.solicitudId, id);
});

test('validarSolicitud: coordenadas en los valores límite', () => {
  assert.equal(validarSolicitud({ ...solicitud, latitud: 90 }).ok, true);
  assert.equal(validarSolicitud({ ...solicitud, latitud: -90 }).ok, true);
  assert.equal(validarSolicitud({ ...solicitud, longitud: 180 }).ok, true);
  assert.equal(validarSolicitud({ ...solicitud, longitud: -180 }).ok, true);
});

const solicitudesInvalidas = [
  ['sin cuerpo', undefined],
  ['latitud 90.0001', { ...solicitud, latitud: 90.0001 }],
  ['latitud -90.0001', { ...solicitud, latitud: -90.0001 }],
  ['longitud 180.0001', { ...solicitud, longitud: 180.0001 }],
  ['longitud -180.0001', { ...solicitud, longitud: -180.0001 }],
  ['latitud como texto', { ...solicitud, latitud: '20.5' }],
  ['latitud NaN', { ...solicitud, latitud: NaN }],
  ['longitud Infinity', { ...solicitud, longitud: Infinity }],
  ['latitud null', { ...solicitud, latitud: null }],
  ['hora que no es fecha', { ...solicitud, hora: 'ayer por la tarde' }],
  ['hora ausente', { ...solicitud, hora: undefined }],
  ['clienteId ausente', { ...solicitud, clienteId: undefined }],
  ['solicitudId que no es UUID', { ...solicitud, solicitudId: 'abc' }],
];
for (const [descripcion, cuerpo] of solicitudesInvalidas) {
  test(`validarSolicitud: rechaza ${descripcion}`, () => {
    const r = validarSolicitud(cuerpo);
    assert.equal(r.ok, false);
    assert.ok(r.errores.length >= 1);
  });
}
