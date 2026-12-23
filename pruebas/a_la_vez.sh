#!/bin/sh
# Dos móviles hacen lo mismo en el mismo instante: solo uno puede ganar.
# Se ejecuta después de probar.sh, sobre su misma base de datos.
set -e
q() { psql -qXAt -d killer_pruebas -c "set request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001'" "$@" 2>&1; }
i=0
while [ $i -lt 15 ]; do
  p=$(q -c "select killer.crear_prueba(8)")
  q -c "select killer.siguiente_suceso('$p')" >/dev/null
  set -- $(q -F ' ' -c "select o.cazador, killer.mostrar_codigo(o.presa) ->> 'codigo', z.id from killer_privado.objetivos o
    join killer_privado.zonas z on z.partida = o.partida and z.jugable where o.partida = '$p' limit 1")
  q -c "select killer.reclamar('$1', '$2', '$3')" >/dev/null & q -c "select killer.reclamar('$1', '$2', '$3')" >/dev/null & wait
  b=$(q -c "select id from killer_privado.bajas where partida = '$p'")
  [ "$(echo "$b" | wc -w)" = 1 ] || { echo "MAL: bajas repetidas: $b"; exit 1; }
  q -c "select killer.resolver_baja('$b', true)" >/dev/null & q -c "select killer.resolver_baja('$b', true)" >/dev/null & wait
  n=$(q -c "select count(*) from killer_privado.puntos x join killer_privado.jugadores j on j.id = x.jugador where j.partida = '$p'")
  [ "$n" = 1 ] || { echo "MAL: puntos repetidos"; exit 1; }
  q -c "select killer.borrar_partida('$p')" >/dev/null
  i=$((i + 1))
done
echo "A LA VEZ, BIEN"
