# Killer Party

Juego de rol en vivo para una fiesta: identidades ocultas, misiones y un director de juego.

## Cómo está hecho

- `supabase/migrations`: datos y reglas. Todo vive en dos esquemas propios, `killer` (las funciones que usa la app) y `killer_privado` (las tablas, sin acceso directo).
- `src`: la web, en React. Sin servidor propio: todo lo decide la base de datos.
- `pruebas`: comprueban las reglas en una base de datos vacía de Postgres 16 o posterior, nunca en la real.

```sh
PGHOST=localhost PGUSER=postgres ./pruebas/probar.sh
PGHOST=localhost PGUSER=postgres ./pruebas/a_la_vez.sh
```

Para poder crear partidas, la cuenta del director tiene que estar en `killer_privado.directores`.

## La web

Copia `.env.example` como `.env` y pon la dirección y la clave pública de Supabase. Hay que exponer el esquema `killer` en los ajustes de la API y permitir las entradas anónimas.

```sh
npm install
npm run dev     # con Supabase
npm run local   # sin Supabase, contra la base de datos de probar.sh
npm run build   # deja la web en dist/
```
