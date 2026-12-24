import { createContext, useCallback, useContext, useEffect, useRef, useState, type ButtonHTMLAttributes, type ReactNode } from 'react'
import type { Reloj } from './api'

/** El color dice quién puede mirar la pantalla. */
export type Quien = 'todos' | 'yo' | 'aliado' | 'asesino' | 'director'

/** Abre las instrucciones. Solo existe en las pantallas del jugador. */
export const Ayuda = createContext<(() => void) | null>(null)

export function Pantalla({ quien, para, hora, antes, titulo, children, pie }: {
  quien: Quien; para: string; hora?: ReactNode; antes?: ReactNode; titulo: ReactNode; children: ReactNode; pie?: ReactNode
}) {
  const ayuda = useContext(Ayuda)
  return (
    <div className={`pantalla ${quien}`}>
      <header>
        <p className="cabecera"><span>{para}</span><span>{hora}</span>{ayuda && <button className="ayuda" aria-label="Cómo se juega" onClick={ayuda}>?</button>}</p>
        {antes}
        <h1>{titulo}</h1>
      </header>
      <main>{children}</main>
      {pie}
    </div>
  )
}

export const Tira = ({ children, grande }: { children: ReactNode; grande?: boolean }) => (
  <span className={grande ? 'tira grande' : 'tira'}><span>{children}</span></span>
)

export function Pestanas<T extends string>({ lista, activa, cambiar, marca }: {
  lista: readonly (readonly [T, string])[]; activa: T; cambiar: (t: T) => void; marca?: T
}) {
  return (
    <nav className="pestanas">
      {lista.map(([id, texto]) => (
        <button key={id} aria-current={id === activa ? 'page' : undefined} className={id === marca ? 'marca' : undefined} aria-label={id === marca ? `${texto}, tienes un aviso` : undefined} onClick={() => cambiar(id)}>{texto}</button>
      ))}
    </nav>
  )
}

type PropsBoton = Omit<ButtonHTMLAttributes<HTMLButtonElement>, 'onClick'> & {
  hacer: () => unknown; tipo?: 'principal' | 'claro' | 'enlace'; seguro?: string
}

/** Se bloquea mientras trabaja y enseña el error debajo. Con `seguro`, pide un segundo toque. */
export function Boton({ hacer, tipo = 'principal', seguro, children, disabled, ...resto }: PropsBoton) {
  const [ocupado, setOcupado] = useState(false)
  const [error, setError] = useState('')
  const [preguntando, setPreguntando] = useState(false)
  const montado = useRef(true)
  useEffect(() => { montado.current = true; return () => { montado.current = false } }, [])
  useEffect(() => {
    if (!preguntando) return
    const t = setTimeout(() => setPreguntando(false), 4000)
    return () => clearTimeout(t)
  }, [preguntando])
  const pulsar = async () => {
    if (seguro && !preguntando) { setPreguntando(true); return }
    setPreguntando(false); setOcupado(true); setError('')
    try { await hacer() } catch (e) { if (montado.current) setError((e as Error).message) }
    if (montado.current) setOcupado(false)
  }
  return (
    <>
      <button {...resto} className={`boton ${tipo}`} disabled={disabled || ocupado} onClick={pulsar}>
        {preguntando ? seguro : children}
      </button>
      {error && <p className="error" role="alert">{error}</p>}
    </>
  )
}

/** Lee el estado cada pocos segundos y siempre que se vuelve a la pantalla. */
export function useEstado<T>(leer: () => Promise<T>, cada: number) {
  const [estado, setEstado] = useState<T>()
  const [error, setError] = useState('')
  const [leido, setLeido] = useState(0)
  const turno = useRef(0)
  const refrescar = useCallback(async () => {
    const mio = ++turno.current
    try {
      const e = await leer()
      // Una respuesta que llega tarde no pisa a otra más nueva.
      if (mio === turno.current) { setEstado(e); setLeido(performance.now()); setError('') }
    } catch (e) { if (mio === turno.current) setError((e as Error).message) }
  }, [leer])
  useEffect(() => {
    void refrescar()
    const t = setInterval(() => { if (!document.hidden) void refrescar() }, cada)
    const alVolver = () => { if (!document.hidden) void refrescar() }
    document.addEventListener('visibilitychange', alVolver)
    return () => { turno.current++; clearInterval(t); document.removeEventListener('visibilitychange', alVolver) }
  }, [refrescar, cada])
  return { estado, error, leido, refrescar }
}

/** Segundos del reloj de la partida, que siguen corriendo entre lectura y lectura. */
export function useAhora(reloj: Reloj | undefined, leido: number) {
  const [, tic] = useState(0)
  const corre = !!reloj?.velocidad
  useEffect(() => {
    if (!corre) return
    const t = setInterval(() => tic((n) => n + 1), 500)
    return () => clearInterval(t)
  }, [corre])
  if (!reloj) return 0
  return Math.floor(reloj.ahora + (Math.max(0, performance.now() - leido) / 1000) * reloj.velocidad)
}

export function Elegir({ lista, texto, hacer }: { lista: { id: string; nombre: string }[]; texto: string; hacer: (id: string) => Promise<unknown> }) {
  const [id, setId] = useState('')
  return (
    <>
      <fieldset className="opciones">
        {lista.map((j) => <label key={j.id}><input type="radio" name="quien" checked={id === j.id} onChange={() => setId(j.id)} />{j.nombre}</label>)}
      </fieldset>
      <div className="abajo"><Boton disabled={!id} hacer={() => hacer(id)}>{texto}</Boton></div>
    </>
  )
}

export const minuto = (s: number) => `min ${Math.floor(s / 60)}`

export function falta(s: number) {
  if (s <= 0) return 'un momento'
  if (s < 60) return s === 1 ? '1 segundo' : `${s} segundos`
  const m = Math.ceil(s / 60)
  return m === 1 ? '1 minuto' : `${m} minutos`
}

export const Cargando = ({ error }: { error?: string }) => (
  <div className="pantalla todos"><main><p>{error || 'Un momento…'}</p></main></div>
)

export const Pin = ({ valor, cambiar, etiqueta, oculto }: { valor: string; cambiar: (v: string) => void; etiqueta: string; oculto?: boolean }) => (
  <input className="pin" aria-label={etiqueta} value={valor} onChange={(e) => cambiar(e.target.value.replace(/\D/g, '').slice(0, 4))}
    type={oculto ? 'password' : 'text'} inputMode="numeric" pattern="[0-9]*" autoComplete="off" placeholder="····" />
)
