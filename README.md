# Killer Party

Juego de rol en vivo para una fiesta: identidades ocultas, misiones y un director de juego.

## Cómo está hecho

- `supabase/migrations`: datos y reglas. Todo vive en dos esquemas propios, `killer` (las funciones que usa la app) y `killer_privado` (las tablas, sin acceso directo).
- `pruebas`: comprueban las reglas en una base de datos vacía de Postgres 16 o posterior, nunca en la real.

```sh
PGHOST=localhost PGUSER=postgres ./pruebas/probar.sh
PGHOST=localhost PGUSER=postgres ./pruebas/a_la_vez.sh
```

Para poder crear partidas, la cuenta del director tiene que estar en `killer_privado.directores`.
