import QRCode from 'qrcode'
import { useEffect, useState } from 'react'
import { Boton, Pantalla, Tira } from './ui'

export type Tarjeta = { nombre: string; qr: string }

const enlace = (qr: string) => `${location.origin}${location.pathname}#/e/${qr}`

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
  useEffect(() => { void QRCode.toString(enlace(t.qr), { type: 'svg', margin: 0 }).then(setSvg) }, [t.qr])
  return (
    <article>
      <p className="suave">{partida}</p>
      <Tira>{t.nombre}</Tira>
      <div className="qr" role="img" aria-label={`QR de ${t.nombre}`} dangerouslySetInnerHTML={{ __html: svg }} />
      <p>Escanéalo a solas y no lo enseñes.</p>
      <div className="no-imprimir"><Boton tipo="claro" hacer={async () => { await navigator.clipboard.writeText(enlace(t.qr)); setCopiado(true) }}>{copiado ? 'Copiado' : 'Copiar enlace'}</Boton></div>
    </article>
  )
}
