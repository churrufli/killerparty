import { useCallback, useEffect, useState } from 'react'
import { haySesion, pedir, type Respuesta } from './api'
import { Boton, Cargando, Elegir, falta, Pantalla, Tira } from './ui'

type Contenido = { palabras?: string[]; texto?: string; testigos?: [string, string][]; opciones?: string[]; lineas?: string[]; palabra?: string; pregunta?: string }
type Prueba = {
  jugador: string; prueba: 'telegrama' | 'coartada' | 'maleta' | 'censura' | 'rumor' | 'observacion'; nombre: string; instrucciones: string
  estado: 'abierta' | 'superada' | 'enviada' | 'cerrada' | 'espera'; falta: number
  contenido: Contenido | null; jugadores: { id: string; nombre: string }[] | null
}

/** Lo que se abre al escanear un cartel. `jugador` solo hace falta en las partidas de mentira. */
export function Estacion({ codigo, jugador, volver }: { codigo: string; jugador?: string; volver?: () => void }) {
  const [p, setP] = useState<Prueba>()
  const [error, setError] = useState('')
  const [bien, setBien] = useState(false)
  const quien = { p_codigo: codigo, p_jugador: jugador ?? null }
  const leer = useCallback(async () => {
    try {
      if (!await haySesion()) throw new Error('Entra primero en la partida con el QR de tu tarjeta, desde este mismo navegador.')
      setP(await pedir<Prueba>('abrir_prueba', { p_codigo: codigo, p_jugador: jugador ?? null })); setError('')
    } catch (e) { setError((e as Error).message) }
  }, [codigo, jugador])
  useEffect(() => { void leer() }, [leer])

  if (error) {
    return (
      <Pantalla quien="todos" para="Prueba" titulo={<Tira>Ahora no se puede</Tira>}>
        <p>{error}</p>
        <div className="abajo"><Boton hacer={leer}>Probar otra vez</Boton>{volver ? <Boton tipo="enlace" hacer={volver}>Volver</Boton> : <a href="#/">Ir al inicio</a>}</div>
      </Pantalla>
    )
  }
  if (!p) return <Cargando />
  const salir = volver ? <Boton tipo="enlace" hacer={volver}>Volver a la partida</Boton> : <a href={`#/j/${p.jugador}`}>Volver a la partida</a>
  const responder = async (respuesta: string) => {
    const r = await pedir<Respuesta & { enviada?: boolean }>('responder_prueba', { ...quien, p_respuesta: respuesta })
    if (r.ok && !r.enviada) setBien(true)
    await leer()
    if (!r.ok) throw new Error(r.motivo)
  }
  if (p.estado !== 'abierta') {
    const [titulo, texto] = {
      superada: [bien ? 'Correcto (stop) prueba superada (stop)' : 'Ya la has superado (stop)', 'Mira en «Agente» si tienes una pista nueva.'],
      enviada: ['Enviado al director (stop)', 'Cuando lo confirme, tendrás tu punto y tu pista.'],
      cerrada: ['Prueba cerrada (stop)', `Alguien la ha saboteado. Vuelve en ${falta(p.falta)}.`],
      espera: ['No era eso (stop)', `Puedes volver a intentarlo en ${falta(p.falta)}. Cambiará un poco.`],
    }[p.estado]
    return (
      <Pantalla quien="yo" para={p.nombre} titulo={<Tira>{titulo}</Tira>}>
        <p>{texto}</p>
        <div className="abajo">{(p.estado === 'cerrada' || p.estado === 'espera') && <Boton tipo="claro" hacer={leer}>Mirar otra vez</Boton>}{salir}</div>
      </Pantalla>
    )
  }
  const c = p.contenido!
  return (
    <Pantalla quien="yo" para="Prueba" titulo={<Tira>{p.nombre}</Tira>}>
      <p>{p.instrucciones}</p>
      {p.prueba === 'telegrama' && <Telegrama palabras={c.palabras!} responder={responder} />}
      {p.prueba === 'coartada' && <>
        <p><b>{c.texto}</b></p>
        <ul className="lista">{c.testigos!.map(([n, t]) => <li key={n}><b>{n}:</b> «{t}»</li>)}</ul>
        <h2>¿Quién miente?</h2>
        <Elegir lista={c.opciones!.map((o) => ({ id: o, nombre: o }))} texto="Responder" hacer={responder} />
      </>}
      {p.prueba === 'maleta' && <Maleta opciones={c.opciones} mirar={() => pedir<string[]>('mirar_maleta', quien)} cerrar={leer} responder={responder} />}
      {p.prueba === 'censura' && <><ul className="lista">{c.lineas!.map((l) => <li key={l}>{l}</li>)}</ul><Escribir etiqueta="El mensaje escondido" responder={responder} /></>}
      {p.prueba === 'observacion' && <><p><b>{c.pregunta}</b></p><Escribir etiqueta="Tu respuesta" responder={responder} /></>}
      {p.prueba === 'rumor' && <Rumor palabra={c.palabra!} gente={p.jugadores!} responder={responder} />}
      <div className="abajo">{salir}</div>
    </Pantalla>
  )
}

type Responder = { responder: (r: string) => Promise<void> }

function Escribir({ etiqueta, responder }: Responder & { etiqueta: string }) {
  const [texto, setTexto] = useState('')
  return (
    <form onSubmit={(ev) => ev.preventDefault()}>
      <label>{etiqueta}<input value={texto} maxLength={100} autoComplete="off" onChange={(ev) => setTexto(ev.target.value)} /></label>
      <Boton disabled={!texto.trim()} hacer={() => responder(texto)}>Responder</Boton>
    </form>
  )
}

function Telegrama({ palabras, responder }: Responder & { palabras: string[] }) {
  const [orden, setOrden] = useState<number[]>([])
  return (
    <>
      <p className="mensaje" aria-live="polite">{orden.length ? <Tira>{orden.map((i) => palabras[i]).join(' ')}</Tira> : <span className="suave">Toca las palabras en orden.</span>}</p>
      <div className="palabras">{palabras.map((p, i) => <button key={i} className="boton claro" disabled={orden.includes(i)} onClick={() => setOrden([...orden, i])}>{p}</button>)}</div>
      <Boton tipo="enlace" disabled={!orden.length} hacer={() => setOrden(orden.slice(0, -1))}>Quitar la última</Boton>
      <Boton disabled={orden.length < palabras.length} hacer={() => responder(orden.map((i) => palabras[i]).join(' '))}>Responder</Boton>
    </>
  )
}

function Maleta({ opciones, mirar, cerrar, responder }: Responder & { opciones?: string[]; mirar: () => Promise<string[]>; cerrar: () => Promise<void> }) {
  const [objetos, setObjetos] = useState<string[]>()
  const [quedan, setQuedan] = useState(20)
  useEffect(() => {
    if (!objetos) return
    const fin = Date.now() + 20000
    const t = setInterval(() => {
      const s = Math.ceil((fin - Date.now()) / 1000)
      setQuedan(s)
      if (s <= 0) { clearInterval(t); void cerrar().then(() => setObjetos(undefined)) }
    }, 250)
    return () => clearInterval(t)
  }, [objetos, cerrar])
  if (objetos) return <><p><b>{Math.max(quedan, 0)} segundos.</b></p><ul className="objetos">{objetos.map((o) => <li key={o}>{o}</li>)}</ul></>
  if (!opciones) return <><p>Solo se abre una vez. Después te preguntaremos qué falta.</p><Boton hacer={async () => setObjetos(await mirar())}>Abrir la maleta</Boton></>
  return <><h2>¿Qué no estaba en la maleta?</h2><Elegir lista={opciones.map((o) => ({ id: o, nombre: o }))} texto="Responder" hacer={responder} /></>
}

function Rumor({ palabra, gente, responder }: Responder & { palabra: string; gente: { id: string; nombre: string }[] }) {
  const [quien, setQuien] = useState<string[]>([])
  return (
    <>
      <Tira grande>{palabra}</Tira>
      <p>Cuando lo consigas, vuelve a escanear el cartel y di quiénes la han dicho.</p>
      <fieldset className="opciones">
        {gente.map((g) => <label key={g.id}><input type="checkbox" checked={quien.includes(g.nombre)} disabled={quien.length === 2 && !quien.includes(g.nombre)}
          onChange={(ev) => setQuien(ev.target.checked ? [...quien, g.nombre] : quien.filter((n) => n !== g.nombre))} />{g.nombre}</label>)}
      </fieldset>
      <Boton disabled={quien.length < 2} hacer={() => responder(quien.join(' y '))}>Enviar al director</Boton>
    </>
  )
}
