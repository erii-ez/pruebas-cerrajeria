// Caja blanca: pruebas unitarias de src/services/mensajes.js
import test from 'node:test';
import assert from 'node:assert/strict';
import { construirMensaje, construirTwiml, enlaceMapa, horaLocal } from '../src/services/mensajes.js';

test('enlaceMapa: arma el enlace de Google Maps con las coordenadas', () => {
  assert.equal(enlaceMapa(20.5888, -100.3899), 'https://www.google.com/maps?q=20.5888,-100.3899');
});

test('horaLocal: convierte UTC a hora de la Ciudad de México (UTC-6)', () => {
  assert.equal(horaLocal('2026-12-02T01:18:00.000Z'), '19:18');
});

test('construirMensaje: incluye cliente, ubicación, hora y aviso', () => {
  const texto = construirMensaje({
    cliente: { nombre: 'Juan Pérez' },
    solicitud: { latitud: 20.5888, longitud: -100.3899, hora_dispositivo: new Date('2026-12-02T01:18:00.000Z') },
  });
  assert.match(texto, /Solicitud de cerrajería/);
  assert.match(texto, /Cliente: Juan Pérez/);
  assert.match(texto, /maps\?q=20\.5888,-100\.3899/);
  assert.match(texto, /Hora: 19:18/);
});

test('construirMensaje: acepta la hora en el campo hora', () => {
  const texto = construirMensaje({
    cliente: { nombre: 'Ana' },
    solicitud: { latitud: 1, longitud: 2, hora: '2026-12-02T01:18:00.000Z' },
  });
  assert.match(texto, /Hora: 19:18/);
});

test('construirTwiml: escapa caracteres especiales del nombre (evita inyección XML)', () => {
  const xml = construirTwiml({ cliente: { nombre: 'A & <B> "C"', telefono: '4421234567' }, codigoPais: '+52' });
  assert.ok(xml.includes('A &amp; &lt;B&gt; &quot;C&quot;'));
  assert.ok(!xml.includes('<B>'));
  assert.ok(xml.includes('<Dial>+524421234567</Dial>'));
});
