# PaseLista

App de lista de asistencia por clase para una escuela. Proyecto de servicio social de un equipo de 3
estudiantes; Ricardo (Ricky182771) es el líder técnico y revisa todos los PR.
**Entrega: miércoles 9 de diciembre de 2026** (límite: antes del 10).

## Stack

- Flutter, solo **Android y web**. No hay iOS, Linux, Windows ni macOS: los profes con iPhone y
  quienes usan computadora entran por la versión web.
- Firebase, proyecto `paselista-9326a`, plan **Spark** (gratuito). **No hay Cloud Functions ni custom
  claims** (requieren el plan de pago): toda la lógica vive en la app y los permisos en `firestore.rules`.
- Firebase Auth con Google, Cloud Firestore y Firebase Hosting (sirve `build/web`).
- Android se distribuye como **APK directo**, sin Google Play. `applicationId`:
  `io.github.ricky182771.app_lista_asistencia`.

## Comandos

```bash
flutter pub get
flutter analyze                    # debe salir sin errores antes de cada commit
flutter test                       # debe pasar antes de cada commit
flutter run -d chrome              # web (Chromium vía CHROME_EXECUTABLE)
flutter run                        # Android con el celular conectado
firebase emulators:start           # Auth 9099, Firestore 8080, Hosting 5000
npm --prefix test/rules install    # una vez: dependencias de las pruebas de reglas
firebase emulators:exec --only firestore "npm --prefix test/rules test"   # pruebas de firestore.rules
firebase deploy --only firestore:rules,firestore:indexes
flutter build apk --release
scripts/publicar-apk.sh "Notas"    # desde main: sube el APK a GitHub Releases (ver README)
flutter build web && firebase deploy --only hosting
```

Para correr la web en otro puerto no uses el 8080: es del emulador de Firestore.

## Roles

| Rol | Valor en `rol` | Qué hace |
| --- | --- | --- |
| Profesor | `profesor` | Pasa lista de sus clases y edita pases de los últimos 28 días |
| Encargado de orden | `orden` | Ve ausentes por grupo y copia un mensaje para el grupo de padres; consulta la vista mensual de cualquier clase y la exporta; activa o quita el modo dual de un alumno; pasa lista de hoy de cualquier clase como suplente. Fuera de eso solo lee |
| Administrativo | `admin` | Sube listas en CSV, da de alta clases, renombra o elimina grupos e invita usuarios; consulta la vista mensual de cualquier clase y la exporta (sin editar pases); pasa lista de hoy de cualquier clase como suplente |

Los alumnos no usan la app. Entra solo quien tiene invitación: el admin crea `invitaciones/{correo}` y,
en el primer inicio de sesión, la app crea `usuarios/{uid}` con el rol de la invitación. El primer
admin se crea a mano en la consola de Firebase.

## Modelo de datos (Firestore)

```
usuarios/{uid}               nombre, email, fotoUrl, rol
invitaciones/{email}         rol, creadoPor                  // ID = correo en minúsculas
grupos/{grupoId}             nombre, profesores: [uid], alumnos: [{num, nombre, activo}], duales: [num]
clases/{id generado}         profesorUid, profesorNombre, grupoId, materia, salon (el de siempre)
pases/{claseId}_{fecha}      claseId, grupoId, profesorUid, materia, salon (el real de ese día),
                             fecha "AAAA-MM-DD", marcadoEn, enviadoEn, editadoEn,
                             estados: { "<N.L>": 0 | 1 | 2 | 3 },
                             suplenteUid, suplenteNombre      // solo si lo pasó un suplente
config/app                   versionActual, buildActual, buildMinimo (opcional), urlApk
```

- **Estados de asistencia:** `0` presente, `1` falta, `2` falta justificada (sin motivo, solo la marca),
  `3` dual (cuenta como asistencia).
- **Modo dual:** `grupos.duales` son los N.L en modo dual, aparte de `alumnos` para que
  `guardarAlumnos`, el reemplazo por CSV y los lotes de grupos no lo borren. Lo cambian el admin (botón junto
  al ⋮ de cada alumno) y el encargado de orden (lista de alumnos del detalle del grupo) con
  `arrayUnion`/`arrayRemove` sin `await` (`cambiarDual`); las reglas dejan a orden tocar solo `duales`. Un pase
  nuevo pone en dual a los duales (`estadosIniciales`) y su ciclo al tocar es 3→0→1→2→3; los demás siguen
  0→1→2→0 y un 3 de quien ya no es dual vuelve a presente. "Dual" sale en la leyenda solo si el grupo tiene
  duales. En los archivos exportados es la letra D (blanca sobre azul) con su columna Dual.
- **Una clase = profesor + grupo + materia.** Un profe puede dar varias materias al mismo grupo; lo que no
  se repite es el mismo profe con la misma materia en un grupo (`materiaRepetida`, sin distinguir
  mayúsculas ni acentos). El ID lo genera Firestore en el cliente (`collection('clases').doc()`) al dar de
  alta, así la materia y el salón se corrigen con un `update()` sin cambiar el ID del que dependen los
  pases. Hay clases viejas con ID `{profesorUid}_{grupoId}`: siguen sirviendo porque todo usa `doc.id`.
- `clases.profesorNombre` es una copia de `usuarios/{profesorUid}.nombre`, porque el encargado de orden
  no puede leer `usuarios` (las reglas solo dejan al admin y a cada quien su documento). La pone el admin al
  dar de alta la clase, y `AdminHome` la llena en clases viejas y la corrige si el profe cambió de nombre
  (`nombresDesactualizados`), así que se pone al día la próxima vez que un admin abre la app. Si el profe
  pierde el acceso, su clase conserva el último nombre.
- **Un pase por clase por día.** Una materia que dura dos módulos seguidos es un solo pase.
- `grupos.profesores` lo mantiene el admin en el mismo `WriteBatch` con el que crea o borra una clase;
  las reglas lo usan para que un profe solo lea sus grupos. Al borrar una clase, el profe solo sale de
  `profesores` si ya no le queda otra clase con ese grupo (`quitarProfeDelGrupo`).
- **Renombrar grupo** = `update()` solo de `nombre`. El ID (que sale de `idGrupo(nombre)` al importar)
  **no cambia**, porque de él dependen `clases.grupoId` y `pases.grupoId`: un grupo renombrado conserva el
  ID de su nombre original. Por eso no se repiten nombres (`errorRenombrar`, `grupoConMismoNombre`, sin
  distinguir mayúsculas, acentos ni símbolos) y el importador revisa nombres **y** IDs.
- **Eliminar grupo** (`borrarGrupo`, menú ⋮ en la lista de grupos y en la pantalla del grupo) borra en
  cascada sus pases, sus clases y el grupo, en lotes de 400 (límite de `WriteBatch`: 500). Es lo único que
  **sí** espera con `await` y **pide internet**: clases y pases se leen con `Source.server`, porque la
  caché podría no tener todos los pases y quedarían huérfanos. El grupo va en el último lote: si algo
  falla a medio camino, sigue en la lista y se reintenta. Después de borrar las clases ya no entra ningún
  pase atrasado (las reglas piden que la clase exista), y un repaso final borra los que llegaron mientras
  tanto. Se confirma escribiendo el nombre del grupo (`confirmaNombre`). No se puede deshacer.
- **Reasignar una clase a otro profe** (`reasignarClase`, al editar la clase en la pantalla del grupo y
  cambiar el profesor): como el borrado de grupo, **espera con `await` y pide internet**, porque lee del
  servidor (`Source.server`) las clases del grupo y los pases de la clase. Un `WriteBatch` actualiza la
  clase (profe, `profesorNombre`, materia, salón), `grupos.profesores` (entra el nuevo; sale el anterior
  si ya no le queda otra clase con ese grupo) y los primeros 395 pases (`profesorUid`); el resto, en lotes
  de 400. Los pases ya hechos pasan al profe nuevo para que vea todo el historial. **Reglas:** el admin
  puede hacer `update()` de un pase solo si cambia únicamente `profesorUid` y es el que la clase tiene al
  terminar el batch (`getAfter`). Al final hace un **repaso** (hasta 3 vueltas) de los pases que siguen a
  nombre del profe anterior. Reintentar es seguro: solo mueve los pases que aún no son del profe nuevo.
  **Pendiente de comprobar en producción:** el emulador no aplica el límite de 20 lecturas de reglas por
  batch; prueba reasignar una clase con más de 20 pases. Si Firestore rechaza el batch, no queda nada a
  medias. **Hay que desplegar las reglas antes de usar la app nueva.**
- **Quitar acceso** = borrar `usuarios/{uid}` + `invitaciones/{correo}` en el mismo `WriteBatch`. Si
  solo se borra el usuario, la invitación sigue y la persona se da de alta sola al volver a entrar.
- **Cambiar rol** (`cambiarRol`, menú ⋮ del usuario) actualiza `usuarios/{uid}.rol` y `invitaciones/{correo}.rol`
  (con `merge`: el primer admin puede no tener invitación) en el mismo `WriteBatch`; el usuario ve su
  pantalla nueva al instante. Candados en `errorCambioRol`: nadie cambia su propio rol y un profe con clases
  no cambia de rol hasta que se reasignen o se borren.
- Los IDs de `pases` son **determinísticos** para que un reintento sin internet no duplique documentos.
  Los de `clases` ya no: se generan una sola vez en el cliente, y un reintento reusa ese mismo ID.
- Editar un pase es un `update()` que solo toca `estados` y `editadoEn`
  (`{'estados.3': 2, 'editadoEn': FieldValue.serverTimestamp()}`). Las reglas solo dejan cambiar `estados`,
  `enviadoEn` y `editadoEn`; el salón y `marcadoEn` se fijan al crear el pase. Así, un pase del mismo día
  enviado sin internet desde otro dispositivo (otra hora en `marcadoEn`) se rechaza al sincronizar y el
  original queda intacto.
- El profe puede **crear o editar** pases de hoy y de los **últimos 28 días**, nunca de fechas futuras.
- **Suplencias:** admin y orden pasan lista de **hoy** de cualquier clase (el rol `profesor` no). El pase
  sigue a nombre del titular (`profesorUid` = el de la clase), así que el titular lo ve y lo corrige como
  suyo, y lleva `suplenteUid` + `suplenteNombre` (copiado de `usuarios/{uid}` del suplente con `miNombre()`,
  de la caché, porque orden no lee `usuarios`). Mismo ID `{claseId}_{fecha}`, mismos `estadosIniciales`,
  mismo ciclo y sin `await`, como el pase del profe. Entradas (`abrirSuplencia` en `pase_dia.dart`, con
  diálogo de confirmación): el ícono "Pasar lista como suplente" de cada clase en el nivel 2 del Resumen
  (solo si la fecha es hoy) y en la pantalla del grupo (admin), y en la barra del detalle del grupo (orden,
  solo hoy; elige la clase si hay varias). `PaseDia(suplente: …)` muestra el banner, fija la fecha en hoy y
  consulta el pase sin `profesorUid`; si el pase de hoy lo pasó otra persona queda en solo lectura con
  "Ya pasó lista Prof. X a las 8:05" (`avisoPaseAjeno`); el suyo lo edita ese mismo día. Lógica pura en
  `lib/models/suplencia.dart`. **Reglas:** `create` para admin/orden con `suplenteUid` propio, nombre de 1
  a 100, profe y grupo de la clase, ID correcto, `esHoy(fecha)` (hoy con un día de margen contra UTC, como
  `editable()`) y `keys().hasOnly`; `update` solo de su propio pase, de hoy y solo `estados`/`enviadoEn`/
  `editadoEn`. Un `set()` sobre un pase existente cuenta como update, así que el suplente no reemplaza el
  del titular y el titular (sin conexión) no reemplaza el del suplente: gana el primero que sincroniza. El
  titular edita el del suplente con su regla de siempre y `suplenteUid`/`suplenteNombre` se conservan. Se
  ve en el Resumen ("Suplente: NOMBRE") y en la cabecera de la vista mensual (ícono con tooltip). El
  mensaje para padres y las exportaciones no cambian.
- Las consultas deben filtrar igual que las reglas (por ejemplo `where('profesorUid', isEqualTo: uid)`);
  si no, Firestore rechaza la consulta completa.

## Comportamiento clave

- **Sin internet:** el profe pasa lista y edita igual. Firestore guarda en caché y sincroniza solo. **No
  esperes con `await` el `set()`/`update()`**: el `Future` no se completa sin conexión. Muestra el
  estado con `metadata.hasPendingWrites`. En web la persistencia en disco se activa solo si la
  computadora no es compartida (`configurarWeb()` en `lib/services/sesion.dart`, ver abajo).
- **Computadoras compartidas (web):** "Entrar con Google" siempre muestra el selector de cuentas
  (`prompt: select_account`). La casilla "Computadora compartida" siempre empieza marcada y la elección se
  guarda en `localStorage` al tocar "Entrar con Google". Lo guardado solo lo usa `configurarWeb()` al cargar
  la página: compartida = sesión de pestaña (`Persistence.SESSION`) y caché de Firestore solo en memoria
  (además borra la de IndexedDB). En ese modo, sin internet solo se conserva lo que esté abierto en la
  pestaña: si se cierra o recarga, se pierde lo no sincronizado.
  **Riesgo que queda:** si un profe desmarca la casilla en una computadora compartida, la siguiente carga
  de la página usa caché en disco, y los datos del siguiente profe pueden quedar en IndexedDB hasta la
  carga siguiente, cuando `configurarWeb()` los borra (porque ese profe entró con la casilla marcada).
- **Teléfono (menos de 600 px de ancho, `esCompacto`):** la vista por día y la mensual usan su versión
  compacta. En la del día, el encabezado (fecha, estado, salón y leyenda) va dentro de la lista y se va
  con el scroll; el botón Enviar/Guardar queda fijo. Leyenda con cuadros chicos y "Justificada" en vez de
  "Falta justificada". En la mensual, columnas de 60 px con cabecera "lun 23" (`encabezadoDia`, la fecha
  completa en el tooltip) y nombres en letra chica en hasta dos líneas. Las filas conservan 48 px de alto.
- **Vista mensual del profe:** una columna por cada día que tiene pase (no se guarda horario), cabecera
  con la fecha `AAAA-MM-DD` (en el teléfono, "lun 23"). Palomita verde = 0, equis roja = 1, punto negro sobre amarillo pastel = 2.
  Las columnas de hace más de 28 días son de solo lectura. La columna Nombre se ensancha arrastrando su
  borde (doble clic la regresa al ancho automático; `anchoNombre()` la limita al 75 % de la pantalla). En
  web el ancho se guarda en `localStorage` (`paselista.anchoNombre`); en Android dura mientras la app esté
  abierta.
- **Herramientas avanzadas (admin):** pantalla aparte (ícono 🔧 de la barra del inicio del admin,
  `HerramientasAvanzadas`) con **Versión de la app** (ver "Actualizaciones del APK") y tres herramientas por lote que leen un CSV, lo convierten en filas
  editables y **no guardan nada hasta revisar la vista previa**. Lógica pura en `lib/models/lote_*.dart`
  (con pruebas), pantallas en `lib/screens/lote_*.dart`, piezas comunes en `lote_comun.dart`. Cada fila
  queda **lista**, **con aviso** (se guarda: posible duplicado, errata en el correo…), **con error** (hay
  que corregirla con el lápiz o quitarla con la ✕; bloquea el guardado) u **omitida** (ya existe; en gris).
  El encabezado del CSV es opcional y las columnas pueden ir en otro orden si lo traen (`leerConColumnas`).
  - **Invitar varios usuarios** (`correo,rol`): valida correos, repetidos, errata de dominio
    (`sugerirCorreo`) y quien ya tiene acceso o invitación. Escribe `invitaciones/{correo}` en lotes de 400.
  - **Importar grupos por lote** (`grupo,N.L,nombre`): un solo archivo con varios grupos. Reglas de
    alumnos como en el importador normal; un grupo que ya existe (por nombre **o** por ID, ver "Renombrar
    grupo") se omite o, si el admin lo pide, se actualiza con `compararListas` (las bajas no se borran).
  - **Dar de alta clases por lote** (`profesor,grupo,materia,salón`): el profe va por correo (o por nombre
    si es único) y debe ser `profesor` y haber entrado ya; el grupo debe existir. Misma regla de
    `materiaRepetida`; una repetida en el archivo con el mismo salón se omite y con otro salón es error.
    Cada clase son dos escrituras (clase + `grupos.profesores`), así que van en lotes de 200.
  Como el resto, **no esperan con `await`** (`avisarSiFallan` avisa si falla algún lote; reintentar es
  seguro porque lo que ya existe se omite).
- **Resumen del día (admin):** primera pestaña del inicio del admin (`ResumenDia`, lógica en
  `lib/models/resumen_dia.dart`). Une todas las clases con los pases de un día (hoy por omisión, con
  selector de fecha): "X de Y clases con pase", faltas del día, profes con clases y ningún pase y una
  tarjeta por grupo con clases (`gruposDelDia`: "4 de 6 clases con pase", faltas y, si tiene clases
  resaltadas, el ícono de alerta con "2 sin pase"). Tocar un grupo muestra sus clases con el filtro
  (Todas / Sin pase / Con pase); es un estado de `ResumenDia` (`_grupoId`), no otra ruta, para compartir
  la fecha y la escucha de `pasesDeLaFecha`; el botón atrás de Android regresa a los grupos (`PopScope`).
  Tocar una clase abre su vista mensual en solo consulta. Cada grupo tiene el botón de descarga del .zip
  (ver "Descargar el grupo completo"). **No hay horario**: una clase sin pase puede no haber tenido clase ese día,
  así que solo se resalta (`resaltar`) si alguien más pasó lista ese día; en un día sin ningún pase
  (fin de semana, festivo) no se resalta nada. Solo lee (`todasLasClases` y `pasesDeLaFecha`).
- **Inicio del admin:** tres pestañas (Resumen, Grupos y Usuarios). **Grupos**: importar CSV; cada grupo con sus alumnos y número de
  clases, y al tocarlo su pantalla con las clases. **Usuarios**: "Invitar usuario", filtro por rol
  (Todos, Profesores, Encargados de orden, Administrativos, con cuántos hay de cada uno), "Esperando su
  primer inicio de sesión" (invitaciones sin usar, con la ✕ para cancelarlas) y "Con acceso" (quitar
  acceso), con buscador (nombre, correo o rol) y el filtro "Profesores sin clases". Cada usuario tiene un
  menú ⋮ con **Cambiar rol** y **Quitar acceso** (el admin no puede hacer ninguna de las dos consigo
  mismo). Una invitación sale de "Esperando…" en cuanto esa persona entra (`invitacionesSinUsar`, que
  compara correos normalizados); la pestaña cuenta las que esperan. La cuenta y cerrar sesión van en el
  menú del avatar de la barra (`_MenuCuenta`); los otros roles siguen usando `Inicio`.
- **Vista mensual para admin y orden:** `PaseMensual(soloLectura: true)` vía `abrirConsultaMensual`. Admin
  la abre desde cada clase en la pantalla del grupo; orden, desde el detalle del grupo (ícono de calendario,
  elige la clase si hay varias). No se edita nada y las consultas van **sin** `profesorUid`
  (`pasesDelMes(null, …)`), lo que usa el índice `claseId + fecha` de `firestore.indexes.json`: hay que
  desplegarlo (`firebase deploy --only firestore:indexes`) o Firestore rechaza la consulta.
- **Exportar registro** (botón de descarga en la vista mensual, para los tres roles): lee todos los pases
  de la clase con una sola consulta (`pasesDeLaClase`), se eligen meses y formato, y se guarda con
  `FilePicker.saveFile` (en web se descarga; en Android abre "Guardar como"). **.xlsx**: una hoja por mes
  con P/F/J en los colores de la app, totales con `COUNTIF` (con el resultado ya guardado), % de
  asistencia y faltas por día; con varios meses, una hoja "Resumen" al principio. **.csv**: una sola
  tabla plana, UTF-8 con BOM, comas y CRLF. % asistencia = (P + D) / (P + F + J + D). El .xlsx lo arma
  `lib/models/xlsx.dart` sin paquetes (ZIP sin compresión); no agregues uno para esto.
- **Profe y salón en la vista de orden:** el pase de la mañana, las otras clases del día, el selector
  "Vista mensual de…" y la vista mensual en solo consulta muestran "Prof. Nombre · Salón A7"
  (`profeYSalon`). En el detalle del grupo el salón es el real del pase; en la vista mensual, el de siempre
  de la clase. El .xlsx exportado lleva lo mismo en el título de cada hoja (el nombre del archivo no).
- **Exportar asistencia del grupo** (botón en la sección "Clases" de la pantalla del grupo, solo admin): una
  sola consulta de los pases del grupo (`pasesDelGrupo`, filtra por `grupoId`, sin índice nuevo). Una fila por
  alumno con asistencias, faltas y justificadas **por clase** y los totales del grupo con el % de asistencia
  (`RegistroGrupo`, `csvGrupo`, `xlsxGrupo` en `lib/models/exportar.dart`). No lleva una columna por día
  (para eso está el registro de cada clase). Una clase borrada no entra: sus pases se conservan pero ya no
  tienen materia.
- **Descargar el grupo completo (.zip)** (botón de descarga de cada grupo en el Resumen del día y "Descargar
  todo (.zip)" en la pantalla del grupo, solo admin; `descargarZipDelGrupo` en
  `lib/screens/descargar_grupo.dart`): la misma consulta `pasesDelGrupo`, `DialogoExportar(zip: true)` y un
  .zip (`zipDelGrupo` en `lib/models/exportar.dart`, con `zipSinCompresion`) con `00 Resumen del grupo`
  (`xlsxGrupo`/`csvGrupo`) y un archivo por clase con pases en los meses elegidos (`xlsxRegistro`/`csvRegistro`,
  título "Grupo · Materia" y `profeYSalon`). Cada archivo se llama como la materia; lleva " - Profe" solo si
  otro profe da la misma materia al grupo (sin distinguir mayúsculas ni acentos), y un nombre repetido
  recibe " (2)". El .zip se llama como `nombreArchivo` (grupo + periodo).
- **Actualizaciones del APK:** el APK se publica en GitHub Releases como `PaseLista.apk` con
  `scripts/publicar-apk.sh` (ver README, "Publicar una versión"). `config/app` dice cuál es la última:
  si el `+N` de `pubspec.yaml` de este APK es menor que `buildActual`, cada inicio muestra la tarjeta
  "Ya está disponible…" (`AvisoActualizacionTarjeta`); si es menor que `buildMinimo`,
  `PuertaActualizacion` (alrededor del inicio de cada rol en `main.dart`) muestra "Actualiza la app" en
  vez del inicio. Solo en Android: la web siempre es la desplegada. Si `config/app` no existe, viene mal
  (`avisoActualizacion` exige `buildActual` numérico y `urlApk` https) o no se puede leer, no avisa ni
  bloquea. Lo lee cualquier usuario dado de alta (`registrado()` en las reglas); solo el admin lo escribe,
  desde Herramientas avanzadas → **Versión de la app** (`VersionApp`, que **lee `config/app` del servidor** y pide internet; valida con `validarConfig`: versión
  `1.2.0`, `buildActual` entero, `buildMinimo` opcional y no mayor que `buildActual`, `urlApk` https; al
  poner un `buildMinimo` nuevo pide confirmar porque bloquea a quien tenga menos) o desde la consola.
- **Mensaje para padres:** uno por grupo al día, a partir del **pase de la mañana** (el primero del día
  según `marcadoEn`). Lista solo nombres con falta sin justificar (`1`), sin materia. La app no se
  conecta a WhatsApp: genera el texto y lo copia al portapapeles.
- **Importación de CSV** (`N.L,Nombre completo`): quitar BOM, intentar UTF-8 y si falla usar `latin1`
  (Excel en Windows guarda en Windows-1252), detectar el separador (`,` `;` o tabulador), parsear con el
  paquete `csv` (nunca `split(',')`), descartar encabezado opcional y validar N.L enteros sin repetir.
  Los casos de prueba están en `test/fixtures/csv/` (ver su `LEEME.md`).

## Convenciones

- Interfaz y mensajes en **español de México**. Commits y PR en español.
- Código en `lib/models/`, `lib/services/` y `lib/screens/`. Sin paquetes de estado o navegación
  extra salvo que se justifiquen en el PR.
- Pruebas unitarias para la lógica pura (parseo de CSV, estados, fechas, armado del mensaje).
- Cualquier cambio a `firestore.rules` viene con sus pruebas en `test/rules/reglas.test.js`.
- Una rama por tarea (`feat/…`, `fix/…`, `chore/…`, `docs/…`). `main` está protegida: todo entra por PR
  con aprobación de Ricardo, con squash. Llena la plantilla `.github/pull_request_template.md`.

## Prohibido

- **El repo es público.** Nunca subir datos reales de alumnos ni de personal (nombres, correos, listas),
  ni CSV/Excel reales. Solo datos inventados en `test/fixtures/`. El `.gitignore` bloquea `*.csv` y
  `*.xlsx` fuera de esa carpeta: no lo saltes con `git add -f`.
- Nunca subir llaves de firma (`*.jks`, `key.properties`) ni cuentas de servicio de Firebase Admin.
  `firebase_options.dart` y `google-services.json` **sí** se suben: no son secretos.
- Pedir a Google más scopes que `openid email profile`. El login es solo para identificar al usuario.
- Agregar dependencias que requieran el plan de pago de Firebase (Cloud Functions, etc.).
- Cambiar `firestore.rules` sin explicarlo en el PR y probarlo en el emulador.

## Problemas conocidos

- **`google_sign_in` 7.x** cambió su API respecto a la 6. Lee el README de la versión instalada en
  `~/.pub-cache/hosted/pub.dev/google_sign_in-*/` en vez de usar ejemplos viejos. En web se usa
  `FirebaseAuth.instance.signInWithPopup(GoogleAuthProvider())`, no `google_sign_in`.
- **`ApiException: 10` en Android** = falta la SHA-1 de la llave de depuración de esa computadora en
  Firebase. Cada integrante registra la suya:
  `keytool -list -v -keystore ~/.android/debug.keystore -alias androiddebugkey -storepass android`.
- **Las reglas se despliegan solo desde `main` actualizado** (`git switch main && git pull` antes de
  `firebase deploy --only firestore:rules`). `deploy` sube el `firestore.rules` de la carpeta actual: desde
  una rama creada antes de un cambio de reglas se despliegan las reglas viejas y se deshace ese cambio en
  producción sin aviso. Si una rama de app queda atrás de un PR de reglas, actualízala con `git merge origin/main`.
- **Versión vieja en web después de desplegar:** Firebase Hosting manda `max-age=3600` por omisión y los
  archivos de Flutter web (`main.dart.js`, `flutter_bootstrap.js`) no llevan hash en el nombre, así que el
  navegador seguía usando el build anterior hasta una hora. `firebase.json` manda `Cache-Control: no-cache`
  para todo: el navegador revalida en cada carga (con ETag; si no cambió, la respuesta es un 304 vacío).
- Si `flutter create` se vuelve a correr, revisa que `.metadata` siga listando `android` **y** `web`.
- **`firebase` instalado como binario standalone** (`curl -sL firebase.tools | bash`): dentro de
  `emulators:exec` usa su propio `npm`, que falla con `/bin/sh: --: opción inválida`. Instala la CLI con
  npm (`npm i -g firebase-tools`) o corre las pruebas con `npx firebase-tools emulators:exec …`.
- Las advertencias de AGP 9 sobre `org.jetbrains.kotlin.android` vienen de los plugins de Firebase; se
  pueden ignorar hasta que los actualicen.
- **Fechas UTC contra fecha local:** las reglas comparan contra fechas en UTC y la app usa la fecha
  local de México (detrás de UTC). El margen de un día en `editable()` (29 días contra la fecha UTC)
  cubre la diferencia para que hoy−28 local se acepte a cualquier hora.
- **`resource.data` y documentos que no existen:** una regla que lee `resource.data` niega la lectura
  de un documento que no existe (`resource` es `null`). Para documentos que pueden no existir todavía
  (por ejemplo el pase de hoy), se escucha una consulta filtrada igual que las reglas en vez del
  documento.
