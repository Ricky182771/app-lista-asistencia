import 'package:flutter_test/flutter_test.dart';

import 'package:app_lista_asistencia/models/suplencia.dart';

void main() {
  test('camposSuplente: nombre limpio, correo si no hay nombre y a lo más 100 caracteres', () {
    expect(camposSuplente('u1', ' Ana López ', 'ana@x.mx'), {'suplenteUid': 'u1', 'suplenteNombre': 'Ana López'});
    expect(camposSuplente('u1', '  ', 'ana@x.mx')['suplenteNombre'], 'ana@x.mx');
    expect(camposSuplente('u1', '', '')['suplenteNombre'], 'Sin nombre');
    // 101 emojis (2 unidades UTF-16 cada uno): se cortan a 100 caracteres, no a 100 unidades.
    final largo = camposSuplente('u1', '😀' * 101, '')['suplenteNombre']!;
    expect(largo.runes.length, 100);
  });

  test('suplenteDe: solo en pases de suplente', () {
    expect(suplenteDe({'suplenteNombre': 'Ana'}), 'Ana');
    expect(suplenteDe({'estados': {}}), isNull);
    expect(suplenteDe(null), isNull);
  });

  test('puedeEditarComoSuplente: solo su pase y solo hoy', () {
    final suyo = {'suplenteUid': 'u1', 'fecha': '2026-12-02'};
    expect(puedeEditarComoSuplente(suyo, 'u1', '2026-12-02'), isTrue);
    expect(puedeEditarComoSuplente(suyo, 'u1', '2026-12-03'), isFalse);
    expect(puedeEditarComoSuplente(suyo, 'u2', '2026-12-02'), isFalse);
    expect(puedeEditarComoSuplente({'fecha': '2026-12-02'}, 'u1', '2026-12-02'), isFalse);
  });

  test('avisoPaseAjeno: titular, otro suplente, el suyo y sin pase', () {
    expect(avisoPaseAjeno({'fecha': 'x'}, 'u1', 'Luis Pérez', '8:05'), 'Ya pasó lista Prof. Luis Pérez a las 8:05.');
    expect(avisoPaseAjeno({'fecha': 'x'}, 'u1', '', ''), 'Ya pasó lista el profesor.');
    expect(
      avisoPaseAjeno({'suplenteUid': 'u2', 'suplenteNombre': 'Ana'}, 'u1', 'Luis', '8:05'),
      'Ya pasó lista el suplente Ana a las 8:05.',
    );
    expect(avisoPaseAjeno({'suplenteUid': 'u1', 'suplenteNombre': 'Yo'}, 'u1', 'Luis', '8:05'), isNull);
    expect(avisoPaseAjeno(null, 'u1', 'Luis', '8:05'), isNull);
  });
}
