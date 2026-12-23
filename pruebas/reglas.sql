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
