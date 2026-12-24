import { useCallback, useEffect, useState } from 'react'
import { haySesion, pedir, salir, sesionDeDirector, type Cartel, type EstadoDirector } from './api'
import { Final } from './jugador'
import { ControlDePrueba, Pruebas } from './prueba'
import { Carteles, MandarEnlace, Tarjetas, type Tarjeta } from './tarjetas'
import { Boton, Cargando, falta, minuto, Pantalla, Pestanas, Tira, useAhora, useEstado } from './ui'

const ir = (ruta: string) => { location.hash = ruta }

export function Entrada({ alEntrar }: { alEntrar: () => void }) {
  const [correo, setCorreo] = useState('')
  const [clave, setClave] = useState('')
  return (
    <Pantalla quien="director" para="Para el director" titulo={<Tira>¿Quién dirige?</Tira>}>
      <form onSubmit={(ev) => ev.preventDefault()}>
        <label>Correo<input type="email" autoComplete="username" value={correo} onChange={(e) => setCorreo(e.target.value)} /></label>
        <label>Contraseña<input type="password" autoComplete="current-password" value={clave} onChange={(e) => setClave(e.target.value)} /></label>
        <Boton hacer={async () => { await sesionDeDirector(correo, clave); alEntrar() }}>Entrar</Boton>
      </form>
    </Pantalla>
  )
}

type Resumen = { id: string; nombre: string; fase: string; es_prueba: boolean }

export function Director() {
  const [dentro, setDentro] = useState<boolean>()
  const [lista, setLista] = useState<Resumen[]>()
  const [error, setError] = useState('')
  const [nombre, setNombre] = useState('')
  useEffect(() => { void haySesion().then(setDentro) }, [])
  useEffect(() => { if (dentro) pedir<Resumen[]>('mis_partidas').then(setLista, (e) => setError(e.message)) }, [dentro])
  if (dentro === false) return <Entrada alEntrar={() => setDentro(true)} />
  if (!lista) return <Cargando error={error} />
  return (
    <Pantalla quien="director" para="Para el director" titulo={<Tira>Tus partidas</Tira>}>
      {lista.length === 0 && <p>Todavía no hay ninguna.</p>}
      <ul className="lista">
        {lista.map((p) => <li key={p.id}><a href={`#/d/${p.id}`}>{p.nombre}</a> <span className="suave">{p.fase === 'final' ? 'terminada' : p.es_prueba ? 'no cuenta' : p.fase === 'registro' ? 'preparándose' : 'en marcha'}</span></li>)}
      </ul>
      <h2>Partida nueva</h2>
      <label>Nombre<input value={nombre} maxLength={60} onChange={(e) => setNombre(e.target.value)} placeholder="Fiesta de Nochevieja" /></label>
      <Boton disabled={!nombre.trim()} hacer={async () => ir(`/d/${await pedir<string>('crear_partida', { p_nombre: nombre.trim() })}`)}>Crear partida</Boton>
      <Pruebas abrir={(id) => ir(`/d/${id}`)} />
      <div className="abajo"><Boton tipo="enlace" hacer={async () => { await salir(); setLista(undefined); setDentro(false) }}>Cerrar sesión</Boton></div>
    </Pantalla>
  )
}

const PESTANAS = [['panel', 'Panel'], ['gente', 'Jugadores'], ['avisos', 'Avisos']] as const

export function PanelPartida({ id }: { id: string }) {
  const leer = useCallback(() => pedir<EstadoDirector>('estado_director', { p_partida: id }), [id])
  const { estado: e, error, leido, refrescar } = useEstado(leer, 2000)
  const ahora = useAhora(e?.partida, leido)
  const [pestana, setPestana] = useState<(typeof PESTANAS)[number][0]>('panel')
  const [tarjetas, setTarjetas] = useState<Tarjeta[]>()
  const [carteles, setCarteles] = useState(false)
  if (!e) return <Cargando error={error} />
  const hacer = (funcion: string, datos: Record<string, unknown>) => async () => { await pedir(funcion, datos); await refrescar() }
  const crearTarjetas = async (gente: { id: string; nombre: string }[]) => {
    const t: Tarjeta[] = []
    for (const j of gente) t.push({ nombre: j.nombre, qr: await pedir<string>('crear_acceso', { p_jugador: j.id }) })
    setTarjetas(t); await refrescar()
  }
  if (tarjetas) return <Tarjetas partida={e.partida.nombre} lista={tarjetas} volver={() => setTarjetas(undefined)} />
  if (carteles) return <Carteles partida={e.partida.nombre} lista={(e.estaciones ?? []).filter((c) => c.activa)} volver={() => setCarteles(false)} />
  const p = { e, ahora, hacer, refrescar, verCarteles: () => setCarteles(true) }
  const { fase, es_prueba } = e.partida
  if (fase === 'registro') return <Preparar {...p} crearTarjetas={crearTarjetas} />
  if (fase === 'repartida') return <Repartida {...p} />
  if (fase === 'final') {
    return (
      <>
        <Final e={{ clasificacion: e.clasificacion, historia: null }} />
        <div className="suelto"><a href="#/d">Tus partidas</a><Boton tipo="enlace" seguro="¿Seguro? Se borra del todo" hacer={async () => { await pedir('borrar_partida', { p_partida: id }); ir('/d') }}>Borrar esta partida</Boton></div>
      </>
    )
  }
  const pie = <Pestanas lista={PESTANAS} activa={pestana} cambiar={setPestana} />
  const cabecera = { quien: 'director', para: es_prueba ? 'Prueba, no cuenta' : 'Para el director', hora: minuto(ahora), pie } as const
  const baja = e.bajas_pendientes[0]
  const quedan = e.jugadores.filter((j) => j.estado === 'vivo' || j.estado === 'pendiente').length

  if (pestana === 'gente') {
    return (
      <Pantalla {...cabecera} titulo={<Tira>Jugadores</Tira>}>
        {e.jugadores.map((j) => (
          <details key={j.id}>
            <summary><b>{j.nombre}</b><span className="suave">{j.estado}, {j.puntos} p.</span></summary>
            {j.objetivos.map((o, i) => <p key={i}>{o.origen === 'contra' ? 'Contraataca a' : 'Busca a'} <b>{o.presa}</b>. {o.mision ?? `Misión en ${falta(o.mision_desde - ahora)}`}.</p>)}
            <Papel p={e.papeles?.[j.id]} />
            <div className="dos">
              <Boton tipo="claro" hacer={hacer('ajustar_puntos', { p_jugador: j.id, p_cantidad: 1, p_motivo: 'Decisión del director' })}>+1 punto</Boton>
              <Boton tipo="claro" hacer={hacer('ajustar_puntos', { p_jugador: j.id, p_cantidad: -1, p_motivo: 'Decisión del director' })}>−1 punto</Boton>
            </div>
            {!es_prueba && <MandarEnlace id={j.id} nombre={j.nombre} />}
            {!es_prueba && <Boton tipo="enlace" seguro="¿Seguro? Se desconecta su móvil" hacer={() => crearTarjetas([j])}>Darle un QR nuevo</Boton>}
            {!es_prueba && <p className="suave">Su enlace vale si ha cerrado la página. El QR nuevo, si ha cambiado de móvil o no recuerda su PIN.</p>}
            {j.estado !== 'retirado' && <Boton tipo="enlace" seguro="¿Seguro? No puede volver" hacer={hacer('sacar_jugador', { p_jugador: j.id })}>Sacar de la partida</Boton>}
          </details>
        ))}
      </Pantalla>
    )
  }
  if (pestana === 'avisos') return <Avisos {...p} cabecera={cabecera} />
  return (
    <Pantalla {...cabecera} titulo={baja ? <Tira>¿{baja.asesino} ha eliminado a {baja.victima}?</Tira> : <Tira grande>{e.partida.pausada ? 'En pausa' : fase === 'tregua' ? 'Tregua' : `Quedan ${quedan}`}</Tira>}>
      {baja && (
        <section>
          <p>{baja.mision}. {baja.zona && `Lugar: ${baja.zona}. `}{baja.puntos} puntos.</p>
          <p><b>{baja.victima} {baja.de_acuerdo === null ? 'aún no ha respondido.' : baja.de_acuerdo ? 'dice que sí.' : 'dice que no ha sido así.'}</b> Espera desde hace {falta(ahora - baja.pedida_en)}.</p>
          <div className="dos">
            <Boton key={`s${baja.id}`} hacer={hacer('resolver_baja', { p_baja: baja.id, p_confirmar: true })}>Sí, vale</Boton>
            <Boton key={`n${baja.id}`} tipo="claro" hacer={hacer('resolver_baja', { p_baja: baja.id, p_confirmar: false })}>No vale</Boton>
          </div>
          {e.bajas_pendientes.length > 1 && <p>Hay {e.bajas_pendientes.length - 1} más esperando.</p>}
        </section>
      )}
      <Solicitudes e={e} ahora={ahora} hacer={hacer} />
      {e.avisos?.map((a) => <p key={a.tipo}><b>{URGENTES.find(([t]) => t === a.tipo)![1]}:</b> quedan {falta(a.hasta - ahora)}.</p>)}
      {fase === 'tregua' && <p>La caza empieza en {falta(e.partida.tregua_fin! - ahora)}.</p>}
      {e.ritmo_lento && <p><b>Quince minutos sin bajas.</b> Manda un aviso para animar la noche.</p>}
      {es_prueba && <ControlDePrueba {...p} />}
      <h2>Qué ha pasado</h2>
      <ul className="lista">{e.registro.slice(0, 12).map((r) => <li key={r.id}><time>{minuto(r.en)}</time> {r.texto}</li>)}</ul>
      <div className="abajo">
        <Boton tipo="claro" hacer={hacer('pausar', { p_partida: id, p_pausada: !e.partida.pausada })}>{e.partida.pausada ? 'Reanudar' : 'Pausar la partida'}</Boton>
        <Boton tipo="enlace" seguro="¿Seguro? Se reparten los puntos" hacer={hacer('cerrar_partida', { p_partida: id })}>Terminar la partida</Boton>
        <a href="#/d">Tus partidas</a>
      </div>
    </Pantalla>
  )
}

export type PropsDirector = {
  e: EstadoDirector; ahora: number; refrescar: () => Promise<void>; verCarteles: () => void
  hacer: (funcion: string, datos: Record<string, unknown>) => () => Promise<void>
}

function Papel({ p }: { p?: NonNullable<EstadoDirector['papeles']>[string] }) {
  if (!p || (!p.rol && !p.aliado)) return null
  return (
    <p className="suave">
      {p.rol && `${p.rol}, ${p.usado ? 'habilidad usada' : 'habilidad sin usar'}. `}
      {p.aliado && `Aliado: ${p.aliado}${p.alianza === 'pendiente' ? ', aún no se han encontrado' : ''}. `}
      {p.salvoconducto && 'Lleva un salvoconducto.'}
    </p>
  )
}

/** Notas, tareas y rumores que esperan el sí del director. */
function Solicitudes({ e, ahora, hacer }: Pick<PropsDirector, 'e' | 'ahora' | 'hacer'>) {
  if (!e.solicitudes?.length) return null
  return (
    <section>
      <h2>Esperan tu respuesta</h2>
      {e.solicitudes.map((s) => (
        <section key={s.id}>
          <p><b>{s.tipo === 'anonima' ? `${s.quien} quiere publicar una nota anónima:` : s.tipo === 'rumor' ? `${s.quien} dice que ha superado el rumor:` : `${s.quien}, desde fuera:`}</b> {s.texto}</p>
          {s.tarea && <p className="suave">Tarea: {s.tarea}.</p>}
          <p className="suave">Desde hace {falta(ahora - s.en)}.{s.tipo === 'rumor' && ' Pregunta a esas dos personas.'}</p>
          <div className="dos">
            <Boton hacer={hacer('resolver_solicitud', { p_solicitud: s.id, p_aprobar: true })}>{s.tipo === 'rumor' ? 'Es verdad' : 'Publicar'}</Boton>
            <Boton tipo="claro" hacer={hacer('resolver_solicitud', { p_solicitud: s.id, p_aprobar: false })}>No</Boton>
          </div>
        </section>
      ))}
    </section>
  )
}

const URGENTES = [
  ['amnistia', 'Amnistía', 'Nadie puede eliminar durante un rato'],
  ['filtracion', 'Filtración', 'Cada uno se entera del rol de quien busca'],
  ['concurso', 'Hora de las pruebas', 'Las pruebas valen el doble durante un rato'],
  ['sin_esperas', 'Sin descanso', 'Se puede eliminar sin esperar entre una y otra'],
] as const

function Urgentes({ e, ahora, hacer, verCarteles }: PropsDirector) {
  if (!e.avisos) return null
  const activo = e.avisos.some((a) => a.hasta > ahora)
  const lista = URGENTES.filter(([t]) => (t !== 'filtracion' || e.extras?.roles) && (t !== 'concurso' || e.estaciones?.some((c) => c.activa)))
  return (
    <>
      <h2>Animar la noche</h2>
      {e.partida.fase !== 'caza' ? <p className="suave">Se podrá cuando empiece la caza.</p>
        : activo ? <p className="suave">Ya hay uno en marcha. Espera a que acabe.</p>
          : lista.map(([t, nombre, que]) => <div key={t}><Boton tipo="claro" seguro={`¿Lanzar «${nombre}»?`} hacer={hacer('lanzar_aviso', { p_partida: e.partida.id, p_tipo: t })}>{nombre}</Boton><p className="suave">{que}.</p></div>)}
      {e.estaciones?.some((c) => c.activa) && <Boton tipo="enlace" hacer={verCarteles}>Ver los carteles de las pruebas</Boton>}
    </>
  )
}

function Avisos({ e, ahora, hacer, refrescar, verCarteles, cabecera }: PropsDirector & { cabecera: Omit<Parameters<typeof Pantalla>[0], 'titulo' | 'children'> }) {
  const [texto, setTexto] = useState('')
  return (
    <Pantalla {...cabecera} titulo={<Tira>Aviso para todos</Tira>}>
      <label>Texto<textarea value={texto} maxLength={280} rows={3} onChange={(ev) => setTexto(ev.target.value)} placeholder="Brindis en el salón a las doce menos cuarto." /></label>
      <Boton disabled={!texto.trim()} hacer={async () => { await hacer('publicar', { p_partida: e.partida.id, p_texto: texto.trim() })(); setTexto('') }}>Enviar</Boton>
      <Urgentes {...{ e, ahora, hacer, refrescar, verCarteles }} />
      <h2>Ya publicado</h2>
      <ul className="lista">{e.noticias.map((n) => <li key={n.id}><time>{minuto(n.en)}</time> {n.texto}{n.en > ahora && <span className="suave"> Los demás lo verán en {falta(n.en - ahora)}.</span>}</li>)}</ul>
    </Pantalla>
  )
}

const MATERIAL = [['papel', 'Papel y bolígrafo'], ['servilletas', 'Servilletas'], ['cocina', 'Cosas de cocina'], ['aperitivos', 'Aperitivos en bolsa']] as const
type MisionCatalogo = { id: number; texto: string; puntos: number; quitada: boolean }

/** Una prueba que se puede poner en la fiesta. La de observación la escribe el director. */
function PonerPrueba({ c, poner }: { c: Cartel; poner: (activa: boolean, pregunta?: string, respuesta?: string) => Promise<void> }) {
  const [pregunta, setPregunta] = useState(c.pregunta ?? '')
  const [respuesta, setRespuesta] = useState(c.respuesta ?? '')
  const propia = c.prueba === 'observacion'
  const [abierta, setAbierta] = useState(false)
  return (
    <>
      <label><input type="checkbox" checked={c.activa || abierta} onChange={(ev) => {
        if (propia && ev.target.checked) setAbierta(true)
        else { setAbierta(false); if (c.activa || ev.target.checked) void poner(ev.target.checked) }
      }} />{c.nombre}</label>
      {propia && (c.activa || abierta) && (
        <div className="dentro">
          <p className="suave">Pregunta algo que se vea en la fiesta, con una respuesta corta.</p>
          <label className="campo">Pregunta<input value={pregunta} maxLength={200} onChange={(ev) => setPregunta(ev.target.value)} placeholder="¿Cuántos cuadros hay en el pasillo?" /></label>
          <label className="campo">Respuesta<input value={respuesta} maxLength={60} onChange={(ev) => setRespuesta(ev.target.value)} placeholder="Tres" /></label>
          <Boton tipo="claro" disabled={!pregunta.trim() || !respuesta.trim() || (c.activa && pregunta === c.pregunta && respuesta === c.respuesta)}
            hacer={async () => { await poner(true, pregunta, respuesta); setAbierta(false) }}>{c.activa ? 'Guardar cambios' : 'Añadir esta prueba'}</Boton>
        </div>
      )}
    </>
  )
}

/** Son opcionales: sin ninguna, en los móviles no sale nada de pruebas ni de carteles. */
function PruebasConCartel({ lista, poner, verCarteles }: {
  lista: Cartel[]; poner: (c: Cartel, activa: boolean, pregunta?: string, respuesta?: string) => Promise<void>; verCarteles: () => void
}) {
  const activas = lista.filter((c) => c.activa)
  const [abiertas, setAbiertas] = useState(false)
  const si = abiertas || activas.length > 0
  return (
    <>
      <fieldset className="opciones">
        <label><input type="checkbox" checked={si} onChange={async (ev) => {
          const quiere = ev.target.checked
          if (!quiere) for (const c of activas) await poner(c, false)
          setAbiertas(quiere)
        }} />Pruebas con carteles QR</label>
      </fieldset>
      {!si ? <p className="suave">Es opcional. Si las pones, tendrás que imprimir los carteles y pegarlos por la fiesta.</p> : <>
        <p>Elige cuáles. Cada una es un cartel que imprimes y pegas.</p>
        <fieldset className="opciones">
          {lista.map((c) => <PonerPrueba key={c.prueba} c={c} poner={(...datos) => poner(c, ...datos)} />)}
        </fieldset>
        <Boton tipo="claro" disabled={!activas.length} hacer={verCarteles}>Ver los carteles</Boton>
      </>}
    </>
  )
}

function Preparar({ e, hacer, refrescar, verCarteles, crearTarjetas }: PropsDirector & { crearTarjetas: (g: { id: string; nombre: string }[]) => Promise<void> }) {
  const [nombre, setNombre] = useState('')
  const [zona, setZona] = useState('')
  const [misiones, setMisiones] = useState<MisionCatalogo[]>()
  const { id, modo, material } = e.partida
  const configurar = (m: string, mat: string[]) => { void hacer('configurar', { p_partida: id, p_modo: m, p_material: mat })() }
  const faltan = e.jugadores.filter((j) => !j.dentro)
  const invitar = async () => { await pedir('invitar', { p_partida: id, p_nombre: nombre.trim() }); setNombre(''); await refrescar() }
  return (
    <Pantalla quien="director" para="Para el director" titulo={<Tira>{e.partida.nombre}</Tira>}>
      <h2>1. Quién viene</h2>
      <ul className="lista">
        {e.jugadores.map((j) => (
          <li key={j.id} className="fila"><span>{j.nombre} <span className="suave">{j.dentro ? 'ya está dentro' : 'aún no ha entrado'}</span>{j.dentro && <MandarEnlace id={j.id} nombre={j.nombre} />}</span>
            <Boton tipo="enlace" seguro="¿Seguro?" hacer={hacer('quitar_invitado', { p_jugador: j.id })}>Quitar</Boton></li>
        ))}
      </ul>
      <form onSubmit={(ev) => ev.preventDefault()}>
        <label>Nombre<input value={nombre} maxLength={30} onChange={(ev) => setNombre(ev.target.value)} /></label>
        <Boton tipo="claro" disabled={!nombre.trim()} hacer={invitar}>Añadir</Boton>
      </form>

      <h2>2. Cómo se juega</h2>
      <fieldset className="opciones">
        <label><input type="radio" name="modo" checked={modo === 'normal'} onChange={() => configurar('normal', material)} />Normal, unos 90 minutos</label>
        <label><input type="radio" name="modo" checked={modo === 'rapido'} onChange={() => configurar('rapido', material)} />Rápido, unos 60 minutos</label>
      </fieldset>
      <p><b>Qué hay en la fiesta</b></p>
      <fieldset className="opciones">
        {MATERIAL.map(([k, t]) => (
          <label key={k}><input type="checkbox" checked={material.includes(k)} onChange={(ev) => configurar(modo, ev.target.checked ? [...material, k] : material.filter((x) => x !== k))} />{t}</label>
        ))}
      </fieldset>
      <details onToggle={(ev) => { if (ev.currentTarget.open) void pedir<MisionCatalogo[]>('ver_misiones', { p_partida: id }).then(setMisiones) }}>
        <summary><b>Quitar misiones</b></summary>
        <fieldset className="opciones">
          {misiones?.map((m) => (
            <label key={m.id}><input type="checkbox" checked={!m.quitada} onChange={async (ev) => {
              const quitada = !ev.target.checked
              await pedir('quitar_mision', { p_partida: id, p_mision: m.id, p_quitada: quitada })
              setMisiones((l) => l?.map((x) => (x.id === m.id ? { ...x, quitada } : x)))
            }} />{m.texto} ({m.puntos})</label>
          ))}
        </fieldset>
      </details>

      <h2>3. Dónde se juega</h2>
      <fieldset className="opciones">
        {e.zonas.map((z) => (
          <label key={z.id} className={z.jugable ? '' : 'prohibida'}>
            <input type="checkbox" checked={z.jugable} onChange={(ev) => { void hacer('poner_zona', { p_partida: id, p_nombre: z.nombre, p_jugable: ev.target.checked })() }} />{z.nombre}
          </label>
        ))}
      </fieldset>
      <form onSubmit={(ev) => ev.preventDefault()}>
        <label>Otro sitio<input value={zona} maxLength={40} onChange={(ev) => setZona(ev.target.value)} /></label>
        <Boton tipo="claro" disabled={!zona.trim()} hacer={async () => { await hacer('poner_zona', { p_partida: id, p_nombre: zona.trim(), p_jugable: true })(); setZona('') }}>Añadir</Boton>
      </form>

      {e.extras && e.estaciones && <>
        <h2>4. Extras</h2>
        <fieldset className="opciones">
          <label><input type="checkbox" checked={e.extras.roles} onChange={(ev) => { void hacer('configurar_extras', { p_partida: id, p_roles: ev.target.checked, p_alianzas: e.extras!.alianzas })() }} />Roles, con una habilidad cada uno</label>
          <label><input type="checkbox" checked={e.extras.alianzas} onChange={(ev) => { void hacer('configurar_extras', { p_partida: id, p_roles: e.extras!.roles, p_alianzas: ev.target.checked })() }} />Alianzas por parejas</label>
        </fieldset>
        <PruebasConCartel lista={e.estaciones} verCarteles={verCarteles} poner={(c, activa, pregunta, respuesta) =>
          hacer('poner_estacion', { p_partida: id, p_prueba: c.prueba, p_activa: activa, p_pregunta: pregunta ?? null, p_respuesta: respuesta ?? null })()} />
      </>}

      <h2>{e.extras ? 5 : 4}. Tarjetas con QR</h2>
      <p>Cada persona escanea la suya. Si las creas otra vez, las anteriores dejan de valer.</p>
      <Boton tipo="claro" disabled={!faltan.length} hacer={() => crearTarjetas(faltan)}>Crear {faltan.length} {faltan.length === 1 ? 'tarjeta' : 'tarjetas'}</Boton>

      <h2>{e.extras ? 6 : 5}. Repartir</h2>
      <p>{e.jugadores.length < 4 ? 'Hacen falta al menos cuatro personas.' : faltan.length ? `Faltan por entrar: ${faltan.map((j) => j.nombre).join(', ')}.` : 'Ya están todos.'}</p>
      <Boton disabled={e.jugadores.length < 4 || !!faltan.length} hacer={hacer('repartir', { p_partida: id })}>Repartir misiones</Boton>
      <div className="abajo">
        <a href="#/d">Tus partidas</a>
        <Boton tipo="enlace" seguro="¿Seguro? Se borra del todo" hacer={async () => { await pedir('borrar_partida', { p_partida: id }); ir('/d') }}>Borrar esta partida</Boton>
      </div>
    </Pantalla>
  )
}

const Repartida = ({ e, hacer }: PropsDirector) => (
  <Pantalla quien="director" para="Para el director" titulo={<Tira>Todo repartido (stop) ¿empezamos?</Tira>}>
    <ul className="lista">
      {e.jugadores.filter((j) => j.objetivos.length).map((j) => <li key={j.id}><b>{j.nombre}</b> busca a <b>{j.objetivos[0].presa}</b>. {j.objetivos[0].mision}. <Papel p={e.papeles?.[j.id]} /></li>)}
    </ul>
    <div className="abajo">
      <Boton hacer={hacer('empezar', { p_partida: e.partida.id })}>Empezar la partida</Boton>
      <Boton tipo="claro" hacer={hacer('repartir', { p_partida: e.partida.id })}>Repartir otra vez</Boton>
      <Boton tipo="enlace" hacer={hacer('deshacer_reparto', { p_partida: e.partida.id })}>Volver a la lista</Boton>
    </div>
  </Pantalla>
)
