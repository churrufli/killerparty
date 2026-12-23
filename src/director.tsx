import { useCallback, useEffect, useState } from 'react'
import { haySesion, pedir, salir, sesionDeDirector, type EstadoDirector } from './api'
import { Final } from './jugador'
import { ControlDePrueba, Pruebas } from './prueba'
import { Tarjetas, type Tarjeta } from './tarjetas'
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
  if (!e) return <Cargando error={error} />
  const hacer = (funcion: string, datos: Record<string, unknown>) => async () => { await pedir(funcion, datos); await refrescar() }
  const crearTarjetas = async (gente: { id: string; nombre: string }[]) => {
    const t: Tarjeta[] = []
    for (const j of gente) t.push({ nombre: j.nombre, qr: await pedir<string>('crear_acceso', { p_jugador: j.id }) })
    setTarjetas(t); await refrescar()
  }
  if (tarjetas) return <Tarjetas partida={e.partida.nombre} lista={tarjetas} volver={() => setTarjetas(undefined)} />
  const p = { e, ahora, hacer, refrescar }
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
            <div className="dos">
              <Boton tipo="claro" hacer={hacer('ajustar_puntos', { p_jugador: j.id, p_cantidad: 1, p_motivo: 'Decisión del director' })}>+1 punto</Boton>
              <Boton tipo="claro" hacer={hacer('ajustar_puntos', { p_jugador: j.id, p_cantidad: -1, p_motivo: 'Decisión del director' })}>−1 punto</Boton>
            </div>
            {!es_prueba && <Boton tipo="enlace" seguro="¿Seguro? Se desconecta su móvil" hacer={() => crearTarjetas([j])}>Darle un QR nuevo</Boton>}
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
  e: EstadoDirector; ahora: number; refrescar: () => Promise<void>
  hacer: (funcion: string, datos: Record<string, unknown>) => () => Promise<void>
}

function Avisos({ e, ahora, hacer, cabecera }: PropsDirector & { cabecera: Omit<Parameters<typeof Pantalla>[0], 'titulo' | 'children'> }) {
  const [texto, setTexto] = useState('')
  return (
    <Pantalla {...cabecera} titulo={<Tira>Aviso para todos</Tira>}>
      <label>Texto<textarea value={texto} maxLength={280} rows={3} onChange={(ev) => setTexto(ev.target.value)} placeholder="Brindis en el salón a las doce menos cuarto." /></label>
      <Boton disabled={!texto.trim()} hacer={async () => { await hacer('publicar', { p_partida: e.partida.id, p_texto: texto.trim() })(); setTexto('') }}>Enviar</Boton>
      <ul className="lista">{e.noticias.map((n) => <li key={n.id}><time>{minuto(n.en)}</time> {n.texto}{n.en > ahora && <span className="suave"> Los demás lo verán en {falta(n.en - ahora)}.</span>}</li>)}</ul>
    </Pantalla>
  )
}

const MATERIAL = [['papel', 'Papel y bolígrafo'], ['servilletas', 'Servilletas'], ['cocina', 'Cosas de cocina'], ['aperitivos', 'Aperitivos en bolsa']] as const
type MisionCatalogo = { id: number; texto: string; puntos: number; quitada: boolean }

function Preparar({ e, hacer, refrescar, crearTarjetas }: PropsDirector & { crearTarjetas: (g: { id: string; nombre: string }[]) => Promise<void> }) {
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
          <li key={j.id} className="fila"><span>{j.nombre} <span className="suave">{j.dentro ? 'ya está dentro' : 'falta'}</span></span>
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

      <h2>4. Tarjetas con QR</h2>
      <p>Cada persona escanea la suya. Si las creas otra vez, las anteriores dejan de valer.</p>
      <Boton tipo="claro" disabled={!faltan.length} hacer={() => crearTarjetas(faltan)}>Crear {faltan.length} {faltan.length === 1 ? 'tarjeta' : 'tarjetas'}</Boton>

      <h2>5. Repartir</h2>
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
      {e.jugadores.filter((j) => j.objetivos.length).map((j) => <li key={j.id}><b>{j.nombre}</b> busca a <b>{j.objetivos[0].presa}</b>. {j.objetivos[0].mision}.</li>)}
    </ul>
    <div className="abajo">
      <Boton hacer={hacer('empezar', { p_partida: e.partida.id })}>Empezar la partida</Boton>
      <Boton tipo="claro" hacer={hacer('repartir', { p_partida: e.partida.id })}>Repartir otra vez</Boton>
      <Boton tipo="enlace" hacer={hacer('deshacer_reparto', { p_partida: e.partida.id })}>Volver a la lista</Boton>
    </div>
  </Pantalla>
)
