import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:app_lista_asistencia/models/exportar.dart';
import 'package:app_lista_asistencia/models/pase.dart';

import 'zip_util.dart';

// Datos inventados.
const _alumnos = [
  {'num': 1, 'nombre': 'Ana Pérez', 'activo': true},
  {'num': 2, 'nombre': 'Beto Ruiz', 'activo': true},
];

ClaseDelGrupo _clase(String materia, String profesor, Map<String, Map<String, dynamic>> pases) =>
    (materia: materia, profesor: profesor, salon: 'A1', pases: pases);

final _nov = {
  '2026-11-03': {'1': presente, '2': falta},
};
final _sep = {
  '2026-09-01': {'1': presente, '2': presente},
};

({String nombre, Uint8List bytes})? _zip(List<ClaseDelGrupo> clases, {Set<String>? meses, bool xlsx = true}) =>
    zipDelGrupo(
      nombreGrupo: 'Prueba 3A',
      alumnos: _alumnos,
      delGrupo: clases,
      meses: meses ?? {'2026-09', '2026-10', '2026-11'},
      xlsx: xlsx,
    );

void main() {
  test('resumen primero y un archivo por clase, por materia; nombre del .zip con el periodo', () {
    final z = _zip([
      _clase('Matemáticas', 'Ana López', _nov),
      _clase('Física', 'Beto Ruiz', _sep),
    ])!;
    expect(z.nombre, 'PaseLista - Prueba 3A - 2026-09 a 2026-11.zip');
    expect(leerZipBytes(z.bytes).keys, ['00 Resumen del grupo.xlsx', 'Física.xlsx', 'Matemáticas.xlsx']);
  });

  test('cada .xlsx interno es un ZIP válido con el título "Grupo · Materia" y el profe', () {
    final z = _zip([_clase('Matemáticas', 'Ana López', _nov)])!;
    for (final MapEntry(key: nombre, value: datos) in leerZipBytes(z.bytes).entries) {
      final libro = leerZip(datos);
      expect(libro, contains('xl/workbook.xml'), reason: nombre);
    }
    final hoja = leerZip(leerZipBytes(z.bytes)['Matemáticas.xlsx']!)['xl/worksheets/sheet1.xml']!;
    expect(hoja, contains('Prueba 3A · Matemáticas · Prof. Ana López · Salón A1'));
  });

  test('la misma materia con otro profe lleva el nombre del profe (sin distinguir acentos)', () {
    final z = _zip([
      _clase('Inglés I', 'Daniel Hernández', _nov),
      _clase('ingles i', 'Omar Luna', _sep),
      _clase('Física', 'Daniel Hernández', _nov),
    ])!;
    expect(leerZipBytes(z.bytes).keys, [
      '00 Resumen del grupo.xlsx',
      'Física.xlsx',
      'Inglés I - Daniel Hernández.xlsx',
      'ingles i - Omar Luna.xlsx',
    ]);
  });

  test('sanitiza los nombres y no repite ninguno dentro del zip', () {
    final z = _zip([
      _clase('Taller: C/C++ ¿básico?', 'Ana', _nov),
      _clase('00 Resumen del grupo', 'Beto', _nov),
      _clase('Ética', '', _nov),
      _clase('Ética', '', _sep),
    ])!;
    expect(leerZipBytes(z.bytes).keys, [
      '00 Resumen del grupo.xlsx',
      '00 Resumen del grupo (2).xlsx',
      'Ética.xlsx',
      'Ética (2).xlsx',
      'Taller_ C_C++ ¿básico_.xlsx',
    ]);
  });

  test('sin las clases que no tienen pases en los meses elegidos', () {
    final z = _zip([
      _clase('Matemáticas', 'Ana', _nov),
      _clase('Física', 'Beto', _sep),
      _clase('Historia', 'Caro', const {}),
    ], meses: {'2026-11'})!;
    expect(z.nombre, 'PaseLista - Prueba 3A - 2026-11.zip');
    expect(leerZipBytes(z.bytes).keys, ['00 Resumen del grupo.xlsx', 'Matemáticas.xlsx']);
  });

  test('null si ninguna clase tiene pases', () {
    expect(_zip([_clase('Historia', 'Caro', const {})]), isNull);
    expect(_zip([]), isNull);
  });

  test('en CSV, los mismos archivos con extensión .csv', () {
    final z = _zip([_clase('Matemáticas', 'Ana', _nov)], xlsx: false)!;
    final archivos = leerZipBytes(z.bytes);
    expect(archivos.keys, ['00 Resumen del grupo.csv', 'Matemáticas.csv']);
    expect(archivos['Matemáticas.csv']!.take(3), [0xEF, 0xBB, 0xBF]); // BOM
    expect(utf8.decode(archivos['Matemáticas.csv']!), startsWith('N.L,Nombre'));
  });
}
