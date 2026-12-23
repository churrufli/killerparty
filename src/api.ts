import { createClient } from '@supabase/supabase-js'

// En `npm run local` no hay Supabase: contesta pruebas/servidor_local.ts.
const LOCAL = import.meta.env.MODE === 'ensayo'

const supabase = LOCAL
  ? null!
  : createClient(import.meta.env.VITE_SUPABASE_URL, import.meta.env.VITE_SUPABASE_CLAVE_PUBLICA, {
      db: { schema: 'killer' },
      auth: { storageKey: 'killerparty' },
    })

const DIRECTOR_LOCAL = '00000000-0000-0000-0000-000000000001'

/** Llama a una función del esquema killer. Los errores ya vienen explicados en español. */
export async function pedir<T = void>(funcion: string, datos: Record<string, unknown> = {}): Promise<T> {
  if (LOCAL) {
    const r = await fetch(`/local/${funcion}`, {
      method: 'POST',
      headers: { 'x-usuario': sessionStorage.usuario ?? '' },
      body: JSON.stringify(datos),
    })
    const texto = await r.text()
    const j = texto ? JSON.parse(texto) : null
    if (!r.ok) throw new Error(j.message)
    return j
  }
  const { data, error } = await supabase.rpc(funcion, datos)
  if (error) throw new Error(error.code ? error.message : 'No hay conexión. Se volverá a intentar.')
  return data as T
}

export async function haySesion(): Promise<boolean> {
  if (LOCAL) return !!sessionStorage.usuario
  return !!(await supabase.auth.getSession()).data.session
}

/** Quien juega no tiene cuenta: solo una sesión anónima en su móvil. */
export async function sesionDeJugador() {
  if (await haySesion()) return
  if (LOCAL) {
    sessionStorage.usuario = crypto.randomUUID()
    return
  }
  const { error } = await supabase.auth.signInAnonymously()
  if (error) throw new Error('No se ha podido abrir la sesión. Prueba otra vez en un momento.')
}

export async function sesionDeDirector(correo: string, clave: string) {
  if (LOCAL) {
    sessionStorage.usuario = DIRECTOR_LOCAL
    return
  }
  const { error } = await supabase.auth.signInWithPassword({ email: correo, password: clave })
  if (error) throw new Error('El correo o la contraseña no coinciden.')
}

export async function salir() {
  if (LOCAL) sessionStorage.removeItem('usuario')
  else await supabase.auth.signOut({ scope: 'local' })
}

export type Fase = 'registro' | 'repartida' | 'tregua' | 'caza' | 'final'
export type Reloj = { ahora: number; velocidad: number; pausada: boolean; fase: Fase; tregua_fin: number | null }
export type Zona = { id: string; nombre: string; jugable: boolean }
export type Noticia = { id: number; texto: string; en: number; solo_para_mi?: boolean; tipo?: 'sistema' | 'tablon' | 'baja' }
export type Puesto = { id: string; nombre: string; alias: string | null; estado: string; puntos: number; bajas: number; encargos: number; puesto: number }
export type Respuesta = { ok: boolean; motivo?: string }

export type AvisoVigente = { tipo: 'amnistia' | 'concurso' | 'sin_esperas'; hasta: number }

export type EstadoJugador = {
  partida: Reloj & { nombre: string; modo: string; es_prueba: boolean }
  yo: { id: string; nombre: string; alias: string | null; estado: 'vivo' | 'pendiente' | 'testigo' | 'retirado'; acusaciones: number; descanso_hasta: number; puntos: number }
  jugadores: { id: string; nombre: string; estado: string }[]
  zonas: Zona[]
  objetivos: { id: string; presa: string; origen: string; mision: string | null; excusa: string | null; puntos: number; mision_desde: number; caduca: number | null }[]
  encargos: { id: string; texto: string; hecho: boolean }[]
  codigo: { codigo: string; caduca: number } | null
  baja_pendiente: { soy_victima: boolean; de_acuerdo: boolean | null; mision: string | null } | null
  herencia: { presa: string; mision: string | null; puntos: number | null } | null
  noticias: Noticia[]
  puntos: { cantidad: number; motivo: string; en: number }[]
  clasificacion: Puesto[] | null
  historia: { asesino: string; victima: string; mision: string; zona: string | null; en: number }[] | null
  // Lo que sigue no llega si a la base de datos le falta la última migración.
  rol?: { clave: string; nombre: string; habilidad: string; usado: boolean } | null
  salvoconducto?: boolean
  avisos?: AvisoVigente[]
  treguas?: { id: string; con: string; estado: 'propuesta' | 'aceptada'; mia: boolean; hasta: number }[]
  alianza?: {
    estado: 'pendiente' | 'sellada' | 'propuesta' | 'votando' | 'resuelta' | 'rota'
    empieza: boolean; frase: string; codigo: string; aliado: string | null
    ventaja: 'sobre' | 'salvoconducto' | 'exclusiva' | null; para_mi: boolean | null; propuesta_mia: boolean | null; ya_vote: boolean
  } | null
  pistas?: { id: number; texto: string; en: number }[]
  pruebas?: { id: string; nombre: string; superada: boolean; cerrada_hasta: number }[]
  tareas?: { id: string; texto: string; pide: 'texto' | 'quien'; estado: 'pendiente' | 'enviada' | 'hecha' }[]
  revelado?: { nombre: string; rol: string | null; aliado: string | null }[] | null
}

export type Cartel = { prueba: string; nombre: string; activa: boolean; codigo: string | null; pregunta: string | null; respuesta: string | null; superadas: number }

export type EstadoDirector = {
  partida: Reloj & { id: string; nombre: string; modo: 'normal' | 'rapido'; es_prueba: boolean; material: string[] }
  jugadores: {
    id: string; nombre: string; alias: string | null; estado: string; dentro: boolean; acusaciones: number; puntos: number
    objetivos: { presa: string; mision: string | null; origen: string; mision_desde: number }[]
  }[]
  bajas_pendientes: { id: string; asesino: string; victima: string; mision: string; puntos: number; zona: string | null; de_acuerdo: boolean | null; pedida_en: number }[]
  zonas: Zona[]
  noticias: Noticia[]
  registro: Noticia[]
  ritmo_lento: boolean
  clasificacion: Puesto[]
  extras?: { roles: boolean; alianzas: boolean }
  avisos?: AvisoVigente[]
  papeles?: Record<string, { rol: string | null; usado: boolean; salvoconducto: boolean; aliado: string | null; alianza: string | null }>
  estaciones?: Cartel[]
  solicitudes?: { id: string; tipo: 'anonima' | 'tarea' | 'rumor'; quien: string; texto: string; tarea: string | null; en: number }[]
}
