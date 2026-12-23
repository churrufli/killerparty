// Dos sonidos hechos al momento, sin archivos. El navegador no deja sonar nada
// hasta que se toca la página, así que se prepara con el primer toque.
let audio: AudioContext | undefined

const despertar = () => {
  audio ??= new AudioContext()
  if (audio.state !== 'running') void audio.resume()
}
for (const tipo of ['pointerup', 'keydown']) addEventListener(tipo, despertar)

// Frecuencia, cuándo empieza y cuánto dura, en segundos.
const NOTAS = {
  tablon: [[1320, 0, 0.12], [1760, 0.14, 0.5]],
  baja: [[392, 0, 0.3], [311, 0.32, 0.3], [196, 0.64, 0.9]],
}

export function avisar(tipo: keyof typeof NOTAS) {
  navigator.vibrate?.(tipo === 'baja' ? [300, 120, 300] : 200)
  if (audio?.state !== 'running') return
  for (const [tono, desde, dura] of NOTAS[tipo]) {
    const t = audio.currentTime + desde
    const nota = audio.createOscillator()
    const volumen = audio.createGain()
    nota.type = 'triangle'
    nota.frequency.value = tono
    volumen.gain.setValueAtTime(0, t)
    volumen.gain.linearRampToValueAtTime(0.5, t + 0.01)
    volumen.gain.exponentialRampToValueAtTime(0.001, t + dura)
    nota.connect(volumen).connect(audio.destination)
    nota.start(t)
    nota.stop(t + dura)
  }
}
