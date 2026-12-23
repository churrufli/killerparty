-- Reglas y permisos, siempre con el papel que tendrá la app.
\set ON_ERROR_STOP on
insert into auth.users values
  ('00000000-0000-0000-0000-000000000001'), ('00000000-0000-0000-0000-000000000002'), ('00000000-0000-0000-0000-000000000003');
insert into killer_privado.directores values ('00000000-0000-0000-0000-000000000001');

create function pg_temp.soy(n int) returns void language sql as
  $$ select set_config('request.jwt.claim.sub', '00000000-0000-0000-0000-00000000000' || n, false) $$;
create function pg_temp.falla(q text, como text) returns void language plpgsql as $$
begin
  begin execute q; exception when others then
    if sqlerrm like como then return; end if;
    raise exception 'Error inesperado en «%»: %', q, sqlerrm;
  end;
  raise exception 'Debía fallar: %', q;
end $$;

set role authenticated;
select pg_temp.soy(1);

-- Los casos del modo prueba, veinte veces cada uno porque el reparto es al azar.
do $$
declare c jsonb; r jsonb; mal int := 0;
begin
  for c in select * from jsonb_array_elements(killer.lista_casos()) loop
    for i in 1..20 loop
      r := killer.probar_caso(c ->> 'clave');
      if not (r ->> 'ok')::boolean then mal := mal + 1; raise warning 'MAL % : %', c ->> 'clave', r ->> 'pasa'; exit; end if;
    end loop;
    raise notice '% : %', c ->> 'nombre', r ->> 'pasa';
  end loop;
  if mal > 0 then raise exception '% casos mal', mal; end if;
end $$;

-- Partidas al azar: cualquiera intenta cualquier cosa. Solo valen los «no» previstos,
-- y el círculo, los puntos y las alianzas tienen que seguir cuadrando.
reset role;
do $$
declare v uuid; j uuid; o uuid; q int; r jsonb; hechas int[] := array_fill(0, array[14]); e record;
begin
  for i in 1..8 loop
    v := killer.crear_prueba(5 + i % 8, case when i % 3 = 0 then 'rapido' else 'normal' end);
    for paso in 1..200 loop
      exit when (select fase from killer_privado.partidas where id = v) = 'final';
      select id into j from killer_privado.jugadores where partida = v order by random() limit 1;
      select id into o from killer_privado.jugadores where partida = v order by random() limit 1;
      q := 1 + floor(random() * 14)::int;
      begin
        case q
        when 1 then perform killer.usar_habilidad(j, case (select rol from killer_privado.jugadores where id = j)
          when 'saboteador' then (select id from killer_privado.estaciones where partida = v order by random() limit 1) else o end, 'Nota');
        when 2 then perform killer.responder_tregua(con, id, random() < 0.7) from killer_privado.treguas where partida = v and estado = 'propuesta';
        when 3 then perform killer.sellar_alianza(j, (select y.codigo from killer_privado.alianza_partes z
          join killer_privado.alianza_partes y on y.alianza = z.alianza and y.jugador <> j where z.jugador = j));
        when 4 then perform killer.proponer_ventaja(j, (array['sobre', 'salvoconducto', 'exclusiva', 'exclusiva'])[1 + floor(random() * 4)::int], j);
        when 5 then perform killer.aceptar_ventaja(j);
        when 6 then perform killer.votar_exclusiva(y.jugador, random() < 0.5) from killer_privado.alianza_partes y
          join killer_privado.alianzas w on w.id = y.alianza where w.partida = v and w.estado = 'votando' and y.comparte is null;
        when 7 then perform killer.responder_prueba(e2.codigo, coalesce((select respuestas[1] from killer_privado.pruebas_variantes w
            join killer_privado.respuestas s on s.variante = w.variante and s.jugador = j and s.estacion = e2.id where w.prueba = e2.prueba), 'verde'), j)
          from (select * from killer_privado.estaciones where partida = v order by random() limit 1) e2,
            lateral (select killer.abrir_prueba(e2.codigo, j)) z;
        when 8 then perform killer.resolver_solicitud(id, random() < 0.7) from killer_privado.solicitudes where partida = v and estado = 'pendiente';
        when 9 then perform killer.entregar_tarea(j, (select id from killer_privado.tareas where jugador = j and estado = 'pendiente' limit 1), 'Algo', o);
        when 10 then perform killer.lanzar_aviso(v, (array['amnistia', 'concurso', 'sin_esperas', 'filtracion'])[1 + floor(random() * 4)::int]);
        when 11 then perform killer.acusar(j, o);
        when 12 then perform killer_privado.hacer_caer((select id from killer_privado.objetivos where cazador = j and estado = 'vigente' limit 1));
        when 13 then perform killer.resolver_baja(id, random() < 0.8) from killer_privado.bajas where partida = v and estado = 'pendiente';
        when 14 then if random() < 0.05 then perform killer.retirarse(j); end if;
        end case;
        hechas[q] := hechas[q] + 1;
      exception when raise_exception or insufficient_privilege then null;
      end;
      if (select fase from killer_privado.partidas where id = v) <> 'final' then
        perform killer.pasar_tiempo(v, floor(random() * 90)::int);
        assert killer_privado.circulo_entero(v), 'Círculo roto después de ' || q;
      end if;
      r := killer.estado_jugador(j);
      assert (r -> 'yo' ->> 'estado') = 'testigo' or r -> 'alianza' ->> 'estado' is distinct from 'pendiente' or r -> 'alianza' ->> 'aliado' is null;
    end loop;
    perform killer.estado_director(v);
    for e in select x.jugador, count(*) filter (where motivo like 'Prueba:%') as pruebas, count(*) filter (where motivo = 'Alianza sellada') as sellos,
        count(*) filter (where motivo = 'Tarea de testigo') as tareas from killer_privado.puntos x join killer_privado.jugadores k on k.id = x.jugador
        where k.partida = v group by 1 loop
      assert e.pruebas <= 4 and e.sellos <= 1 and e.tareas <= 4, 'Puntos de más';
    end loop;
    perform killer.borrar_partida(v);
  end loop;
  assert not 0 = any (hechas), 'Alguna acción no ha salido nunca: ' || hechas::text;
  raise notice 'Partidas al azar, veces que ha salido cada acción: %', hechas;
end $$;
set role authenticated;

-- Partida real, con dos móviles.
select killer.crear_partida('Fiesta') as p \gset
select killer.invitar(:'p', n) from unnest(array['Uno', 'Dos', 'Tres', 'Cuatro']) n;
select (killer.estado_director(:'p') -> 'jugadores' -> 0 ->> 'id') as j1, (killer.estado_director(:'p') -> 'jugadores' -> 1 ->> 'id') as j2 \gset
select killer.crear_acceso(:'j1') as qr1 \gset
select killer.crear_acceso(:'j2') as qr2 \gset
select pg_temp.falla(format('select killer.repartir(%L)', :'p'), 'Falta gente%');
-- En una partida real, el director no puede mirar ni usar el móvil de nadie, ni tocar el reloj.
select pg_temp.falla(format('select killer.estado_jugador(%L)', :'j1'), 'No tienes acceso%');
select pg_temp.falla(format('select killer.pasar_tiempo(%L, 60)', :'p'), 'Solo en partidas de prueba%');

select pg_temp.soy(2);
select pg_temp.falla(format('select killer.entrar(%L, ''1234'', false)', :'qr1'), '%aceptar%');
do $$ begin assert killer.ver_invitacion('no-existe') is null; end $$;
select (killer.entrar(:'qr1', '1234', true) ->> 'ok')::boolean as ok \gset
\if :ok \else \quit 1 \endif
select pg_temp.falla(format('select killer.estado_jugador(%L)', :'j2'), 'No tienes acceso%');
select pg_temp.falla(format('select killer.reclamar(%L, ''0000'', null)', :'j2'), 'No tienes acceso%');
select pg_temp.falla(format('select killer.estado_director(%L)', :'p'), 'No diriges%');
select pg_temp.falla(format('select killer.repartir(%L)', :'p'), 'No diriges%');
select pg_temp.falla('select killer.crear_partida(''Mía'')', 'Tu cuenta no puede%');
select pg_temp.falla('select killer.simular()', 'Tu cuenta no puede%');
select pg_temp.falla(format('select killer.usar_habilidad(%L)', :'j2'), 'No tienes acceso%');
select pg_temp.falla(format('select killer.lanzar_aviso(%L, ''amnistia'')', :'p'), 'No diriges%');
select pg_temp.falla('select killer.abrir_prueba(''nada'')', 'Este QR%');
select pg_temp.falla('select * from killer_privado.alianza_partes', 'permission denied%');
select pg_temp.falla('select * from killer_privado.objetivos', 'permission denied%');
select pg_temp.falla('select killer_privado.elegir_mision(null)', 'permission denied%');

-- Cinco PIN equivocados bloquean el acceso, incluso con el correcto. Un QR nuevo lo arregla.
select pg_temp.soy(3);
select killer.entrar(:'qr1', '0000', true) from generate_series(1, 5);
select (killer.entrar(:'qr1', '1234', true) ->> 'motivo') like 'Demasiados%' as ok \gset
\if :ok \else \quit 1 \endif
select pg_temp.soy(1);
select killer.crear_acceso(:'j1') as nuevo \gset
select pg_temp.soy(3);
select not (killer.entrar(:'qr1', '1234', true) ->> 'ok')::boolean and (killer.entrar(:'nuevo', '5678', true) ->> 'ok')::boolean as ok \gset
\if :ok \else \quit 1 \endif
-- El móvil anterior queda desconectado.
select pg_temp.soy(2);
select pg_temp.falla(format('select killer.estado_jugador(%L)', :'j1'), 'No tienes acceso%');

-- Sin sesión no se puede nada.
reset role;
set role anon;
select pg_temp.falla('select killer.ver_invitacion(''x'')', 'permission denied%');
reset role;

-- Partidas enteras: siempre acaban, y nunca queda basura.
set role authenticated;
select pg_temp.soy(1);
select killer.borrar_partida(:'p');
select j as jugadores, count(*) as partidas,
  round(avg((s ->> 'minutos')::numeric)) as minutos, min((s ->> 'minutos')::numeric) as min, max((s ->> 'minutos')::numeric) as max,
  round(avg((s ->> 'primera_baja')::numeric)) as primera_baja, round(avg((s ->> 'gana_un_superviviente')::boolean::int), 2) as gana_vivo,
  bool_and((s ->> 'bajas')::int = j - 2) as acaba_en_dos
from (select j, killer.simular(j) as s from unnest(array[8, 10, 12]) j, generate_series(1, 20)) x group by j order by j;
reset role;
do $$ begin assert (select count(*) from killer_privado.partidas) = 0, 'Quedan partidas sin borrar'; end $$;
\echo TODO BIEN
