import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../models/clase.dart';
import '../models/exportar.dart';
import '../models/pase.dart' show dualesDe;
import '../services/pases.dart' show pasesDelGrupo;
import 'pase_mensual.dart' show DialogoExportar;

/// Las [clases] del grupo con sus pases de [snap] (`pasesDelGrupo`). Los pases de clases borradas no
/// entran: ya no tienen materia. [nombres] es uid → nombre actual del profe.
List<ClaseDelGrupo> clasesConPases(
  QuerySnapshot<Map<String, dynamic>> snap,
  List<Clase> clases,
  Map<String, String> nombres,
) {
  final porClase = <String, Map<String, Map<String, dynamic>>>{};
  for (final d in snap.docs) {
    (porClase['${d.data()['claseId']}'] ??= {})['${d.data()['fecha']}'] = Map<String, dynamic>.from(
      d.data()['estados'] as Map? ?? const {},
    );
  }
  return [
    for (final c in clases)
      (
        materia: c.materia,
        profesor: nombres[c.profesorUid] ?? c.profesorNombre,
        salon: c.salon,
        pases: porClase[c.id] ?? const {},
      ),
  ];
}

/// Lee los pases del grupo (una sola consulta, pide internet), pregunta meses y formato y guarda un
/// .zip con el resumen del grupo y el registro de cada clase: en web se descarga y en Android se abre
/// "Guardar como". Quien llama deshabilita su botón mientras el `Future` no termina.
Future<void> descargarZipDelGrupo(
  BuildContext context, {
  required DocumentSnapshot<Map<String, dynamic>> grupo,
  required String nombreGrupo,
  required List<Clase> clases,
  required Map<String, String> nombresProfe,
}) async {
  final avisos = ScaffoldMessenger.of(context);
  void avisar(String m) => avisos.showSnackBar(SnackBar(content: Text(m)));
  const sinPases = 'Este grupo todavía no tiene pases para exportar.';
  try {
    final delGrupo = clasesConPases(await pasesDelGrupo(grupo.id), clases, nombresProfe);
    final dias = diasPorMes([for (final c in delGrupo) ...c.pases.keys]);
    if (!context.mounted) return;
    if (dias.isEmpty) {
      avisar(sinPases);
      return;
    }
    final eleccion = await showDialog<({Set<String> meses, bool xlsx})>(
      context: context,
      builder: (_) => DialogoExportar(diasPorMes: dias, zip: true),
    );
    if (eleccion == null) return;
    final zip = zipDelGrupo(
      nombreGrupo: nombreGrupo,
      alumnos: (grupo.data()?['alumnos'] as List?) ?? const [],
      duales: dualesDe(grupo.data()?['duales']),
      delGrupo: delGrupo,
      meses: eleccion.meses,
      xlsx: eleccion.xlsx,
    );
    if (zip == null) {
      avisar(sinPases);
      return;
    }
    final uri = await FilePicker.saveFile(
      fileName: zip.nombre,
      bytes: zip.bytes,
      mimeType: 'application/zip',
      dialogTitle: 'Guardar asistencias del grupo',
    );
    // En web la descarga siempre devuelve null; en Android null = canceló.
    if (kIsWeb) {
      avisar('Se descargó ${zip.nombre}');
    } else if (uri != null) {
      avisar('Se guardó ${zip.nombre}');
    }
  } catch (e) {
    avisar('No se pudo exportar: $e');
  }
}
