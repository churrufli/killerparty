import { useState } from 'react'
import { pedir, type EstadoJugador, type Respuesta } from './api'
import { Boton, Elegir, falta, minuto, Pantalla, Pin, Tira } from './ui'

type Props = { e: EstadoJugador; ahora: number; refrescar: () => Promise<void> }
const VENTAJAS = {
  sobre: ['El sobre', 'Una pista muy buena, para uno de los dos'],
  salvoconducto: ['El salvoconducto', 'Salva a uno de los dos de una eliminación'],
  exclusiva: ['La exclusiva', 'Cada uno elige en secreto si comparte o compite'],
} as const
type Ventaja = keyof typeof VENTAJAS

/** De qué habla el principio de cada frase, según su final. Las frases están en `repartir_extras`. */
const HABLA_DE: Record<string, string> = {
  'corbata los martes': 'un animal de sitios fríos',
  'leen el periódico': 'los animales de un barrio',
  'a un hombre mojado': 'algo que es mejor no comprar',
  'no guarda secretos': 'un consejo de familia',
  'siempre sale ayer': 'un medio de transporte',
  'llega tarde a todo': 'alguien que mira mucho la hora',
  'que pedía la cuenta': 'un sueño',
  'cobran los lunes': 'unos pájaros',
  'la luna es de queso': 'una ciudad',
  'que la cola del banco': 'esconderse',
  'solo ensaya en silencio': 'un vecino músico',
  'los cuadros se tuercen': 'el tiempo que hace en verano',
  'se marea en ascensor': 'un familiar con un trabajo raro',
  'nunca pide postre': 'un oficio secreto',
  'me ha guiñado un ojo': 'algo que hay en un parque',
}

/** Si alguien espera una respuesta suya en esta pantalla. */
export const tieneAviso = ({ treguas, alianza: a }: EstadoJugador) =>
  !!treguas?.some((t) => t.estado === 'propuesta' && !t.mia)
  || (a?.estado === 'propuesta' && !a.propuesta_mia)
  || (a?.estado === 'votando' && !a.ya_vote)

/** Todo lo secreto que no es la misión: rol, alianza y pistas. */
export function Agente({ e, ahora, refrescar, pie }: Props & { pie: React.ReactNode }) {
  const [paso, setPaso] = useState<'habilidad' | 'aliado' | null>(null)
  const hacer = (funcion: string, datos: Record<string, unknown> = {}) => async () => {
    await pedir(funcion, { p_jugador: e.yo.id, ...datos }); await refrescar()
  }
  const volver = () => setPaso(null)
  const { rol, alianza } = e
  if (paso === 'habilidad' && rol && !rol.usado) return <Habilidad e={e} ahora={ahora} usar={async (d) => { await hacer('usar_habilidad', d)(); volver() }} volver={volver} />
  if (paso === 'aliado' && alianza?.estado === 'pendiente') return <ParaMiAliado e={e} ahora={ahora} refrescar={refrescar} volver={volver} />

  const treguas = e.treguas ?? []
  const pruebas = e.pruebas ?? []
  return (
    <Pantalla quien="yo" para={`Solo para ${e.yo.nombre}`} hora={minuto(ahora)} pie={pie}
      titulo={rol ? <><small>Tu rol</small><Tira grande>{rol.nombre}</Tira></> : <Tira>Tu ficha</Tira>}>
      {treguas.filter((t) => t.estado === 'propuesta' && !t.mia).map((t) => (
        <section key={t.id}>
          <p><b>{t.con} te propone una tregua.</b> Durante 10 minutos no podríais eliminaros.</p>
          <div className="dos">
            <Boton hacer={hacer('responder_tregua', { p_tregua: t.id, p_acepto: true })}>Acepto</Boton>
            <Boton tipo="claro" hacer={hacer('responder_tregua', { p_tregua: t.id, p_acepto: false })}>No</Boton>
          </div>
        </section>
      ))}
      {treguas.filter((t) => t.estado === 'aceptada').map((t) => <p key={t.id}><b>Tregua con {t.con}:</b> quedan {falta(t.hasta - ahora)}.</p>)}
      {e.salvoconducto && <p><b>Llevas un salvoconducto.</b> Te salvará de una eliminación.</p>}
      {rol && (
        <section>
          <p>{rol.habilidad}</p>
          {rol.usado ? <p><b>Ya la has usado.</b></p>
            : treguas.some((t) => t.mia && t.estado === 'propuesta') ? <p><b>Esperando su respuesta.</b></p>
              : <Boton hacer={() => setPaso('habilidad')}>Usar mi habilidad</Boton>}
        </section>
      )}
      {alianza && <Alianza e={e} hacer={hacer} abrir={() => setPaso('aliado')} />}
      <h2>Pistas</h2>
      {e.pistas?.length
        ? <ul className="lista">{e.pistas.map((p) => <li key={p.id}><time>{minuto(p.en)}</time> {p.texto}</li>)}</ul>
        : <p className="suave">Todavía no tienes ninguna.</p>}
      {!!e.pistas?.length && <p className="suave">Cada pista era verdad en su minuto. Puede haber cambiado.</p>}
      {pruebas.length > 0 && <>
        <h2>Pruebas</h2>
        <p>Busca los carteles y escanea su QR. Dan un punto y una pista.</p>
        <ul className="lista">{pruebas.map((p) => (
          <li key={p.id} className="fila"><span className={p.superada ? 'hecho' : ''}>{p.nombre}</span>{!p.superada && p.cerrada_hasta > ahora && <span className="suave">cerrada</span>}</li>
        ))}</ul>
      </>}
    </Pantalla>
  )
}

function Habilidad({ e, ahora, usar, volver }: { e: EstadoJugador; ahora: number; usar: (d: Record<string, unknown>) => Promise<void>; volver: () => void }) {
  const [texto, setTexto] = useState('')
  const { clave, nombre, habilidad } = e.rol!
  const gente = e.jugadores.filter((j) => j.id !== e.yo.id && (clave === 'diplomatico' ? j.estado === 'vivo' : j.estado !== 'retirado'))
  return (
    <Pantalla quien="yo" para={`Solo para ${e.yo.nombre}`} hora={minuto(ahora)} titulo={<Tira>{nombre}</Tira>}>
      <p>{habilidad}</p>
      <p className="suave">Solo puedes usarla una vez en toda la partida.</p>
      {clave === 'diplomatico' || clave === 'confidente'
        ? <Elegir lista={gente} texto={clave === 'diplomatico' ? 'Proponer tregua' : 'Descubrir su rol'} hacer={(id) => usar({ p_sobre: id })} />
        : clave === 'saboteador'
          ? <Elegir lista={(e.pruebas ?? []).map((p) => ({ id: p.id, nombre: p.nombre }))} texto="Cerrar esta prueba" hacer={(id) => usar({ p_sobre: id })} />
          : clave === 'anonimo'
            ? <>
              <label>Tu nota<textarea rows={3} maxLength={200} value={texto} onChange={(ev) => setTexto(ev.target.value)} /></label>
              <Boton disabled={!texto.trim()} hacer={() => usar({ p_texto: texto.trim() })}>Enviar al director</Boton>
            </>
            : <Boton hacer={() => usar({})}>Usarla ahora</Boton>}
      <div className="abajo"><Boton tipo="enlace" hacer={volver}>Volver</Boton></div>
    </Pantalla>
  )
}

function Alianza({ e, hacer, abrir }: { e: EstadoJugador; hacer: (f: string, d?: Record<string, unknown>) => () => Promise<void>; abrir: () => void }) {
  const a = e.alianza!
  const [ventaja, setVentaja] = useState<Ventaja>()
  const [otra, setOtra] = useState(false)
  const elegir = (
    <>
      <p><b>Tu aliado es {a.aliado}.</b> Hablad y elegid una sola ventaja:</p>
      <fieldset className="opciones">
        {(Object.keys(VENTAJAS) as Ventaja[]).map((v) => (
          <label key={v}><input type="radio" name="ventaja" checked={ventaja === v} onChange={() => setVentaja(v)} /><span><b>{VENTAJAS[v][0]}.</b> {VENTAJAS[v][1]}.</span></label>
        ))}
      </fieldset>
      {ventaja === 'exclusiva' && <Boton hacer={async () => { await hacer('proponer_ventaja', { p_ventaja: ventaja })(); setOtra(false) }}>Proponerla</Boton>}
      {ventaja && ventaja !== 'exclusiva' && (
        <div className="dos">
          <Boton hacer={async () => { await hacer('proponer_ventaja', { p_ventaja: ventaja, p_para: e.yo.id })(); setOtra(false) }}>Para mí</Boton>
          <Boton hacer={async () => { await hacer('proponer_ventaja', { p_ventaja: ventaja, p_para: e.jugadores.find((j) => j.nombre === a.aliado)!.id })(); setOtra(false) }}>Para {a.aliado}</Boton>
        </div>
      )}
    </>
  )
  const nombre = a.ventaja && VENTAJAS[a.ventaja][0]
  const quien = a.para_mi === null ? '' : a.para_mi ? ', para ti' : `, para ${a.aliado}`
  return (
    <section>
      <h2>Tu alianza</h2>
      {a.estado === 'pendiente' && <>
        <p>Tienes un aliado secreto en la fiesta. Entre los dos tenéis una frase rara: {a.empieza ? 'tú, el principio, y tu aliado, el final.' : 'tu aliado, el principio, y tú, el final.'}</p>
        <Tira>{a.empieza ? `${a.frase}…` : `…${a.frase}`}</Tira>
        {a.empieza
          ? <ol>
            <li>Di tu principio a distintas personas, como si nada.</li>
            <li>Casi todas te mirarán raro. Quien te conteste con un final igual de raro es tu aliado.</li>
            <li>Pulsad los dos el botón de abajo.</li>
          </ol>
          : <ol>
            <li>Tu aliado irá soltando el principio por la fiesta. Tú no lo sabes, pero tienes una pista{HABLA_DE[a.frase] ? <>: <b>habla de {HABLA_DE[a.frase]}</b></> : ' si alguien dice algo muy raro'}.</li>
            <li>Cuando creas que lo has oído, contesta con tu final.</li>
            <li>Si encaja, pulsad los dos el botón de abajo.</li>
          </ol>}
        <Boton tipo="claro" hacer={abrir}>He encontrado a mi aliado</Boton>
      </>}
      {a.estado === 'sellada' && elegir}
      {a.estado === 'propuesta' && (otra ? elegir : <>
        <p>{a.propuesta_mia ? `Has propuesto a ${a.aliado}` : `${a.aliado} te propone`}: <b>{nombre}{quien}.</b></p>
        {!a.propuesta_mia && <Boton hacer={hacer('aceptar_ventaja')}>Acepto</Boton>}
        <Boton tipo="enlace" hacer={() => setOtra(true)}>Proponer otra cosa</Boton>
      </>)}
      {a.estado === 'votando' && (a.ya_vote ? <p><b>Ya has elegido.</b> Falta {a.aliado}.</p> : <>
        <p><b>La exclusiva.</b> Elige sin que {a.aliado} lo vea.</p>
        <ul className="lista">
          <li>Si los dos compartís, 2 puntos cada uno.</li>
          <li>Si solo uno compite, se lleva 4 y el otro nada.</li>
          <li>Si los dos competís, nada para nadie.</li>
        </ul>
        <div className="dos">
          <Boton hacer={hacer('votar_exclusiva', { p_comparte: true })}>Compartir</Boton>
          <Boton hacer={hacer('votar_exclusiva', { p_comparte: false })}>Competir</Boton>
        </div>
      </>)}
      {a.estado === 'resuelta' && <p>Tu aliado es {a.aliado}. {nombre ? `Ya habéis usado la ventaja: ${nombre.toLowerCase()}${quien}.` : 'Ya no queda ninguna ventaja.'}</p>}
      {a.estado === 'rota' && <p>Tu aliado, {a.aliado}, está fuera.</p>}
      {a.estado !== 'pendiente' && a.estado !== 'rota' && <p className="suave">Ser aliados no os protege: podríais tener que buscaros.</p>}
    </section>
  )
}

function ParaMiAliado({ e, ahora, refrescar, volver }: Props & { volver: () => void }) {
  const [codigo, setCodigo] = useState('')
  return (
    <Pantalla quien="aliado" para="Para tu aliado" hora={minuto(ahora)} titulo={<><small>Mi número</small><Tira grande>{e.alianza!.codigo}</Tira></>}>
      <p>Primero, decid la frase entera entre los dos. Si encaja, enséñale este número.</p>
      <p><b>Escribe el suyo.</b> Basta con que lo haga uno.</p>
      <Pin etiqueta="Número de tu aliado" valor={codigo} cambiar={setCodigo} />
      <div className="abajo">
        <Boton disabled={codigo.length < 4} hacer={async () => {
          const r = await pedir<Respuesta>('sellar_alianza', { p_jugador: e.yo.id, p_codigo: codigo })
          if (!r.ok) { setCodigo(''); throw new Error(r.motivo) }
          await refrescar(); volver()
        }}>Sellar la alianza</Boton>
        <Boton tipo="enlace" hacer={volver}>Volver</Boton>
      </div>
    </Pantalla>
  )
}

/** Lo que hace quien ya está fuera. */
export function Tareas({ e, refrescar }: { e: EstadoJugador; refrescar: () => Promise<void> }) {
  const [abierta, setAbierta] = useState('')
  const [texto, setTexto] = useState('')
  if (!e.tareas?.length) return null
  const entregar = async (datos: Record<string, unknown>) => {
    await pedir('entregar_tarea', { p_jugador: e.yo.id, p_tarea: abierta, ...datos }); setAbierta(''); setTexto(''); await refrescar()
  }
  return (
    <section>
      <h2>Tus tareas, 1 punto cada una</h2>
      <ul className="lista">
        {e.tareas.map((t) => (
          <li key={t.id}>
            <div className="fila">
              <span className={t.estado === 'hecha' ? 'hecho' : ''}>{t.texto}</span>
              {t.estado === 'hecha' ? <b>+1</b> : t.estado === 'enviada' ? <span className="suave">la mira el director</span>
                : <Boton tipo="claro" hacer={() => { setAbierta(abierta === t.id ? '' : t.id); setTexto('') }}>{abierta === t.id ? 'Cerrar' : 'Hecho'}</Boton>}
            </div>
            {abierta === t.id && t.estado === 'pendiente' && (t.pide === 'texto'
              ? <div className="dentro"><label>Lo que se publicará<textarea rows={3} maxLength={200} value={texto} onChange={(ev) => setTexto(ev.target.value)} /></label>
                <Boton disabled={!texto.trim()} hacer={() => entregar({ p_texto: texto.trim() })}>Enviar al director</Boton></div>
              : <div className="dentro"><p>¿Con quién?</p><Elegir lista={e.jugadores.filter((j) => j.id !== e.yo.id && j.estado !== 'retirado')} texto="Conseguido" hacer={(id) => entregar({ p_con: id })} /></div>)}
          </li>
        ))}
      </ul>
    </section>
  )
}
