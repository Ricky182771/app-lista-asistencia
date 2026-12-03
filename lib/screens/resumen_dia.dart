import 'dart:async';
import 'dart:math' show max;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../models/clase.dart';
import '../models/pase.dart';
import '../models/resumen_dia.dart';
import '../models/suplencia.dart' show suplenteDe;
import '../services/pases.dart';
import 'descargar_grupo.dart';
import 'pase_dia.dart' show abrirSuplencia;
import 'pase_mensual.dart';

/// Primera pestaña del admin: qué clases ya pasaron lista en un día (hoy por omisión) y cuáles no,
/// con las faltas de cada pase. Primero una tarjeta por grupo; al tocarla, las clases de ese grupo
/// (un estado de esta pantalla, no otra ruta: comparte la fecha y la escucha de los pases). Solo lee.
/// Las clases, los grupos y los usuarios los escucha `AdminHome`; los pases del día los escucha esta
/// pantalla, porque cambian con la fecha.
class ResumenDia extends StatefulWidget {
  const ResumenDia({
    super.key,
    required this.clases,
    required this.grupos,
    required this.usuarios,
    this.errorClases,
  });

  final QuerySnapshot<Map<String, dynamic>>? clases;
  final QuerySnapshot<Map<String, dynamic>>? grupos;
  final QuerySnapshot<Map<String, dynamic>>? usuarios;
  final Object? errorClases;

  @override
  State<ResumenDia> createState() => _ResumenDiaState();
}

class _ResumenDiaState extends State<ResumenDia> {
  String _fecha = fechaLocal(DateTime.now());
  FiltroDia _filtro = FiltroDia.todas;

  /// Grupo abierto (sus clases); `null` = la lista de grupos.
  String? _grupoId;

  /// Grupo cuyo .zip se está armando.
  String? _descargando;
  QuerySnapshot<Map<String, dynamic>>? _pases;
  Object? _errorPases;
  StreamSubscription<void>? _sub;

  @override
  void initState() {
    super.initState();
    _escuchar();
  }

  void _escuchar() {
    _sub?.cancel();
    _sub = pasesDeLaFecha(_fecha).listen(
      (s) => setState(() => _pases = s),
      onError: (Object e) => setState(() => _errorPases = e),
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _cambiarFecha(String fecha) {
    if (fecha == _fecha) return;
    setState(() {
      _fecha = fecha;
      _pases = null;
      _errorPases = null;
    });
    _escuchar();
  }

  Future<void> _elegirFecha() async {
    final hoy = DateTime.now();
    final elegida = await showDatePicker(
      context: context,
      initialDate: DateTime.parse(_fecha),
      firstDate: DateTime(hoy.year - 1),
      lastDate: hoy,
    );
    if (elegida != null) _cambiarFecha(fechaLocal(elegida));
  }

  static String _hora(BuildContext context, Object? marcadoEn) => marcadoEn is Timestamp
      ? MaterialLocalizations.of(context).formatTimeOfDay(TimeOfDay.fromDateTime(marcadoEn.toDate()))
      : '';

  /// Arma el .zip del grupo; mientras tanto, todos los botones de descarga quedan deshabilitados.
  Future<void> _descargar(
    QueryDocumentSnapshot<Map<String, dynamic>> grupo,
    String nombre,
    List<Clase> clases,
    Map<String, String> nombresProfe,
  ) async {
    setState(() => _descargando = grupo.id);
    try {
      await descargarZipDelGrupo(
        context,
        grupo: grupo,
        nombreGrupo: nombre,
        clases: [
          for (final c in clases)
            if (c.grupoId == grupo.id) c,
        ],
        nombresProfe: nombresProfe,
      );
    } finally {
      if (mounted) setState(() => _descargando = null);
    }
  }

  /// El ícono de descarga de la tarjeta del grupo y de la barra del grupo abierto.
  Widget _botonDescarga(String grupoId, String nombre, List<Clase> clases, Map<String, String> nombresProfe) {
    final grupo = widget.grupos?.docs.where((g) => g.id == grupoId).firstOrNull;
    return IconButton(
      tooltip: 'Descargar asistencias del grupo (.zip)',
      onPressed: grupo == null || _descargando != null ? null : () => _descargar(grupo, nombre, clases, nombresProfe),
      icon: _descargando == grupoId
          ? const SizedBox.square(dimension: 20, child: CircularProgressIndicator(strokeWidth: 2))
          : const Icon(Icons.file_download_outlined),
    );
  }

  @override
  Widget build(BuildContext context) {
    final error = widget.errorClases ?? _errorPases;
    final clasesSnap = widget.clases;
    final pasesSnap = _pases;
    final hoy = fechaLocal(DateTime.now());
    final nombresGrupo = {
      for (final d in [...?widget.grupos?.docs]) d.id: '${d.data()['nombre'] ?? d.id}',
    };
    final nombresProfe = {
      for (final d in [...?widget.usuarios?.docs])
        if ('${d.data()['nombre'] ?? ''}'.trim().isNotEmpty) d.id: '${d.data()['nombre']}'.trim(),
    };
    final clases = [
      for (final d in [...?clasesSnap?.docs]) ?claseDe(d.id, d.data()),
    ];
    // Si al grupo abierto ya no le quedan clases (se borraron), se regresa a la lista de grupos.
    final abierto = _grupoId != null && (clasesSnap == null || clases.any((c) => c.grupoId == _grupoId))
        ? _grupoId
        : null;
    final nombreAbierto = nombresGrupo[abierto] ?? abierto ?? '';

    final cabecera = Wrap(
      spacing: 8,
      runSpacing: 8,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        OutlinedButton.icon(
          onPressed: _elegirFecha,
          icon: const Icon(Icons.calendar_today),
          label: Text(_fecha),
        ),
        if (_fecha != hoy) TextButton(onPressed: () => _cambiarFecha(hoy), child: const Text('Hoy')),
      ],
    );

    final List<Widget> cuerpo;
    if (error != null) {
      cuerpo = [Text('Error al cargar: $error')];
    } else if (clasesSnap == null || pasesSnap == null) {
      cuerpo = const [
        Padding(padding: EdgeInsets.all(16), child: Center(child: CircularProgressIndicator())),
      ];
    } else {
      final resumen = resumenDelDia(clases, [for (final d in pasesSnap.docs) d.data()]);
      cuerpo = [
        if (pasesSnap.metadata.isFromCache || clasesSnap.metadata.isFromCache)
          const ListTile(
            leading: Icon(Icons.cloud_off),
            title: Text('Sin conexión: puede faltar información reciente'),
          ),
        ...abierto == null
            ? _grupos(context, resumen, clases, nombresGrupo, nombresProfe)
            : _clasesDelGrupo(context, resumen, abierto, nombresGrupo, nombresProfe),
      ];
    }

    return PopScope(
      // El botón atrás de Android regresa a la lista de grupos en vez de salir.
      canPop: abierto == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _grupoId = null);
      },
      child: LayoutBuilder(
        builder: (context, medidas) => ListView(
          // Una llave por nivel: al entrar a un grupo empieza arriba y al regresar se recupera el scroll.
          key: PageStorageKey(abierto == null ? 'resumen' : 'resumen-grupo:$abierto'),
          // En pantallas anchas, el contenido a lo más de 720 px y centrado.
          padding: EdgeInsets.fromLTRB(
            max(16, (medidas.maxWidth - 720) / 2),
            8,
            max(16, (medidas.maxWidth - 720) / 2),
            24,
          ),
          children: [
            if (abierto != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Row(
                  children: [
                    IconButton(
                      tooltip: 'Regresar a los grupos',
                      icon: const BackButtonIcon(),
                      onPressed: () => setState(() => _grupoId = null),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        nombreAbierto,
                        style: Theme.of(context).textTheme.titleLarge,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    _botonDescarga(abierto, nombreAbierto, clases, nombresProfe),
                  ],
                ),
              ),
            cabecera,
            const SizedBox(height: 8),
            ...cuerpo,
          ],
        ),
      ),
    );
  }

  Widget _notaHorarios(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Text(
      'La app no guarda horarios: una clase sin pase puede simplemente no haber tenido '
      'clase ese día.',
      style: Theme.of(context).textTheme.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
    ),
  );

  /// Nivel 1: el resumen de la escuela y una tarjeta por grupo con clases.
  List<Widget> _grupos(
    BuildContext context,
    ResumenDelDia resumen,
    List<Clase> clases,
    Map<String, String> nombresGrupo,
    Map<String, String> nombresProfe,
  ) {
    final colores = Theme.of(context).colorScheme;
    final textos = Theme.of(context).textTheme;
    final sinPase = resumen.profesSinPase;

    return [
      if (resumen.total == 0)
        const ListTile(
          leading: Icon(Icons.class_outlined),
          title: Text('Aún no hay clases dadas de alta.'),
          subtitle: Text('Se dan de alta desde la pantalla de cada grupo, o en bloque desde '
              'Herramientas avanzadas.'),
        )
      else ...[
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${resumen.conPase} de ${resumen.total} clases con pase', style: textos.titleMedium),
                const SizedBox(height: 8),
                LinearProgressIndicator(value: resumen.conPase / resumen.total),
                const SizedBox(height: 8),
                Text('Faltas sin justificar: ${resumen.faltas} · Justificadas: ${resumen.justificadas}'),
                if (!resumen.huboPases)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      'Nadie ha pasado lista este día (fin de semana, día festivo o todavía temprano).',
                      style: textos.bodySmall?.copyWith(color: colores.onSurfaceVariant),
                    ),
                  ),
              ],
            ),
          ),
        ),
        if (sinPase.isNotEmpty)
          ExpansionTile(
            // Llave propia: sin ella comparte el lugar de PageStorage con el scroll del ListView
            // ('resumen'), que guarda un double, y al reconstruirse lee un bool y truena.
            key: const PageStorageKey('resumen-sin-pase'),
            leading: Icon(Icons.person_off_outlined, color: colores.error),
            title: Text(sinPase.length == 1
                ? '1 profesor sin ningún pase'
                : '${sinPase.length} profesores sin ningún pase'),
            childrenPadding: const EdgeInsets.only(left: 16, bottom: 8),
            expandedCrossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final uid in sinPase)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 2),
                  child: Text('• ${_lineaProfeSinPase(resumen, uid, nombresGrupo, nombresProfe)}'),
                ),
            ],
          ),
        _notaHorarios(context),
        for (final g in gruposDelDia(resumen, nombresGrupo: nombresGrupo))
          Card(
            margin: const EdgeInsets.only(top: 8),
            child: ListTile(
              leading: g.resaltadas > 0
                  ? Icon(Icons.warning_amber_rounded, color: colores.error)
                  : g.conPase == g.total
                      ? Icon(Icons.check_circle_outline, color: colores.primary)
                      : const Icon(Icons.radio_button_unchecked),
              title: Text(g.nombre),
              subtitle: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(text: '${g.conPase} de ${g.total} clases con pase · Faltas: ${g.faltas}'),
                    if (g.resaltadas > 0)
                      TextSpan(
                        text: ' · ${g.resaltadas} sin pase',
                        style: TextStyle(color: colores.error),
                      ),
                  ],
                ),
              ),
              trailing: Row(
                mainAxisSize: MainAxisSize.min,
                children: [_botonDescarga(g.grupoId, g.nombre, clases, nombresProfe), const Icon(Icons.chevron_right)],
              ),
              onTap: () => setState(() => _grupoId = g.grupoId),
            ),
          ),
      ],
    ];
  }

  /// Nivel 2: las clases del grupo abierto, con los filtros.
  List<Widget> _clasesDelGrupo(
    BuildContext context,
    ResumenDelDia resumen,
    String grupoId,
    Map<String, String> nombresGrupo,
    Map<String, String> nombresProfe,
  ) {
    final g = gruposDelDia(resumen, nombresGrupo: nombresGrupo).firstWhere((g) => g.grupoId == grupoId);
    final lista = listarDelDia(
      resumen,
      filtro: _filtro,
      grupoId: grupoId,
      nombresGrupo: nombresGrupo,
      nombresProfe: nombresProfe,
    );
    String profeDe(Clase c) => nombresProfe[c.profesorUid] ?? c.profesorNombre;
    return [
      Text(
        '${g.conPase} de ${g.total} clases con pase · Faltas sin justificar: ${g.faltas}'
        ' · Justificadas: ${g.justificadas}',
        style: Theme.of(context).textTheme.titleSmall,
      ),
      _notaHorarios(context),
      Wrap(
        spacing: 8,
        runSpacing: 4,
        children: [
          for (final f in FiltroDia.values)
            ChoiceChip(label: Text(f.etiqueta), selected: _filtro == f, onSelected: (_) => setState(() => _filtro = f)),
        ],
      ),
      const SizedBox(height: 8),
      if (lista.isEmpty)
        const ListTile(title: Text('Ninguna clase coincide con el filtro.'))
      else
        for (final c in lista) _fila(context, c, resumen, nombresGrupo, profeDe(c.clase)),
    ];
  }

  /// "Ana López: IA 3A · Matemáticas, IA 3B · Física" para la lista de profes sin pase.
  String _lineaProfeSinPase(
    ResumenDelDia resumen,
    String uid,
    Map<String, String> nombresGrupo,
    Map<String, String> nombresProfe,
  ) {
    final suyas = [for (final c in resumen.clases) if (c.clase.profesorUid == uid) c.clase];
    final nombre = nombresProfe[uid] ?? suyas.first.profesorNombre;
    final clases = [
      for (final c in suyas) '${nombresGrupo[c.grupoId] ?? c.grupoId} · ${c.materia}',
    ]..sort();
    return '${nombre.isEmpty ? 'Profesor sin nombre' : nombre}: ${clases.join(', ')}';
  }

  Widget _fila(
    BuildContext context,
    ClaseDelDia c,
    ResumenDelDia resumen,
    Map<String, String> nombresGrupo,
    String profe,
  ) {
    final clase = c.clase;
    final colores = Theme.of(context).colorScheme;
    final resaltar = resumen.resaltar(c);
    final grupo = nombresGrupo[clase.grupoId] ?? clase.grupoId;
    // El salón real de ese día va en el pase; el de siempre, en la clase.
    final salon = '${c.pase?['salon'] ?? clase.salon}';
    final detalle = [
      profeYSalon(profe, salon),
      if (c.conPase) ...[
        _hora(context, c.pase?['marcadoEn']),
        if (suplenteDe(c.pase) case final s?) 'Suplente: $s',
        'Faltas: ${c.faltas}',
        if (c.justificadas > 0) 'Justificadas: ${c.justificadas}',
      ] else
        'Sin pase',
    ].where((t) => t.isNotEmpty).join(' · ');
    final grupoDoc = widget.grupos?.docs.where((g) => g.id == clase.grupoId).firstOrNull;
    final claseDoc = widget.clases?.docs.where((d) => d.id == clase.id).firstOrNull;
    // Suplencia: solo de hoy (las reglas no dejan pasar lista de otro día como suplente).
    final suplir = grupoDoc != null && claseDoc != null && _fecha == fechaLocal(DateTime.now());
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: ListTile(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        tileColor: resaltar ? colores.errorContainer : null,
        textColor: resaltar ? colores.onErrorContainer : null,
        iconColor: resaltar ? colores.onErrorContainer : null,
        leading: Icon(
          c.conPase
              ? Icons.check_circle_outline
              : resaltar
                  ? Icons.warning_amber_rounded
                  : Icons.radio_button_unchecked,
          color: c.conPase ? colores.primary : null,
        ),
        title: Text(clase.materia),
        subtitle: Text(detalle),
        trailing: grupoDoc == null
            ? null
            : Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (suplir)
                    IconButton(
                      tooltip: 'Pasar lista como suplente',
                      icon: const Icon(Icons.how_to_reg_outlined),
                      onPressed: () => abrirSuplencia(
                        context,
                        clase: claseDoc,
                        grupo: grupoDoc,
                        titulo: '$grupo · ${clase.materia}',
                        titular: profe,
                      ),
                    ),
                  const Icon(Icons.chevron_right),
                ],
              ),
        onTap: grupoDoc == null
            ? null
            : () => abrirConsultaMensual(
                  context,
                  claseId: clase.id,
                  grupo: grupoDoc,
                  titulo: '$grupo · ${clase.materia}',
                  subtitulo: profeYSalon(profe, clase.salon),
                  mes: DateTime.parse(_fecha),
                ),
      ),
    );
  }
}
