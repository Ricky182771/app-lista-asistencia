// Pruebas de firestore.rules. Correr con:
// firebase emulators:exec --only firestore "npm --prefix test/rules test"
import { readFileSync } from 'node:fs';
import assert from 'node:assert/strict';
import { after, before, beforeEach, describe, test } from 'node:test';
import {
  assertFails,
  assertSucceeds,
  initializeTestEnvironment,
} from '@firebase/rules-unit-testing';
import {
  arrayRemove,
  arrayUnion,
  collection,
  deleteDoc,
  doc,
  getDoc,
  getDocs,
  query,
  serverTimestamp,
  setDoc,
  setLogLevel,
  Timestamp,
  updateDoc,
  where,
  writeBatch,
} from 'firebase/firestore';

/** Fecha "AAAA-MM-DD" a `dias` de hoy (UTC, igual que timestamp.date en las reglas). */
function fecha(dias) {
  const d = new Date();
  d.setUTCDate(d.getUTCDate() + dias);
  return d.toISOString().slice(0, 10);
}

const HACE_5 = fecha(-5);

let env;

/** Contexto con sesión; por defecto correo verificado. */
const como = (uid, email = `${uid}@ejemplo.com`, verificado = true) =>
  env.authenticatedContext(uid, { email, email_verified: verificado }).firestore();

const pase = (claseId, grupoId, profesorUid, f) => ({
  claseId,
  grupoId,
  profesorUid,
  materia: 'Matemáticas',
  salon: 'A1',
  fecha: f,
  marcadoEn: serverTimestamp(),
  estados: { 1: 0, 2: 1, 3: 0 },
});

setLogLevel('silent'); // los PERMISSION_DENIED esperados ensucian la salida

before(async () => {
  env = await initializeTestEnvironment({
    projectId: 'demo-paselista',
    firestore: { rules: readFileSync(new URL('../../firestore.rules', import.meta.url), 'utf8') },
  });
});

after(() => env.cleanup());

beforeEach(async () => {
  await env.clearFirestore();
  await env.withSecurityRulesDisabled(async (ctx) => {
    const db = ctx.firestore();
    const usuario = (rol) => ({ nombre: rol, email: `${rol}@ejemplo.com`, fotoUrl: null, rol });
    await setDoc(doc(db, 'usuarios/admin'), usuario('admin'));
    await setDoc(doc(db, 'usuarios/profe'), usuario('profesor'));
    await setDoc(doc(db, 'usuarios/profe2'), usuario('profesor'));
    await setDoc(doc(db, 'usuarios/orden'), usuario('orden'));
    await setDoc(doc(db, 'invitaciones/nuevo@ejemplo.com'), { rol: 'profesor', creadoPor: 'admin' });
    await setDoc(doc(db, 'invitaciones/otro@ejemplo.com'), { rol: 'orden', creadoPor: 'admin' });
    await setDoc(doc(db, 'grupos/g1'), { nombre: '1A', profesores: ['profe'], alumnos: [] });
    await setDoc(doc(db, 'grupos/g2'), { nombre: '1B', profesores: ['profe2'], alumnos: [] });
    await setDoc(doc(db, 'clases/profe_g1'), { profesorUid: 'profe', grupoId: 'g1', materia: 'Matemáticas', salon: 'A1' });
    await setDoc(doc(db, 'clases/profe2_g2'), { profesorUid: 'profe2', grupoId: 'g2', materia: 'Historia', salon: 'B2' });
    await setDoc(doc(db, `pases/profe_g1_${HACE_5}`), pase('profe_g1', 'g1', 'profe', HACE_5));
    await setDoc(doc(db, `pases/profe2_g2_${HACE_5}`), pase('profe2_g2', 'g2', 'profe2', HACE_5));
  });
});

describe('invitaciones', () => {
  test('el admin lista y escribe', async () => {
    const db = como('admin');
    await assertSucceeds(getDocs(collection(db, 'invitaciones')));
    await assertSucceeds(setDoc(doc(db, 'invitaciones/x@ejemplo.com'), { rol: 'orden', creadoPor: 'admin' }));
  });

  test('el profe no lista ni escribe', async () => {
    const db = como('profe');
    await assertFails(getDocs(collection(db, 'invitaciones')));
    await assertFails(setDoc(doc(db, 'invitaciones/x@ejemplo.com'), { rol: 'admin', creadoPor: 'profe' }));
  });

  test('un usuario lee la suya aunque el token traiga mayúsculas, pero no la de otro', async () => {
    const db = como('nuevo', 'Nuevo@Ejemplo.COM');
    await assertSucceeds(getDoc(doc(db, 'invitaciones/nuevo@ejemplo.com')));
    await assertFails(getDoc(doc(db, 'invitaciones/otro@ejemplo.com')));
  });
});

describe('alta de usuario', () => {
  const alta = (cambios = {}) => ({
    nombre: 'Profe Nuevo',
    email: 'nuevo@ejemplo.com',
    fotoUrl: null,
    rol: 'profesor',
    ...cambios,
  });

  test('funciona con el rol invitado', async () => {
    await assertSucceeds(setDoc(doc(como('nuevo', 'Nuevo@Ejemplo.com'), 'usuarios/nuevo'), alta()));
  });

  test('acepta fotoUrl como string', async () => {
    await assertSucceeds(setDoc(doc(como('nuevo'), 'usuarios/nuevo'), alta({ fotoUrl: 'https://ejemplo.com/f.png' })));
  });

  test('se rechaza con otro rol', async () => {
    await assertFails(setDoc(doc(como('nuevo'), 'usuarios/nuevo'), alta({ rol: 'admin' })));
  });

  test('se rechaza con otro uid', async () => {
    await assertFails(setDoc(doc(como('nuevo'), 'usuarios/otro'), alta()));
  });

  test('se rechaza con el correo sin verificar', async () => {
    await assertFails(setDoc(doc(como('nuevo', 'nuevo@ejemplo.com', false), 'usuarios/nuevo'), alta()));
  });

  test('se rechaza con campos extra', async () => {
    await assertFails(setDoc(doc(como('nuevo'), 'usuarios/nuevo'), alta({ extra: true })));
  });

  test('se rechaza con un email distinto al del token', async () => {
    await assertFails(setDoc(doc(como('nuevo'), 'usuarios/nuevo'), alta({ email: 'otro@ejemplo.com' })));
  });

  test('se rechaza con nombre vacío, de más de 100 o que no es string', async () => {
    const db = como('nuevo');
    await assertFails(setDoc(doc(db, 'usuarios/nuevo'), alta({ nombre: '' })));
    await assertFails(setDoc(doc(db, 'usuarios/nuevo'), alta({ nombre: 'a'.repeat(101) })));
    await assertFails(setDoc(doc(db, 'usuarios/nuevo'), alta({ nombre: 7 })));
    await assertSucceeds(setDoc(doc(db, 'usuarios/nuevo'), alta({ nombre: 'a'.repeat(100) })));
  });

  test('acepta un nombre de 100 caracteres con acentos (size() cuenta caracteres, no bytes)', async () => {
    await assertSucceeds(setDoc(doc(como('nuevo'), 'usuarios/nuevo'), alta({ nombre: 'é'.repeat(100) })));
  });

  test('se rechaza con fotoUrl que no es string ni null', async () => {
    await assertFails(setDoc(doc(como('nuevo'), 'usuarios/nuevo'), alta({ fotoUrl: 5 })));
  });
});

describe('usuarios', () => {
  test('cada quien lee solo el suyo', async () => {
    const db = como('profe');
    await assertSucceeds(getDoc(doc(db, 'usuarios/profe')));
    await assertFails(getDoc(doc(db, 'usuarios/admin')));
    await assertFails(getDocs(collection(db, 'usuarios')));
  });

  test('el admin lee todos y puede borrar', async () => {
    const db = como('admin');
    await assertSucceeds(getDocs(collection(db, 'usuarios')));
    await assertSucceeds(deleteDoc(doc(db, 'usuarios/profe2')));
  });

  // Cambiar rol (pestaña Usuarios del admin): el usuario y su invitación en el mismo batch.
  test('el admin cambia el rol de otro usuario y el de su invitación; nadie más puede', async () => {
    const db = como('admin');
    const lote = writeBatch(db);
    lote.update(doc(db, 'usuarios/profe2'), { rol: 'orden' });
    lote.set(doc(db, 'invitaciones/profe2@ejemplo.com'), { rol: 'orden' }, { merge: true });
    await assertSucceeds(lote.commit());
    assert.equal((await getDoc(doc(db, 'usuarios/profe2'))).data().rol, 'orden');
    assert.equal((await getDoc(doc(db, 'invitaciones/profe2@ejemplo.com'))).data().rol, 'orden');

    // Un profe no se sube el rol a sí mismo ni cambia el de otro.
    await assertFails(updateDoc(doc(como('profe'), 'usuarios/profe'), { rol: 'admin' }));
    await assertFails(updateDoc(doc(como('profe'), 'usuarios/orden'), { rol: 'profesor' }));
    await assertFails(updateDoc(doc(como('orden'), 'usuarios/orden'), { rol: 'admin' }));
  });
});

describe('grupos y clases', () => {
  test('el profe solo lee sus grupos', async () => {
    const db = como('profe');
    await assertSucceeds(getDoc(doc(db, 'grupos/g1')));
    await assertFails(getDoc(doc(db, 'grupos/g2')));
    await assertSucceeds(getDocs(query(collection(db, 'grupos'), where('profesores', 'array-contains', 'profe'))));
    await assertFails(getDocs(collection(db, 'grupos')));
  });

  test('el profe solo lee sus clases', async () => {
    const db = como('profe');
    await assertSucceeds(getDoc(doc(db, 'clases/profe_g1')));
    await assertFails(getDoc(doc(db, 'clases/profe2_g2')));
    await assertSucceeds(getDocs(query(collection(db, 'clases'), where('profesorUid', '==', 'profe'))));
    await assertFails(getDocs(collection(db, 'clases')));
  });

  test('orden lee todo pero no escribe', async () => {
    const db = como('orden');
    await assertSucceeds(getDocs(collection(db, 'grupos')));
    await assertSucceeds(getDocs(collection(db, 'clases')));
    await assertSucceeds(getDocs(collection(db, 'pases')));
    await assertFails(setDoc(doc(db, 'grupos/g3'), { nombre: '1C', profesores: [], alumnos: [] }));
    await assertFails(setDoc(doc(db, 'clases/orden_g1'), { profesorUid: 'orden', grupoId: 'g1' }));
    await assertFails(updateDoc(doc(db, `pases/profe_g1_${HACE_5}`), { 'estados.1': 1 }));
  });
});

describe('modo dual', () => {
  test('admin y orden activan y quitan duales', async () => {
    await assertSucceeds(updateDoc(doc(como('orden'), 'grupos/g1'), { duales: arrayUnion(3) }));
    await assertSucceeds(updateDoc(doc(como('admin'), 'grupos/g1'), { duales: arrayUnion(5) }));
    await assertSucceeds(updateDoc(doc(como('orden'), 'grupos/g1'), { duales: arrayRemove(3) }));
    const g1 = await getDoc(doc(como('admin'), 'grupos/g1'));
    assert.deepEqual(g1.data().duales, [5]);
  });

  test('orden no toca nada más que duales, ni pone algo que no es lista', async () => {
    const db = como('orden');
    await assertFails(updateDoc(doc(db, 'grupos/g1'), { duales: arrayUnion(3), nombre: 'X' }));
    await assertFails(updateDoc(doc(db, 'grupos/g1'), { alumnos: [] }));
    await assertFails(updateDoc(doc(db, 'grupos/g1'), { duales: 3 }));
    await assertFails(setDoc(doc(db, 'grupos/g3'), { duales: [] }));
    await assertFails(deleteDoc(doc(db, 'grupos/g1')));
  });

  test('el profe no cambia duales', async () => {
    await assertFails(updateDoc(doc(como('profe'), 'grupos/g1'), { duales: arrayUnion(3) }));
  });

  test('un pase con estado dual (3) entra y se edita', async () => {
    const db = como('profe');
    await assertSucceeds(setDoc(doc(db, `pases/profe_g1_${fecha(0)}`),
      { ...pase('profe_g1', 'g1', 'profe', fecha(0)), estados: { 1: 3, 2: 0 } }));
    await assertSucceeds(updateDoc(doc(db, `pases/profe_g1_${HACE_5}`), { 'estados.1': 3 }));
  });
});

describe('renombrar y eliminar un grupo completo', () => {
  /** Lo mismo que hace `borrarGrupo`: pases, luego clase y grupo. */
  const borrarG1 = (db) => {
    const lote = writeBatch(db);
    lote.delete(doc(db, `pases/profe_g1_${HACE_5}`));
    lote.delete(doc(db, 'clases/profe_g1'));
    lote.delete(doc(db, 'grupos/g1'));
    return lote.commit();
  };

  test('el admin renombra un grupo', async () => {
    await assertSucceeds(updateDoc(doc(como('admin'), 'grupos/g1'), { nombre: '1A Matutino' }));
  });

  test('profe y orden no renombran', async () => {
    await assertFails(updateDoc(doc(como('profe'), 'grupos/g1'), { nombre: 'X' }));
    await assertFails(updateDoc(doc(como('orden'), 'grupos/g1'), { nombre: 'X' }));
  });

  test('el admin consulta los pases del grupo y borra pases, clases y grupo', async () => {
    const db = como('admin');
    await assertSucceeds(getDocs(query(collection(db, 'pases'), where('grupoId', '==', 'g1'))));
    await assertSucceeds(getDocs(query(collection(db, 'clases'), where('grupoId', '==', 'g1'))));
    await assertSucceeds(borrarG1(db));
  });

  test('profe y orden no eliminan grupos', async () => {
    await assertFails(borrarG1(como('profe')));
    await assertFails(borrarG1(como('orden')));
  });

  test('borrada la clase, un pase atrasado de esa clase ya no entra', async () => {
    await assertSucceeds(borrarG1(como('admin')));
    await assertFails(setDoc(doc(como('profe'), `pases/profe_g1_${fecha(-1)}`),
      pase('profe_g1', 'g1', 'profe', fecha(-1))));
  });
});

describe('pases', () => {
  const crear = (f) =>
    setDoc(doc(como('profe'), `pases/profe_g1_${f}`), pase('profe_g1', 'g1', 'profe', f));

  // Vista mensual y exportar: admin y orden consultan por clase sin filtrar por profe; el profe no puede.
  test('admin y orden consultan los pases de una clase solo por claseId', async () => {
    const porClase = (db, ...filtros) =>
      getDocs(query(collection(db, 'pases'), where('claseId', '==', 'profe_g1'), ...filtros));
    const delMes = [where('fecha', '>=', fecha(-40)), where('fecha', '<', fecha(1))];
    await assertSucceeds(porClase(como('admin'), ...delMes));
    await assertSucceeds(porClase(como('orden'), ...delMes));
    await assertSucceeds(porClase(como('orden')));
    await assertFails(porClase(como('profe'), ...delMes));
    await assertSucceeds(porClase(como('profe'), where('profesorUid', '==', 'profe'), ...delMes));
  });

  test('el profe crea un pase de hoy y uno de hace 27 días', async () => {
    await assertSucceeds(crear(fecha(0)));
    await assertSucceeds(crear(fecha(-27)));
  });

  // Antes se comparaba contra la hora exacta y −28 se rechazaba siempre; ahora se compara por día.
  test('el profe crea un pase de hace 28 días sin importar la hora', async () => {
    await assertSucceeds(crear(fecha(-28)));
  });

  test('se rechaza un pase con el grupoId de otro grupo', async () => {
    const f = fecha(0);
    await assertFails(setDoc(doc(como('profe'), `pases/profe_g1_${f}`), pase('profe_g1', 'g2', 'profe', f)));
  });

  test('se rechaza un pase cuyo ID no es {claseId}_{fecha}', async () => {
    const db = como('profe');
    const f = fecha(0);
    await assertFails(setDoc(doc(db, `pases/profe_g1_${fecha(-1)}`), pase('profe_g1', 'g1', 'profe', f)));
    await assertFails(setDoc(doc(db, 'pases/x7Kq2'), pase('profe_g1', 'g1', 'profe', f)));
  });

  test('se rechaza un pase sobre la clase de otro profe aunque ponga su propio profesorUid', async () => {
    const f = fecha(0);
    await assertFails(setDoc(doc(como('profe'), `pases/profe2_g2_${f}`), pase('profe2_g2', 'g2', 'profe', f)));
  });

  test('se rechazan uno de hace 30 días y uno de mañana', async () => {
    await assertFails(crear(fecha(-30)));
    await assertFails(crear(fecha(1)));
  });

  test('al editar solo puede cambiar estados y marcas de tiempo', async () => {
    const ref = doc(como('profe'), `pases/profe_g1_${HACE_5}`);
    await assertSucceeds(updateDoc(ref, { 'estados.3': 2, editadoEn: serverTimestamp() }));
    await assertFails(updateDoc(ref, { salon: 'B2' }));
    await assertFails(updateDoc(ref, { fecha: fecha(-1) }));
    await assertFails(updateDoc(ref, { profesorUid: 'profe2' }));
    await assertFails(updateDoc(ref, { grupoId: 'g2' }));
    await assertFails(updateDoc(ref, { claseId: 'profe2_g2' }));
  });

  test('marcadoEn queda fijo: no se edita', async () => {
    const ref = doc(como('profe'), `pases/profe_g1_${HACE_5}`);
    await assertFails(updateDoc(ref, { marcadoEn: Timestamp.now() }));
  });

  test('un pase del mismo día enviado desde otro dispositivo no reemplaza al original', async () => {
    const f = fecha(0);
    const ref = doc(como('profe'), `pases/profe_g1_${f}`);
    const original = { ...pase('profe_g1', 'g1', 'profe', f), marcadoEn: Timestamp.fromMillis(1000) };
    await assertSucceeds(setDoc(ref, original));
    // Otro dispositivo: otra hora en marcadoEn y otros estados
    await assertFails(setDoc(ref, { ...original, marcadoEn: Timestamp.fromMillis(2000), estados: { 1: 1, 2: 1, 3: 1 } }));
    // Reintento del mismo envío (se perdió la confirmación): misma hora, sí pasa
    await assertSucceeds(setDoc(ref, { ...original, enviadoEn: serverTimestamp() }));
    // Guardar cambios no toca marcadoEn
    await assertSucceeds(updateDoc(ref, { 'estados.2': 2, editadoEn: serverTimestamp() }));
  });

  test('no edita pases de otro profe', async () => {
    const ref = doc(como('profe'), `pases/profe2_g2_${HACE_5}`);
    await assertFails(updateDoc(ref, { 'estados.1': 1, editadoEn: serverTimestamp() }));
  });
});

describe('suplencias', () => {
  const HOY = fecha(0);
  /** Lo que manda la app de un suplente: el pase de la clase de `profe` a su nombre, más quién lo pasó. */
  const deSuplente = (uid, f = HOY, extra = {}) => ({
    ...pase('profe_g1', 'g1', 'profe', f),
    enviadoEn: serverTimestamp(),
    suplenteUid: uid,
    suplenteNombre: `Suplente ${uid}`,
    ...extra,
  });
  const crear = (uid, f = HOY, extra = {}, id = `profe_g1_${f}`) =>
    setDoc(doc(como(uid), `pases/${id}`), deSuplente(uid, f, extra));
  const editar = (uid, id, campos = { 'estados.2': 2, editadoEn: serverTimestamp() }) =>
    updateDoc(doc(como(uid), `pases/${id}`), campos);

  test('admin y orden crean el pase de hoy de una clase ajena', async () => {
    await assertSucceeds(crear('admin'));
    await assertSucceeds(setDoc(doc(como('orden'), `pases/profe2_g2_${HOY}`), {
      ...pase('profe2_g2', 'g2', 'profe2', HOY),
      suplenteUid: 'orden',
      suplenteNombre: 'Orden',
    }));
  });

  test('se rechaza con datos que no cuadran', async () => {
    await assertFails(crear('admin', HOY, { suplenteUid: 'orden' }));
    await assertFails(crear('admin', HOY, { profesorUid: 'profe2' }));
    await assertFails(crear('admin', HOY, { grupoId: 'g2' }));
    await assertFails(crear('admin', HOY, {}, `profe_g1_${fecha(-1)}`));
    await assertFails(crear('admin', HOY, {}, 'x7Kq2'));
    await assertFails(crear('admin', fecha(-2)));
    await assertFails(crear('admin', fecha(1)));
    await assertFails(crear('admin', HOY, { otro: 1 }));
    await assertFails(crear('admin', HOY, { suplenteNombre: '' }));
    await assertFails(crear('admin', HOY, { suplenteNombre: 'x'.repeat(101) }));
    await assertFails(crear('admin', HOY, { suplenteNombre: 7 }));
  });

  test('el profe no crea pases de suplente de una clase que no es suya', async () => {
    await assertFails(setDoc(doc(como('profe2'), `pases/profe_g1_${HOY}`), deSuplente('profe2')));
  });

  test('el suplente edita su pase de hoy, solo estados', async () => {
    await assertSucceeds(crear('orden'));
    await assertSucceeds(editar('orden', `profe_g1_${HOY}`));
    await assertFails(editar('orden', `profe_g1_${HOY}`, { profesorUid: 'profe2' }));
    await assertFails(editar('orden', `profe_g1_${HOY}`, { suplenteUid: 'admin' }));
    await assertFails(editar('orden', `profe_g1_${HOY}`, { suplenteNombre: 'Otro' }));
  });

  test('el suplente no edita uno de días anteriores, del titular ni de otro suplente', async () => {
    const ayer = fecha(-2);
    await env.withSecurityRulesDisabled((ctx) =>
      setDoc(doc(ctx.firestore(), `pases/profe_g1_${ayer}`), deSuplente('orden', ayer)));
    await assertFails(editar('orden', `profe_g1_${ayer}`));
    await assertFails(editar('orden', `profe_g1_${HACE_5}`)); // del titular
    await assertSucceeds(crear('admin'));
    await assertFails(editar('orden', `profe_g1_${HOY}`)); // de otro suplente
  });

  test('el titular edita el pase del suplente sin borrar quién lo pasó', async () => {
    await assertSucceeds(crear('orden'));
    await assertSucceeds(editar('profe', `profe_g1_${HOY}`));
    // Un set() del titular (otro dispositivo, sin conexión) quitaría suplenteUid: se rechaza.
    await assertFails(setDoc(doc(como('profe'), `pases/profe_g1_${HOY}`), pase('profe_g1', 'g1', 'profe', HOY)));
    const guardado = await getDoc(doc(como('profe'), `pases/profe_g1_${HOY}`));
    assert.equal(guardado.data().suplenteUid, 'orden');
    assert.equal(guardado.data().estados[2], 2);
  });

  test('el pase ya creado por el titular no se reemplaza con un set() del suplente', async () => {
    await assertSucceeds(setDoc(doc(como('profe'), `pases/profe_g1_${HOY}`), pase('profe_g1', 'g1', 'profe', HOY)));
    await assertFails(crear('admin'));
    await assertFails(crear('orden'));
  });
});

describe('reasignar una clase a otro profe', () => {
  /** Lo mismo que hace `reasignarClase`: la clase, el grupo y los pases, en un solo batch. */
  const reasignar = (db, pasesIds, nuevo = 'profe2', destinoPases = nuevo) => {
    const lote = writeBatch(db);
    lote.update(doc(db, 'clases/profe_g1'), { profesorUid: nuevo, profesorNombre: 'Otro' });
    lote.update(doc(db, 'grupos/g1'), { profesores: ['profe', nuevo] });
    for (const id of pasesIds) lote.update(doc(db, `pases/${id}`), { profesorUid: destinoPases });
    return lote.commit();
  };
  const PASE = `profe_g1_${HACE_5}`;

  test('el admin pasa la clase y sus pases al profe nuevo, que los ve; el anterior ya no', async () => {
    await assertSucceeds(reasignar(como('admin'), [PASE]));
    await assertSucceeds(getDoc(doc(como('profe2'), `pases/${PASE}`)));
    await assertFails(getDoc(doc(como('profe'), `pases/${PASE}`)));
    // y el profe nuevo ya puede corregir el pase (es suyo y está dentro de los 28 días)
    await assertSucceeds(updateDoc(doc(como('profe2'), `pases/${PASE}`),
      { 'estados.3': 2, editadoEn: serverTimestamp() }));
  });

  test('los pases solo pueden ir al profe que la clase tiene al terminar el batch', async () => {
    // la clase pasa a profe2 pero el pase se manda a otra persona
    await assertFails(reasignar(como('admin'), [PASE], 'profe2', 'orden'));
    // el pase cambia de dueño sin que cambie la clase
    await assertFails(updateDoc(doc(como('admin'), `pases/${PASE}`), { profesorUid: 'profe2' }));
  });

  test('un rezagado se puede mover después de reasignar la clase (reintento)', async () => {
    await assertSucceeds(reasignar(como('admin'), []));
    await assertSucceeds(updateDoc(doc(como('admin'), `pases/${PASE}`), { profesorUid: 'profe2' }));
  });

  test('el admin no cambia nada más de un pase', async () => {
    const ref = doc(como('admin'), `pases/${PASE}`);
    await assertFails(updateDoc(ref, { 'estados.1': 1 }));
    await assertFails(updateDoc(ref, { salon: 'Z9' }));
    await assertFails(updateDoc(ref, { claseId: 'profe2_g2' }));
    await assertFails(updateDoc(ref, { profesorUid: 'profe', grupoId: 'g2' }));
  });

  test('profe y orden no reasignan', async () => {
    await assertFails(reasignar(como('profe'), [PASE]));
    await assertFails(reasignar(como('profe2'), [PASE]));
    await assertFails(reasignar(como('orden'), [PASE]));
  });

  // OJO: el emulador NO aplica el límite de 20 lecturas (get/getAfter/exists) por batch de producción, así
  // que esta prueba solo comprueba la lógica con muchos pases. Que en producción quepa depende de que
  // Firestore reutilice las lecturas repetidas de los mismos documentos (usuarios/{admin} y clases/{id}).
  // Pendiente: probarlo a mano con una clase de más de 20 pases.
  test('un batch de 395 pases de la misma clase pasa la lógica de las reglas (el emulador no aplica el límite de lecturas)', async () => {
    const ids = [];
    await env.withSecurityRulesDisabled(async (ctx) => {
      const db = ctx.firestore();
      for (let i = 0; i < 395; i++) {
        ids.push(`profe_g1_masivo${i}`);
        await setDoc(doc(db, `pases/profe_g1_masivo${i}`), pase('profe_g1', 'g1', 'profe', fecha(-i % 28)));
      }
    });
    await assertSucceeds(reasignar(como('admin'), ids));
  });
});

describe('config', () => {
  const config = { versionActual: '1.1.0', buildActual: 2, urlApk: 'https://ejemplo.com/PaseLista.apk' };

  beforeEach(() =>
    env.withSecurityRulesDisabled((ctx) => setDoc(doc(ctx.firestore(), 'config/app'), config)));

  test('cualquier usuario dado de alta la lee', async () => {
    for (const uid of ['admin', 'profe', 'orden']) {
      await assertSucceeds(getDoc(doc(como(uid), 'config/app')));
    }
  });

  test('la lectura de un documento que aún no existe también pasa (la app escucha config/app desde el día uno)', async () => {
    await assertSucceeds(getDoc(doc(como('profe'), 'config/otro')));
  });

  test('sin sesión o sin estar dado de alta no se lee', async () => {
    await assertFails(getDoc(doc(env.unauthenticatedContext().firestore(), 'config/app')));
    await assertFails(getDoc(doc(como('desconocido'), 'config/app')));
  });

  test('solo el admin la escribe', async () => {
    await assertSucceeds(setDoc(doc(como('admin'), 'config/app'), { ...config, buildActual: 3 }));
    await assertFails(setDoc(doc(como('profe'), 'config/app'), { ...config, buildMinimo: 99 }));
    await assertFails(updateDoc(doc(como('orden'), 'config/app'), { urlApk: 'https://otro.com/x.apk' }));
    await assertFails(deleteDoc(doc(como('profe'), 'config/app')));
  });
});
