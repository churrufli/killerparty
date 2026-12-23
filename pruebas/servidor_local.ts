// Hace de Supabase en `npm run local`, contra la base de datos que crea probar.sh.
// No tiene seguridad: cada pestaña dice quién es. Nunca forma parte de la web publicada.
import pg from 'pg'
import type { Plugin } from 'vite'

export function servidorLocal(): Plugin {
  const bd = new pg.Pool({ database: 'killer_pruebas' })
  return {
    name: 'servidor-local',
    configureServer(servidor) {
      servidor.middlewares.use('/local', async (pet, res) => {
        let cuerpo = ''
        for await (const trozo of pet) cuerpo += trozo
        const funcion = pet.url!.slice(1)
        const datos = JSON.parse(cuerpo || '{}') as Record<string, unknown>
        const usuario = String(pet.headers['x-usuario'])
        const c = await bd.connect()
        try {
          if (!/^[a-z_]+$/.test(funcion) || !Object.keys(datos).every((k) => /^[a-z_]+$/.test(k))) throw new Error('Petición rara')
          await c.query('begin')
          await c.query('insert into auth.users values ($1) on conflict do nothing', [usuario])
          await c.query("select set_config('request.jwt.claim.sub', $1, true)", [usuario])
          await c.query('set local role authenticated')
          const args = Object.keys(datos).map((k, i) => `${k} => $${i + 1}`).join(', ')
          const r = await c.query(`select killer.${funcion}(${args}) as r`, Object.values(datos))
          await c.query('commit')
          res.end(JSON.stringify(r.rows[0].r))
        } catch (e) {
          await c.query('rollback')
          res.statusCode = 400
          res.end(JSON.stringify({ message: (e as Error).message }))
        } finally {
          c.release()
        }
      })
    },
  }
}
