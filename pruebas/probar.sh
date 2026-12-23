#!/bin/sh
# Crea una base de datos vacía, aplica las migraciones y prueba las reglas.
# Usa la conexión de psql (PGHOST, PGUSER...). Nunca apuntar a la base de datos real.
set -e
cd "$(dirname "$0")/.."
BD=killer_pruebas
psql -qX -d postgres -c "drop database if exists $BD" -c "create database $BD"
for f in pruebas/entorno.sql supabase/migrations/*.sql pruebas/reglas.sql; do
  psql -qX -v ON_ERROR_STOP=1 -d "$BD" -f "$f"
done
