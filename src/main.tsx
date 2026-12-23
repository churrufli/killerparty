import { StrictMode, useEffect, useState } from 'react'
import { createRoot } from 'react-dom/client'
import { haySesion, pedir } from './api'
import { Director, PanelPartida } from './director'
import { Entrar } from './entrar'
import { Estacion } from './estacion'
import './estilo.css'
import { Jugador } from './jugador'
import { Pantalla, Tira } from './ui'

function Inicio() {
  const [mias, setMias] = useState<{ jugador: string; nombre: string; partida: string }[]>([])
  useEffect(() => { void haySesion().then((si) => (si ? pedir<typeof mias>('mis_jugadores').then(setMias) : undefined)).catch(() => {}) }, [])
  return (
    <Pantalla quien="todos" para="Un juego de misiones secretas" titulo={<Tira grande>Killer Party</Tira>}>
      <p>Para entrar, escanea el QR de tu tarjeta con la cámara del móvil.</p>
      {mias.length > 0 && <ul className="lista">{mias.map((m) => <li key={m.jugador}><a href={`#/j/${m.jugador}`}>Volver a {m.partida}, como {m.nombre}</a></li>)}</ul>}
      <div className="abajo"><a href="#/d">Soy el director</a></div>
    </Pantalla>
  )
}

function App() {
  const [ruta, setRuta] = useState(location.hash)
  useEffect(() => {
    const f = () => { setRuta(location.hash); scrollTo(0, 0) }
    addEventListener('hashchange', f)
    return () => removeEventListener('hashchange', f)
  }, [])
  const [, que, id] = ruta.split('/')
  if (que === 'e' && id) return <Entrar key={id} qr={id} />
  if (que === 'j' && id) return <Jugador key={id} id={id} />
  if (que === 'p' && id) return <Estacion key={id} codigo={id} />
  if (que === 'd') return id ? <PanelPartida key={id} id={id} /> : <Director />
  return <Inicio />
}

createRoot(document.getElementById('app')!).render(<StrictMode><App /></StrictMode>)
