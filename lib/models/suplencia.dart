// Lógica pura de las suplencias (admin u orden pasan lista de una clase ajena): sin Firebase, para
// poder probarla con `flutter test`.

/// Campos que el pase de un suplente lleva además de los de siempre. [nombre] es el de
/// `usuarios/{uid}`; las reglas piden de 1 a 100 caracteres, así que sin nombre se usa el [correo].
Map<String, String> camposSuplente(String uid, String nombre, String correo) {
  final n = nombre.trim().isNotEmpty ? nombre.trim() : (correo.trim().isNotEmpty ? correo.trim() : 'Sin nombre');
  // `runes`: las reglas cuentan caracteres (code points), no unidades UTF-16.
  return {'suplenteUid': uid, 'suplenteNombre': String.fromCharCodes(n.runes.take(100))};
}

/// Quién pasó lista como suplente (`pases.suplenteNombre`); `null` en un pase normal.
String? suplenteDe(Map<String, dynamic>? pase) {
  final n = pase?['suplenteNombre'];
  return n is String && n.isNotEmpty ? n : null;
}

/// El suplente [uid] edita el pase solo si lo pasó él y es de [hoy] ("AAAA-MM-DD" local).
bool puedeEditarComoSuplente(Map<String, dynamic> pase, String uid, String hoy) =>
    pase['suplenteUid'] == uid && pase['fecha'] == hoy;

/// Aviso para el suplente cuando el pase de hoy ya lo pasó otra persona; `null` si no hay pase o es
/// suyo. [titular] es el nombre del profe de la clase y [hora] la de `marcadoEn` ya formateada.
String? avisoPaseAjeno(Map<String, dynamic>? pase, String uid, String titular, String hora) {
  if (pase == null || pase['suplenteUid'] == uid) return null;
  final quien = suplenteDe(pase) == null
      ? (titular.isEmpty ? 'el profesor' : 'Prof. $titular')
      : 'el suplente ${suplenteDe(pase)}';
  return 'Ya pasó lista $quien${hora.isEmpty ? '' : ' a las $hora'}.';
}
