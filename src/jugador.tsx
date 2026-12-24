import { useCallback, useEffect, useRef, useState, type PointerEvent } from 'react'
import { Agente, Tareas, tieneAviso } from './agente'
import { pedir, type EstadoJugador, type Noticia, type Respuesta } from './api'
import { Instrucciones, Tutorial } from './ayuda'
import { avisar } from './sonido'
import { Ayuda, Boton, Cargando, Elegir, falta, minuto, Pantalla, Pestanas, Pin, Tira, useAhora, useEstado } from './ui'

const PESTANAS = [['partida', 'Partida'], ['mision', 'Misión'], ['agente', 'Agente'], ['acusar', 'Te veo venir'], ['fuera', 'He caído']] as const
type Pestana = (typeof PESTANAS)[number][0]
type Props = { e: EstadoJugador; ahora: number; refrescar: () => Promise<void> }

export function Jugador({ id, cada = 4000, sinTutorial }: { id: string; cada?: number; sinTutorial?: boolean }) {
  const leer = useCallback(() => pedir<EstadoJugador>('estado_jugador', { p_jugador: id }), [id])
  const lectura = useEstado(leer, cada)
  const [ayuda, setAyuda] = useState(false)
  const [tutorial, setTutorial] = useState(!sinTutorial && !localStorage.getItem(`tutorial:${id}`))
  const [avisos, setAvisos] = useAvisos(lectura.estado)
  const e = lectura.estado
  if (!e) return lectura.error && !lectura.error.startsWith('No hay conexión') ? <OtroMovil /> : <Cargando error={lectura.error} />
  const verTutorial = tutorial && e.partida.fase !== 'final'
  return (
    <>
      {avisos.length > 0 && (
        <div className="aviso" role="alert">
          {avisos.map((n) => <p key={n.id}><b>{n.tipo === 'tablon' && !/^(Nota anónima|Desde la grada):/.test(n.texto) && 'El director: '}{n.texto}</b></p>)}
          <Boton hacer={() => setAvisos([])}>Entendido</Boton>
        </div>
      )}
      {verTutorial && <Tutorial carteles={!!e.pruebas?.length} hecho={() => { localStorage.setItem(`tutorial:${id}`, '1'); setTutorial(false) }} />}
      {ayuda && <Instrucciones carteles={!!e.pruebas?.length} volver={() => setAyuda(false)} />}
      {/* Se esconde, sin quitarlo, para no perder lo que estuviera a medias. */}
      <div hidden={ayuda || verTutorial}>
        <Ayuda value={() => setAyuda(true)}><Juego {...lectura} e={e} /></Ayuda>
      </div>
    </>
  )
}

/** El enlace de un perfil solo abre en el navegador con el que se entró. */
const OtroMovil = () => (
  <Pantalla quien="todos" para="Killer Party" titulo={<Tira>Aquí no puedo abrir tu perfil</Tira>}>
    <p>Este enlace solo funciona en el móvil y el navegador con los que entraste la primera vez.</p>
    <p><b>Si es el mismo móvil,</b> copia el enlace y ábrelo en ese navegador.</p>
    <p><b>Si has cambiado de móvil,</b> escanea tu tarjeta y escribe tu PIN. No pierdes nada.</p>
    <p><b>Si no tienes la tarjeta o el PIN,</b> pide al director un QR nuevo.</p>
  </Pantalla>
)

/** Lo que llega nuevo al tablón mientras se juega: suena, vibra y se enseña en grande. */
function useAvisos(e: EstadoJugador | undefined) {
  const vistas = useRef<Set<number>>(undefined)
  const [avisos, setAvisos] = useState<Noticia[]>([])
  useEffect(() => {
    if (!e) return
    const antes = vistas.current
    vistas.current = new Set([...(antes ?? []), ...e.noticias.map((n) => n.id)])
    if (e.partida.fase === 'final') { setAvisos([]); return }
    if (!antes) return
    const nuevas = e.noticias.filter((n) => !antes.has(n.id) && (n.tipo === 'tablon' || n.tipo === 'baja'))
    if (!nuevas.length) return
    setAvisos((l) => [...nuevas, ...l].slice(0, 3))
    // Si llegan juntas, manda la baja.
    avisar(nuevas.some((n) => n.tipo === 'baja') ? 'baja' : 'tablon')
  }, [e])
  return [avisos, setAvisos] as const
}

type Lectura = { e: EstadoJugador; error: string; leido: number; refrescar: () => Promise<void> }

function Juego({ e, error, leido, refrescar }: Lectura) {
  const ahora = useAhora(e.partida, leido)
  const [pestana, setPestana] = useState<Pestana>('partida')
  const [visto, setVisto] = useState(false)

  const p = { e, ahora, refrescar }
  if (e.partida.fase === 'registro' || e.partida.fase === 'repartida') return <Espera e={e} />
  if (e.partida.fase === 'final') return <Final e={e} />
  if (e.yo.estado === 'retirado') {
    return <Pantalla quien="todos" para="Para todos" titulo={<Tira>Te has retirado</Tira>}><p>Gracias por jugar, {e.yo.nombre}.</p></Pantalla>
  }
  if (e.yo.estado === 'testigo') {
    return !visto && e.herencia ? <Herencia e={e} hecho={() => setVisto(true)} /> : <Partida {...p} testigo ver={() => setVisto(false)} />
  }
  if (e.baja_pendiente?.soy_victima) return <Pendiente {...p} />

  const hayAgente = !!(e.rol || e.alianza || e.pistas?.length || e.pruebas?.length)
  const pie = <Pestanas lista={PESTANAS.filter(([p]) => p !== 'agente' || hayAgente)} activa={pestana} cambiar={setPestana} marca={tieneAviso(e) ? 'agente' : undefined} />
  return (
    <>
      {error && <p className="sin-red" role="status">{error}</p>}
      {pestana === 'partida' && <Partida {...p} pie={pie} verAviso={tieneAviso(e) ? () => setPestana('agente') : undefined} />}
      {pestana === 'mision' && <Mision {...p} pie={pie} />}
      {pestana === 'agente' && <Agente {...p} pie={pie} />}
      {pestana === 'acusar' && <Acusar {...p} pie={pie} />}
      {pestana === 'fuera' && <Fuera {...p} pie={pie} />}
    </>
  )
}

const Espera = ({ e }: { e: EstadoJugador }) => (
  <Pantalla quien="todos" para={e.partida.nombre} titulo={<Tira>Ya estás dentro (stop) espera a los demás (stop)</Tira>}>
    <p>{e.yo.nombre}, deja esta página abierta. Cuando el director empiece, aquí aparecerá tu misión.</p>
    <p className="suave">Están en la lista:</p>
    <ul className="lista">{e.jugadores.filter((j) => j.estado !== 'retirado').map((j) => <li key={j.id}>{j.nombre}</li>)}</ul>
  </Pantalla>
)

const AVISOS = { amnistia: 'Amnistía: nadie puede eliminar.', concurso: 'Las pruebas valen el doble.', sin_esperas: 'Sin descanso después de eliminar.' }

function Partida({ e, ahora, pie, testigo, ver, verAviso, refrescar }: Props & { pie?: React.ReactNode; testigo?: boolean; ver?: () => void; verAviso?: () => void }) {
  const quedan = e.jugadores.filter((j) => j.estado === 'vivo').length
  const { fase, pausada, tregua_fin } = e.partida
  return (
    <Pantalla quien="todos" para="Para todos" hora={minuto(ahora)} pie={pie}
      titulo={<Tira grande>{pausada ? 'En pausa' : fase === 'tregua' ? 'Tregua' : `Quedan ${quedan}`}</Tira>}>
      {/* No dice quién ni qué: esta pantalla la puede ver cualquiera. */}
      {verAviso && <Boton hacer={verAviso}>Tienes un aviso privado</Boton>}
      {testigo && <p><b>Ahora eres testigo.</b> No cuentes quién te ha eliminado. Se sabrá al final.</p>}
      {e.avisos?.map((a) => <p key={a.tipo}><b>{AVISOS[a.tipo]}</b> Quedan {falta(a.hasta - ahora)}.</p>)}
      {testigo && <Tareas e={e} refrescar={refrescar} />}
      {fase === 'tregua' && !pausada && <p>Nadie puede eliminar todavía. Faltan {falta(tregua_fin! - ahora)}.</p>}
      <ul className="lista">
        {e.noticias.filter((n) => !n.solo_para_mi).map((n) => <li key={n.id}><time>{minuto(n.en)}</time> {n.texto}</li>)}
      </ul>
      <div className="abajo">
        {testigo && e.herencia && <Boton tipo="enlace" hacer={ver!}>Enseñar otra vez el objetivo</Boton>}
        {!testigo && <Boton tipo="enlace" seguro="¿Seguro? No se puede volver" hacer={async () => { await pedir('retirarse', { p_jugador: e.yo.id }); await refrescar() }}>Me voy de la partida</Boton>}
      </div>
    </Pantalla>
  )
}

function Mision({ e, ahora, refrescar, pie }: Props & { pie: React.ReactNode }) {
  const [abierta, setAbierta] = useState(false)
  const [excusa, setExcusa] = useState(false)
  const [paso, setPaso] = useState<'codigo' | string | null>(null)
  const yo = e.yo.id
  const cerrar = () => { setAbierta(false); setExcusa(false) }

  if (paso === 'codigo') return <Reclamar e={e} ahora={ahora} refrescar={refrescar} volver={() => setPaso(null)} />
  const encargo = e.encargos.find((x) => x.id === paso)
  if (encargo) {
    return (
      <Pantalla quien="yo" para={`Solo para ${e.yo.nombre}`} titulo={<Tira>¿Con quién?</Tira>}>
        <p>{encargo.texto}.</p>
        <Elegir lista={e.jugadores.filter((j) => j.id !== yo && j.estado !== 'retirado')} texto="Conseguido"
          hacer={async (con) => { await pedir('cumplir_encargo', { p_jugador: yo, p_encargo: encargo.id, p_con: con }); await refrescar(); setPaso(null) }} />
        <Boton tipo="enlace" hacer={() => setPaso(null)}>Volver</Boton>
      </Pantalla>
    )
  }

  const agarrar = (ev: PointerEvent<HTMLButtonElement>) => { ev.currentTarget.setPointerCapture(ev.pointerId); setAbierta(true) }
  const vigente = (t: string) => (e.avisos ?? []).some((a) => a.tipo === t && a.hasta > ahora)
  const descansa = vigente('sin_esperas') ? 0 : e.yo.descanso_hasta - ahora
  const avisos = e.noticias.filter((n) => n.solo_para_mi).slice(0, 3)
  const lista = e.objetivos.some((o) => o.mision)
  return (
    <Pantalla quien="yo" para={`Solo para ${e.yo.nombre}`} hora={minuto(ahora)} pie={pie} antes={
        <button className="boton principal agarrar" aria-pressed={abierta} onPointerDown={agarrar} onPointerUp={cerrar} onPointerCancel={cerrar}
          onBlur={cerrar} onKeyUp={cerrar} onKeyDown={(ev) => { if (ev.key === ' ' || ev.key === 'Enter') setAbierta(true) }} onContextMenu={(ev) => ev.preventDefault()}>
          {abierta ? 'Suelta para taparla' : 'Mantén el dedo aquí'}
        </button>
      }
      titulo={abierta ? e.objetivos.map((o) => (
        <span className="objetivo" key={o.id}>
          <Tira grande>{o.presa}</Tira>
          {o.mision ? <Tira>{o.mision} (stop)</Tira> : <Tira>Tu misión llega en {falta(o.mision_desde - ahora)} (stop)</Tira>}
          {o.mision && <small>{o.puntos} puntos.{o.caduca !== null && ` Contraataque: te quedan ${falta(o.caduca - ahora)}.`}{excusa && ` Idea: ${o.excusa}`}</small>}
        </span>
      )) : <Tira>Telegrama sin abrir (stop) que nadie mire (stop)</Tira>}>
      {avisos.length > 0 && <ul className="lista">{avisos.map((n) => <li key={n.id}><time>{minuto(n.en)}</time> {n.texto}</li>)}</ul>}
      {e.baja_pendiente
        ? <p><b>El director lo está confirmando.</b></p>
        : e.partida.fase === 'caza' && lista && (vigente('amnistia') ? <p><b>Hay amnistía.</b> Ahora no se puede eliminar a nadie.</p> : descansa > 0
          ? <p><b>Descansa {falta(descansa)}</b> antes de volver a actuar.</p>
          : <Boton hacer={() => setPaso('codigo')}>Lo ha hecho</Boton>)}
      <h2>Encargos, con cualquiera</h2>
      <ul className="lista">
        {e.encargos.map((x) => (
          <li key={x.id} className="fila">
            <span className={x.hecho ? 'hecho' : ''}>{x.texto}</span>
            {x.hecho ? <b>+1</b> : <Boton tipo="claro" hacer={() => setPaso(x.id)}>Hecho</Boton>}
          </li>
        ))}
      </ul>
      <p className="suave">Llevas {e.yo.puntos} {e.yo.puntos === 1 ? 'punto' : 'puntos'}. Tu alias es {e.yo.alias}.</p>
      <div className="abajo">
        <Boton tipo="enlace" hacer={() => setExcusa(!excusa)}>{excusa ? 'La verás al abrir tu misión' : 'Dame una idea para conseguirlo'}</Boton>
        <Boton tipo="enlace" seguro="¿Seguro? Perderás esta" hacer={async () => { await pedir('cambiar_mision', { p_jugador: yo }); await refrescar() }}>Cambiar de misión</Boton>
      </div>
    </Pantalla>
  )
}

function Reclamar({ e, ahora, refrescar, volver }: Props & { volver: () => void }) {
  const [codigo, setCodigo] = useState('')
  const [zona, setZona] = useState('')
  const [paso, setPaso] = useState<'mision' | 'numero' | 'avisado'>('mision')
  const posibles = e.objetivos.filter((o) => o.mision)
  const [elegido, setElegido] = useState(posibles.length === 1 ? posibles[0].id : '')

  if (paso === 'avisado') {
    return (
      <Pantalla quien="todos" para="Para todos" hora={minuto(ahora)} titulo={<Tira>Avisado (stop) falta el director (stop)</Tira>}>
        <p>En cuanto lo confirme, te llegará a «Misión».</p>
        <div className="abajo"><Boton hacer={volver}>Hecho</Boton></div>
      </Pantalla>
    )
  }
  // Solo la misión, para que la otra persona no vea los encargos ni nada más.
  if (paso === 'mision') {
    const o = posibles.find((x) => x.id === elegido)
    if (!o) {
      return (
        <Pantalla quien="yo" para={`Solo para ${e.yo.nombre}`} hora={minuto(ahora)} titulo={<Tira>¿Quién lo ha hecho?</Tira>}>
          <Elegir lista={posibles.map((x) => ({ id: x.id, nombre: x.presa }))} texto="Enseñarle su misión" hacer={async (id) => setElegido(id)} />
          <Boton tipo="enlace" hacer={volver}>Volver</Boton>
        </Pantalla>
      )
    }
    return (
      <Pantalla quien="asesino" para={`Para ${o.presa}`} hora={minuto(ahora)}
        titulo={<span className="objetivo"><Tira grande>{o.presa}</Tira><Tira>{o.mision} (stop)</Tira></span>}>
        <p><b>Esta era mi misión, y la has cumplido.</b></p>
        <p>Abre «He caído» en tu móvil, saca tu número y enséñamelo.</p>
        <div className="abajo">
          <Boton hacer={() => setPaso('numero')}>Escribir su número</Boton>
          <Boton tipo="enlace" hacer={volver}>Volver</Boton>
        </div>
      </Pantalla>
    )
  }
  return (
    <Pantalla quien="yo" para={`Solo para ${e.yo.nombre}`} hora={minuto(ahora)} titulo={<Tira>Copia su número (stop)</Tira>}>
      <Pin etiqueta="Número de tu objetivo" valor={codigo} cambiar={setCodigo} />
      <h2>¿Dónde ha sido?</h2>
      <fieldset className="opciones">
        {e.zonas.map((z) => (
          <label key={z.id} className={z.jugable ? '' : 'prohibida'}>
            <input type="radio" name="zona" checked={zona === z.id} onChange={() => setZona(z.id)} />{z.nombre}
          </label>
        ))}
      </fieldset>
      <p className="suave">En los sitios tachados no se juega.</p>
      <div className="abajo">
        <Boton disabled={codigo.length < 4 || !zona} hacer={async () => {
          const r = await pedir<Respuesta>('reclamar', { p_jugador: e.yo.id, p_codigo: codigo, p_zona: zona })
          await refrescar()
          if (!r.ok) { setCodigo(''); throw new Error(r.motivo) }
          setPaso('avisado')
        }}>Avisar al director</Boton>
        <Boton tipo="enlace" hacer={() => setPaso('mision')}>Volver</Boton>
      </div>
    </Pantalla>
  )
}

function Acusar({ e, ahora, refrescar, pie }: Props & { pie: React.ReactNode }) {
  const [resultado, setResultado] = useState<Respuesta>()
  if (resultado) {
    return (
      <Pantalla quien="yo" para={`Solo para ${e.yo.nombre}`} hora={minuto(ahora)} pie={pie}
        titulo={<Tira>{resultado.ok ? 'Has acertado (stop) te has salvado (stop)' : 'Te has equivocado (stop)'}</Tira>}>
        <p>{resultado.ok ? 'Ha perdido su misión. Mira en «Misión»: durante un rato puedes ir tú a por esa persona.' : resultado.motivo}</p>
        <Boton hacer={() => setResultado(undefined)}>Hecho</Boton>
      </Pantalla>
    )
  }
  return (
    <Pantalla quien="yo" para={`Solo para ${e.yo.nombre}`} hora={minuto(ahora)} pie={pie} titulo={<Tira>¡Te veo venir!</Tira>}>
      {e.partida.fase !== 'caza' ? <p>Durante la tregua no hace falta. Nadie puede eliminarte.</p>
        : e.yo.acusaciones === 0 ? <p>Ya has gastado tus tres acusaciones.</p>
          : (
            <>
              <p>Grítalo antes de hacer lo que te piden. ¿Quién crees que te busca?</p>
              <Elegir texto="Acusar" lista={e.jugadores.filter((j) => j.id !== e.yo.id && j.estado === 'vivo')}
                hacer={async (id) => {
                  const r = await pedir<Respuesta>('acusar', { p_jugador: e.yo.id, p_sospechoso: id })
                  await refrescar(); setResultado(r)
                }} />
              <p className="suave">Si aciertas, te salvas. Si fallas, pierdes 1 punto. Te {e.yo.acusaciones === 1 ? 'queda 1' : `quedan ${e.yo.acusaciones}`}.</p>
            </>
          )}
    </Pantalla>
  )
}

function Fuera({ e, ahora, refrescar, pie }: Props & { pie: React.ReactNode }) {
  const quedan = e.codigo ? e.codigo.caduca - ahora : 0
  const sacar = async () => { await pedir('mostrar_codigo', { p_jugador: e.yo.id }); await refrescar() }
  if (!e.codigo || quedan <= 0) {
    return (
      <Pantalla quien="asesino" para="Para quien te elimina" hora={minuto(ahora)} pie={pie} titulo={<Tira>¿Te han eliminado?</Tira>}>
        <p>Primero, que te enseñe su misión. Si es verdad que la has cumplido, saca tu número y enséñaselo.</p>
        <p className="suave">Solo sirve a quien te busca de verdad. Dura un minuto.</p>
        <div className="abajo"><Boton hacer={sacar}>Sacar mi número</Boton></div>
      </Pantalla>
    )
  }
  return (
    <Pantalla quien="asesino" para="Para quien te elimina" hora={minuto(ahora)} pie={pie} titulo={<Tira>Copia este número (stop)</Tira>}>
      <p className="codigo"><Tira grande>{e.codigo.codigo}</Tira></p>
      <p><b>Caduca en {falta(quedan)}.</b> Una foto no sirve.</p>
    </Pantalla>
  )
}

function Pendiente({ e, ahora, refrescar }: Props) {
  const b = e.baja_pendiente!
  const responder = (si: boolean) => async () => { await pedir('responder_baja', { p_jugador: e.yo.id, p_de_acuerdo: si }); await refrescar() }
  return (
    <Pantalla quien="asesino" para="Para quien te elimina" hora={minuto(ahora)} titulo={<Tira>{e.yo.nombre} está fuera (stop) falta el director (stop)</Tira>}>
      <p>La misión era: {b.mision}.</p>
      <p>No cierres. Cuando el director lo confirme, aquí saldrá el próximo objetivo.</p>
      <div className="abajo">
        {b.de_acuerdo === null
          ? <><Boton hacer={responder(true)}>Ha sido así</Boton><Boton tipo="claro" hacer={responder(false)}>No ha sido así</Boton></>
          : <p><b>{b.de_acuerdo ? 'Has dicho que sí.' : 'Has dicho que no.'}</b> Ahora decide el director.</p>}
      </div>
    </Pantalla>
  )
}

const Herencia = ({ e, hecho }: { e: EstadoJugador; hecho: () => void }) => (
  <Pantalla quien="asesino" para="Para quien te elimina"
    titulo={<span className="objetivo"><Tira>Ahora buscas a</Tira><Tira grande>{e.herencia!.presa}</Tira>{e.herencia!.mision && <Tira>{e.herencia!.mision} (stop)</Tira>}</span>}>
    {e.herencia!.puntos && <p>Vale {e.herencia!.puntos} puntos.</p>}
    <p>También está ya en tu móvil. Descansa un poco antes de volver a actuar.</p>
    <div className="abajo"><Boton hacer={hecho}>Hecho</Boton></div>
  </Pantalla>
)

export function Final({ e }: { e: Pick<EstadoJugador, 'clasificacion' | 'historia' | 'revelado'> }) {
  const c = e.clasificacion ?? []
  const ganan = c.filter((x) => x.puesto === 1)
  return (
    <Pantalla quien="todos" para="Fin de la partida" titulo={<><small>{ganan.length > 1 ? 'Han ganado' : 'Ha ganado'}</small><Tira grande>{ganan.map((x) => x.nombre).join(' y ')}</Tira></>}>
      <ul className="lista">
        {c.map((x) => <li key={x.id} className="fila"><span>{x.nombre}{x.alias && <span className="suave"> · {x.alias}</span>}</span><b>{x.puntos}</b></li>)}
      </ul>
      {!!e.historia?.length && <>
        <h2>La historia completa</h2>
        <ul className="lista">
          {e.historia.map((h, i) => <li key={i}><time>{minuto(h.en)}</time> <b>{h.asesino} eliminó a {h.victima}.</b> {h.mision}.{h.zona && ` Lugar: ${h.zona}.`}</li>)}
        </ul>
      </>}
      {e.revelado?.some((r) => r.rol || r.aliado) && <>
        <h2>Quién era quién</h2>
        <ul className="lista">{e.revelado.map((r) => <li key={r.nombre}><b>{r.nombre}</b>{r.rol && `, ${r.rol.toLowerCase()}`}.{r.aliado && ` Su aliado era ${r.aliado}.`}</li>)}</ul>
      </>}
    </Pantalla>
  )
}
