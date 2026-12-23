import { useEffect, useState } from 'react'
import { pedir, sesionDeJugador, type Respuesta } from './api'
import { Boton, Cargando, Pantalla, Pin, Tira } from './ui'

const NORMAS = [
  'No toco a nadie, no corro y no llevo armas, ni de juguete.',
  'Un no es un no. No insisto.',
  'No molesto a quien no juega.',
  'No entro en espacios privados sin invitación.',
  'Si me eliminan, no cuento quién ha sido.',
  'Puedo retirarme cuando quiera.',
  'El director tiene la última palabra.',
]

type Invitacion = { partida: string; nombre: string; tiene_pin: boolean }

export function Entrar({ qr }: { qr: string }) {
  const [inv, setInv] = useState<Invitacion | null>()
  const [error, setError] = useState('')
  const [normas, setNormas] = useState(false)
  const [pin, setPin] = useState('')
  useEffect(() => {
    sesionDeJugador().then(() => pedir<Invitacion | null>('ver_invitacion', { p_qr: qr })).then(setInv, (e) => setError(e.message))
  }, [qr])

  if (inv === undefined) return <Cargando error={error} />
  if (!inv) {
    return (
      <Pantalla quien="todos" para="Killer Party" titulo={<Tira>Este QR ya no vale</Tira>}>
        <p>Pide al director una tarjeta nueva.</p>
      </Pantalla>
    )
  }
  if (!inv.tiene_pin && !normas) {
    return (
      <Pantalla quien="todos" para={`Hola, ${inv.nombre}`} titulo={<Tira>Antes de jugar</Tira>}>
        <ul className="lista">{NORMAS.map((n) => <li key={n}>{n}</li>)}</ul>
        <p><b>Si alguien dice «Fuera de juego», todo se para</b> y nadie pregunta.</p>
        <div className="abajo"><Boton hacer={() => setNormas(true)}>Acepto</Boton></div>
      </Pantalla>
    )
  }
  const entrar = async () => {
    const r = await pedir<Respuesta & { jugador: string }>('entrar', { p_qr: qr, p_pin: pin, p_acepto: true })
    if (!r.ok) { setPin(''); throw new Error(r.motivo) }
    // Quita el secreto del QR del historial del móvil.
    location.replace(`#/j/${r.jugador}`)
  }
  return (
    <Pantalla quien="todos" para={inv.partida} titulo={<Tira grande>Killer Party</Tira>}>
      <p><b>Hola, {inv.nombre}.</b></p>
      <p>{inv.tiene_pin ? 'Escribe tu PIN para volver a entrar.' : 'Inventa un PIN de cuatro cifras. Lo necesitarás si se cierra la página.'}</p>
      <Pin etiqueta="PIN" valor={pin} cambiar={setPin} oculto={inv.tiene_pin} />
      <div className="abajo"><Boton disabled={pin.length < 4} hacer={entrar}>Entrar</Boton></div>
    </Pantalla>
  )
}
