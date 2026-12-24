import QRCode from 'qrcode'
import { useEffect, useState } from 'react'
import type { Cartel } from './api'
import { Boton, Pantalla, Tira } from './ui'

export type Tarjeta = { nombre: string; qr: string }

const enlace = (que: 'e' | 'p' | 'j', codigo: string) => `${location.origin}${location.pathname}#/${que}/${codigo}`

/** Vuelve a abrir el perfil de alguien en el móvil con el que entró. En otro no da acceso, así que no es un secreto. */
export function MandarEnlace({ id, nombre }: { id: string; nombre: string }) {
  const [copiado, setCopiado] = useState(false)
  const mandar = async () => {
    const url = enlace('j', id)
    if (navigator.share) {
      // Cerrar el menú de compartir sin elegir nada también llega como error.
      try { await navigator.share({ text: `${nombre}, vuelve a la partida:`, url }); return } catch (e) { if ((e as Error).name === 'AbortError') return }
    }
    await navigator.clipboard.writeText(url); setCopiado(true)
  }
  return <Boton tipo="enlace" hacer={mandar}>{copiado ? 'Enlace copiado' : 'Mandarle su enlace'}</Boton>
}

/** Los QR solo existen en esta página: el servidor guarda una huella y no puede volver a enseñarlos. */
export function Tarjetas({ partida, lista, volver }: { partida: string; lista: Tarjeta[]; volver: () => void }) {
  return (
    <Pantalla quien="director" para="Para el director" titulo={<Tira>Tarjetas</Tira>}>
      <p className="no-imprimir"><b>Imprímelas o repártelas ahora.</b> Al salir de aquí no se pueden volver a ver.</p>
      <div className="tarjetas">{lista.map((t) => <Una key={t.qr} partida={partida} t={t} />)}</div>
      <div className="abajo no-imprimir">
        <Boton hacer={() => print()}>Imprimir</Boton>
        <Boton tipo="enlace" seguro="¿Seguro? No se verán más" hacer={volver}>Ya las tengo</Boton>
      </div>
    </Pantalla>
  )
}

function Una({ partida, t }: { partida: string; t: Tarjeta }) {
  const [svg, setSvg] = useState('')
  const [copiado, setCopiado] = useState(false)
  useEffect(() => { void QRCode.toString(enlace('e', t.qr), { type: 'svg', margin: 0 }).then(setSvg) }, [t.qr])
  return (
    <article>
      <p className="suave">{partida}</p>
      <Tira>{t.nombre}</Tira>
      <div className="qr" role="img" aria-label={`QR de ${t.nombre}`} dangerouslySetInnerHTML={{ __html: svg }} />
      <p>Escanéalo a solas y no lo enseñes.</p>
      <div className="no-imprimir"><Boton tipo="claro" hacer={async () => { await navigator.clipboard.writeText(enlace('e', t.qr)); setCopiado(true) }}>{copiado ? 'Copiado' : 'Copiar enlace'}</Boton></div>
    </article>
  )
}

/** Carteles para pegar por la fiesta. Se pueden volver a abrir cuando haga falta. */
export function Carteles({ partida, lista, volver }: { partida: string; lista: Cartel[]; volver: () => void }) {
  return (
    <Pantalla quien="director" para="Para el director" titulo={<Tira>Carteles</Tira>}>
      <p className="no-imprimir">Imprímelos y pégalos por la fiesta, separados y donde se vean.</p>
      <div className="tarjetas">{lista.map((c) => <UnCartel key={c.prueba} partida={partida} c={c} />)}</div>
      <div className="abajo no-imprimir">
        <Boton hacer={() => print()}>Imprimir</Boton>
        <Boton tipo="enlace" hacer={volver}>Volver</Boton>
      </div>
    </Pantalla>
  )
}

function UnCartel({ partida, c }: { partida: string; c: Cartel }) {
  const [svg, setSvg] = useState('')
  useEffect(() => { void QRCode.toString(enlace('p', c.codigo!), { type: 'svg', margin: 0 }).then(setSvg) }, [c.codigo])
  return (
    <article>
      <p className="suave">{partida}</p>
      <Tira>{c.nombre}</Tira>
      <div className="qr" role="img" aria-label={`QR de ${c.nombre}`} dangerouslySetInnerHTML={{ __html: svg }} />
      <p>Escanéalo si estás jugando. Hay premio.</p>
    </article>
  )
}
