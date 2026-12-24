import { useState, type ReactNode } from 'react'
import { Boton, Pantalla, Tira } from './ui'

const pasos = (carteles: boolean): [string, ReactNode][] => [
  ['Tienes una misión secreta (stop)', <>
    <p>Te tocará una persona y algo que tiene que hacer, decir o darte. Consíguelo sin que sospeche.</p>
    <p><b>No puedes decirle que es por el juego.</b> Invéntate una excusa.</p>
    <p>Para verla, ve a «Misión» y mantén el dedo en el botón negro. Al soltarlo, se tapa.</p>
  </>],
  ['Si lo consigues (stop)', <>
    <p>Pulsa <b>«Lo ha hecho»</b> y enséñale la pantalla. Solo sale tu misión, nada más.</p>
    <p>Pídele su número, que lo saca en «He caído». Escríbelo y di dónde ha sido.</p>
    <p>Cuando el director lo confirme, pasas a buscar a quien buscaba esa persona.</p>
  </>],
  ['Alguien te busca a ti (stop)', <>
    <p>Si te piden algo raro, di en alto <b>«¡Te veo venir!»</b> antes de hacerlo.</p>
    <p>Después ve a la pestaña «Te veo venir» y elige quién crees que te busca.</p>
    <p>Si aciertas, te salvas. Si fallas, pierdes 1 punto. Tienes tres intentos.</p>
  </>],
  ['Si te pillan (stop)', <>
    <p>Que te enseñe su misión. Si es verdad, ve a <b>«He caído»</b>, saca tu número y enséñaselo.</p>
    <p>Desde ese momento eres testigo. No cuentes quién ha sido ni qué te ha pedido.</p>
    <p>Tendrás tareas propias para seguir sumando puntos.</p>
  </>],
  ['Tu ficha de agente (stop)', <>
    <p>En «Agente» tienes un <b>rol</b> con una habilidad que solo puedes usar una vez.</p>
    <p>También media frase rara. Tu <b>aliado</b> tiene la otra media. Uno dice el principio por la fiesta y el otro contesta con el final. Así os encontráis.</p>
    {carteles && <p>Si ves un <b>cartel con QR</b>, escanéalo. Las pruebas dan puntos y pistas.</p>}
    <p className="suave">Si algo de esto no te sale, es que esta partida no lo usa.</p>
  </>],
  ['Gana quien suma más puntos (stop)', <>
    <p>Eliminar da de 2 a 4 puntos. Llegar en pie al final, 3.</p>
    <p>También tienes dos encargos pequeños, de 1 punto, que puedes hacer con cualquiera. Márcalos en «Misión», con <b>«Hecho»</b>.</p>
    <p>Si dudas, toca el <b>?</b> de arriba.</p>
  </>],
]

export function Tutorial({ carteles, hecho }: { carteles: boolean; hecho: () => void }) {
  const PASOS = pasos(carteles)
  const [n, setN] = useState(0)
  const [titulo, texto] = PASOS[n]
  const ultimo = n === PASOS.length - 1
  return (
    <Pantalla quien="todos" para="Cómo se juega" hora={`${n + 1} de ${PASOS.length}`} titulo={<Tira>{titulo}</Tira>}>
      {texto}
      <div className="abajo">
        <Boton hacer={() => (ultimo ? hecho() : setN(n + 1))}>{ultimo ? 'Entendido' : 'Siguiente'}</Boton>
        {n > 0 && <Boton tipo="enlace" hacer={() => setN(n - 1)}>Anterior</Boton>}
        {!ultimo && <Boton tipo="enlace" hacer={hecho}>Saltar</Boton>}
      </div>
    </Pantalla>
  )
}

const dudas = (carteles: boolean): [string, ReactNode][] => [
  ['Quiero ver mi misión', <>En «Misión», mantén el dedo en el botón negro. Hazlo a solas.</>],
  ['No se me ocurre cómo', <>En «Misión», abajo del todo, pulsa «Dame una idea para conseguirlo».</>],
  ['No me gusta mi misión', <>En «Misión», abajo del todo, pulsa «Cambiar de misión». La nueva tarda unos minutos.</>],
  ['He conseguido mi misión', <>En «Misión», pulsa «Lo ha hecho». Sale solo tu misión, para que se la enseñes. Después, escribe su número.</>],
  ['Me han pillado', <>Comprueba su misión. Después, en «He caído», pulsa «Sacar mi número» y enséñaselo.</>],
  ['Creo que alguien va a por mí', <>Di en alto «¡Te veo venir!» antes de hacer lo que te pide. Después, elige quién es en «Te veo venir».</>],
  ['He hecho un encargo', <>En «Misión», pulsa «Hecho» al lado del encargo y di con quién.</>],
  ['Quiero usar mi habilidad', <>En «Agente», pulsa «Usar mi habilidad». Solo se puede una vez.</>],
  ['No sé quién es mi aliado', <>En «Agente» tienes media frase. Si es el principio, dilo por ahí hasta que alguien lo termine. Si es el final, tienes una pista de lo que dirá tu aliado: cuando lo oigas, contesta con tu final.</>],
  ['Creo que he encontrado a mi aliado', <>Decid la frase entre los dos. Si encaja, en «Agente», pulsad «He encontrado a mi aliado». Uno escribe el número del otro.</>],
  ...(carteles ? [['He visto un cartel con QR', <>Escanéalo con la cámara, en el mismo navegador con el que juegas. Cada prueba se supera una vez.</>] as [string, ReactNode]] : []),
  ['Tengo un aviso privado', <>Alguien te ha propuesto algo. Míralo a solas en «Agente» y contesta pronto, porque algunas propuestas caducan.</>],
  ['Estoy fuera, ¿y ahora qué?', <>En «Partida» tienes tus tareas de testigo, de 1 punto cada una. No ayudes a nadie ni cuentes lo que sabes.</>],
  ['No estoy de acuerdo', <>Si te dan por fuera y no ha sido así, pulsa «No ha sido así». Decide el director.</>],
  ['Quiero parar', <>Di «Fuera de juego». Todo se para y nadie pregunta. Para irte, en «Partida», pulsa «Me voy de la partida».</>],
]

export function Instrucciones({ carteles, volver }: { carteles: boolean; volver: () => void }) {
  const [tutorial, setTutorial] = useState(false)
  if (tutorial) return <Tutorial carteles={carteles} hecho={() => setTutorial(false)} />
  return (
    <Pantalla quien="todos" para="Para todos" titulo={<Tira>Cómo se juega</Tira>}>
      <p>Toca lo que te ha pasado.</p>
      <div>{dudas(carteles).map(([t, r]) => <details key={t}><summary><b>{t}</b></summary><p>{r}</p></details>)}</div>
      <div className="abajo">
        <Boton hacer={volver}>Volver al juego</Boton>
        <Boton tipo="enlace" hacer={() => setTutorial(true)}>Ver el tutorial otra vez</Boton>
      </div>
    </Pantalla>
  )
}
