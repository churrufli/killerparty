import { useState } from 'react'
import { pedir } from './api'
import type { PropsDirector } from './director'
import { Estacion } from './estacion'
import { Jugador } from './jugador'
import { Boton, falta, Tira } from './ui'

const VELOCIDADES = [[0, 'Parado'], [1, 'x1'], [10, 'x10'], [60, 'x60']] as const

/** Reloj y móviles de una partida de prueba. */
export function ControlDePrueba({ e, refrescar, hacer }: PropsDirector) {
  const [salto, setSalto] = useState('')
  const [movil, setMovil] = useState('')
  const [cartel, setCartel] = useState('')
  const id = e.partida.id
  return (
    <section>
      <h2>Reloj de prueba</h2>
      <div className="cuatro">
        {VELOCIDADES.map(([v, t]) => (
          <button key={v} className="boton claro" aria-pressed={e.partida.velocidad === v} onClick={() => { void hacer('poner_velocidad', { p_partida: id, p_velocidad: v })() }}>{t}</button>
        ))}
      </div>
      <Boton tipo="claro" hacer={async () => {
        const s = await pedir<number>('siguiente_suceso', { p_partida: id })
        setSalto(s ? `Has avanzado ${falta(s)}.` : 'No hay nada pendiente del reloj. Haz que alguien actúe.')
        await refrescar()
      }}>Ir a lo siguiente que pase</Boton>
      {salto && <p role="status">{salto}</p>}
      <label>Ver el móvil de
        <select value={movil} onChange={(ev) => { setMovil(ev.target.value); setCartel('') }}>
          <option value="">Nadie</option>
          {e.jugadores.map((j) => <option key={j.id} value={j.id}>{j.nombre}{j.estado !== 'vivo' && ` (${j.estado})`}</option>)}
        </select>
      </label>
      {movil && !!e.estaciones && (
        <label>Escanear con ese móvil
          <select value={cartel} onChange={(ev) => setCartel(ev.target.value)}>
            <option value="">Ningún cartel</option>
            {e.estaciones.filter((c) => c.activa).map((c) => <option key={c.prueba} value={c.codigo!}>{c.nombre}</option>)}
          </select>
        </label>
      )}
      {movil && <div className="movil">{cartel
        ? <Estacion key={movil + cartel} codigo={cartel} jugador={movil} volver={() => setCartel('')} />
        : <Jugador key={movil} id={movil} cada={1500} sinTutorial />}</div>}
    </section>
  )
}

type Caso = { clave: string; nombre: string; debe: string }
type Resultado = { minutos: number; primera_baja: number; acusaciones: number; gana_un_superviviente: boolean }

export function Pruebas({ abrir }: { abrir: (id: string) => void }) {
  const [gente, setGente] = useState(10)
  const [modo, setModo] = useState('normal')
  const [casos, setCasos] = useState<(Caso & { ok?: boolean; pasa?: string })[]>([])
  const [partidas, setPartidas] = useState<Resultado[]>([])

  const probar = async () => {
    const lista = await pedir<Caso[]>('lista_casos')
    setCasos(lista)
    for (const c of lista) {
      const r = await pedir<{ ok: boolean; pasa: string }>('probar_caso', { p_clave: c.clave }).catch((e: Error) => ({ ok: false, pasa: e.message }))
      setCasos((l) => l.map((x) => (x.clave === c.clave ? { ...x, ...r } : x)))
    }
  }
  const simular = async () => {
    const todas: Resultado[] = []
    setPartidas([])
    while (todas.length < 100) {
      // De cuatro en cuatro, para no cargar la base de datos.
      todas.push(...await Promise.all([1, 2, 3, 4].map(() => pedir<Resultado>('simular', { p_jugadores: gente, p_modo: modo }))))
      setPartidas([...todas])
    }
  }
  const mal = casos.filter((c) => c.ok === false).length
  const hechos = casos.filter((c) => c.ok !== undefined).length
  return (
    <>
      <h2>Modo prueba</h2>
      <p>Una partida de mentira, para ti solo y con las mismas reglas.</p>
      <div className="dos">
        <label>Jugadores<select value={gente} onChange={(ev) => setGente(+ev.target.value)}>{[4, 6, 8, 9, 10, 11, 12, 14, 16].map((n) => <option key={n}>{n}</option>)}</select></label>
        <label>Modo<select value={modo} onChange={(ev) => setModo(ev.target.value)}><option value="normal">Normal</option><option value="rapido">Rápido</option></select></label>
      </div>
      <Boton hacer={async () => abrir(await pedir<string>('crear_prueba', { p_jugadores: gente, p_modo: modo }))}>Partida de mentira</Boton>
      <Boton tipo="claro" hacer={probar}>Probar los casos difíciles</Boton>
      {casos.length > 0 && (
        <details>
          <summary><b>{hechos < casos.length ? `Probando ${hechos} de ${casos.length}` : mal ? `Han fallado ${mal}` : 'Todos bien'}</b></summary>
          <ul className="lista">{casos.map((c) => <li key={c.clave}><b>{c.ok === undefined ? '…' : c.ok ? 'Bien.' : 'Mal.'} {c.nombre}</b><br />Debe pasar: {c.debe}.{c.pasa && <><br />Ha pasado: {c.pasa}</>}</li>)}</ul>
        </details>
      )}
      <Boton tipo="claro" hacer={simular}>Jugar 100 partidas</Boton>
      {partidas.length > 0 && <Resumen l={partidas} />}
    </>
  )
}

function Resumen({ l }: { l: Resultado[] }) {
  const media = (f: (r: Resultado) => number) => l.reduce((s, r) => s + f(r), 0) / l.length
  const tramos = [0, 40, 60, 80, 100, 120, 140, 160].map((desde, i, t) => {
    const hasta = t[i + 1] ?? Infinity
    return { nombre: i === 0 ? 'Menos de 40' : hasta === Infinity ? `Más de ${desde}` : `${desde} a ${hasta}`, n: l.filter((r) => r.minutos >= desde && r.minutos < hasta).length }
  })
  const max = Math.max(...tramos.map((t) => t.n))
  return (
    <section>
      <p><Tira grande>{Math.round(media((r) => r.minutos))} minutos</Tira></p>
      <p><b>{l.length} partidas según su duración</b></p>
      <div className="barras">{tramos.map((t) => <div key={t.nombre}><span>{t.nombre}</span><i style={{ width: `${(t.n / max) * 100}%` }} /><b>{t.n}</b></div>)}</div>
      <ul className="lista">
        <li className="fila"><span>Primera eliminación</span><b>min {Math.round(media((r) => r.primera_baja))}</b></li>
        <li className="fila"><span>Acusaciones por partida</span><b>{media((r) => r.acusaciones).toFixed(1).replace('.', ',')}</b></li>
        <li className="fila"><span>Gana alguien que sigue en pie</span><b>{Math.round(media((r) => +r.gana_un_superviviente) * 100)} %</b></li>
      </ul>
      <p className="suave">Supone que cada misión cuesta de media 45 minutos, o 30 en el modo rápido. Solo mide las reglas, no a tus invitados.</p>
    </section>
  )
}
