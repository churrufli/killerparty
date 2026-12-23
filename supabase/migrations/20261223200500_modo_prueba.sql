-- Modo prueba: usa las mismas funciones que una partida real. Solo se cambia el reloj.
set search_path = killer_privado;

create function solo_prueba(p partidas) returns void
language plpgsql set search_path = killer_privado, pg_temp as $$
begin
  if not p.es_prueba then raise exception 'Solo en partidas de prueba.'; end if;
end $$;

-- Partida de mentira ya repartida y empezada, con el reloj parado.
create function killer.crear_prueba(p_jugadores int default 10, p_modo text default 'normal') returns uuid
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare v uuid; n text;
begin
  if p_jugadores not between 4 and 16 then raise exception 'Entre 4 y 16 jugadores.'; end if;
  v := killer.crear_partida('Partida de prueba', p_modo, true);
  update partidas set velocidad = 0, material = array['papel', 'servilletas', 'cocina', 'aperitivos'] where id = v;
  foreach n in array (array['Ana', 'Bruno', 'Carla', 'Diego', 'Elena', 'Fran', 'Gema', 'Hugo', 'Irene', 'Javi',
    'Kira', 'Leo', 'Marta', 'Nico', 'Olga', 'Pablo'])[1:p_jugadores] loop
    perform killer.invitar(v, n);
  end loop;
  perform killer.repartir(v);
  perform killer.empezar(v);
  return v;
end $$;

create function killer.poner_velocidad(p_partida uuid, p_velocidad numeric) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director(p_partida);
begin
  perform solo_prueba(p);
  perform ajustar(p, p.fase, p.pausada, p_velocidad);
end $$;

create function killer.pasar_tiempo(p_partida uuid, p_segundos int) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director(p_partida);
begin
  perform solo_prueba(p);
  if p.fase not in ('tregua', 'caza') then raise exception 'La partida no está en marcha.'; end if;
  if p_segundos is null or p_segundos not between 0 and 36000 then raise exception 'Ese salto no vale.'; end if;
  update partidas set reloj_base = reloj_base + p_segundos where id = p.id;
  perform abrir(p.id);
end $$;

-- Adelanta el reloj hasta lo siguiente que vaya a pasar. Devuelve cuánto ha saltado.
create function killer.siguiente_suceso(p_partida uuid) returns int
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director(p_partida); v int;
begin
  perform solo_prueba(p);
  select min(t) into v from (
    select p.tregua_fin where p.fase = 'tregua'
    union all select mision_desde from objetivos where partida = p.id and estado = 'vigente' and mision is null
    union all select caduca from objetivos where partida = p.id and estado = 'vigente'
    union all select descanso_hasta from jugadores where partida = p.id and estado = 'vivo'
    union all select c.caduca from codigos c join jugadores j on j.id = c.jugador where j.partida = p.id
  ) x (t) where t > ahora(p);
  v := coalesce(v - ahora(p), 0);
  if v > 0 then perform killer.pasar_tiempo(p.id, v); end if;
  return v;
end $$;

-- Atajo: el objetivo cae, con todos los pasos reales. Devuelve la baja pendiente.
create function hacer_caer(p_objetivo uuid) returns uuid
language plpgsql set search_path = killer_privado, pg_temp as $$
declare o objetivos; v jsonb;
begin
  select * into o from objetivos where id = p_objetivo;
  v := killer.mostrar_codigo(o.presa);
  v := killer.reclamar(o.cazador, v ->> 'codigo', (select id from zonas where partida = o.partida and jugable limit 1));
  if not (v ->> 'ok')::boolean then raise exception '%', v ->> 'motivo'; end if;
  return (select id from bajas where objetivo = o.id and estado = 'pendiente');
end $$;

-- Una partida entera jugada sola. Se borra al terminar y devuelve el resumen.
-- p_minutos es lo que tarda de media una misión: es una suposición, no un dato.
create function killer.simular(p_jugadores int default 10, p_modo text default 'normal', p_minutos numeric default null)
returns jsonb language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare
  c_paso constant int := 30;
  v uuid := killer.crear_prueba(p_jugadores, p_modo);
  v_prob double precision; o record; p partidas; r jsonb;
begin
  p_minutos := coalesce(p_minutos, case p_modo when 'rapido' then 30 else 45 end);
  if p_minutos not between 5 and 240 then raise exception 'Entre 5 y 240 minutos.'; end if;
  v_prob := 1 - exp(-c_paso / (p_minutos * 60));
  perform killer.siguiente_suceso(v);
  loop
    select * into p from partidas where id = v;
    exit when p.fase = 'final' or ahora(p) > 6 * 3600;
    for o in select ob.id, ob.cazador, ob.presa from objetivos ob join jugadores j on j.id = ob.cazador
      where ob.partida = v and ob.estado = 'vigente' and ob.mision is not null
        and j.descanso_hasta <= ahora(p) and random() < v_prob order by random() loop
      -- Lo anterior de esta vuelta puede haber cerrado este objetivo o la partida.
      continue when not exists (select 1 from objetivos where id = o.id and estado = 'vigente' and mision is not null)
        or (select fase from partidas where id = v) = 'final'
        or (select descanso_hasta from jugadores where id = o.cazador) > ahora(p);
      -- Uno de cada cinco intentos lo ve venir la víctima. Es otra suposición.
      if random() < 0.2 and (select acusaciones from jugadores where id = o.presa) > 0 then
        perform killer.acusar(o.presa, o.cazador);
      else
        perform killer.resolver_baja(hacer_caer(o.id), true);
      end if;
    end loop;
    exit when (select fase from partidas where id = v) = 'final';
    perform killer.pasar_tiempo(v, c_paso);
  end loop;
  select jsonb_build_object(
    'minutos', round(ahora(p2) / 60.0, 1),
    'primera_baja', (select round(min(resuelta_en) / 60.0, 1) from bajas where partida = v and estado = 'confirmada'),
    'bajas', (select count(*) from bajas where partida = v and estado = 'confirmada'),
    'acusaciones', (select sum(3 - acusaciones) from jugadores where partida = v),
    'puntos_ganador', clasificacion(v) -> 0 -> 'puntos',
    'gana_un_superviviente', clasificacion(v) -> 0 ->> 'estado' = 'vivo')
  into r from partidas p2 where p2.id = v;
  delete from partidas where id = v;
  return r;
end $$;

-- Casos difíciles. Cada uno monta una partida, provoca la situación y compara.
create function killer.lista_casos() returns jsonb
language sql immutable security definer set search_path = killer_privado, pg_temp as $$
  select jsonb_agg(jsonb_build_object('clave', c[1], 'nombre', c[2], 'debe', c[3])) from (
    select array[clave, nombre, debe] as c from (values
      ('correcta', 'Eliminación correcta', 'Suma puntos, la víctima pasa a testigo y se hereda su objetivo'),
      ('codigo_ajeno', 'Número equivocado o de otra persona', 'No cuenta y nadie cae'),
      ('codigo_caducado', 'Número caducado', 'No cuenta y hay que sacar otro'),
      ('zona', 'Zona no jugable', 'No cuenta y resta 2 puntos'),
      ('tregua', 'Durante la tregua', 'La app no deja'),
      ('descanso', 'Durante el descanso', 'La app no deja hasta que acabe'),
      ('desacuerdo', 'La víctima lo niega', 'El director ve el desacuerdo y decide'),
      ('sin_respuesta', 'El director no responde', 'Nada es definitivo aunque pase el tiempo'),
      ('anulada', 'El director la anula', 'La víctima sigue y el cazador espera otra misión'),
      ('dos_a_la_vez', 'Dos eliminaciones a la vez', 'El círculo queda entero, sea cual sea el orden'),
      ('acusacion_acertada', 'Acusación acertada', 'El cazador pierde la misión y hay contraataque'),
      ('contraasesinato', 'Contraataque con éxito', 'Cae el cazador y hereda quien le cazaba a él'),
      ('acusacion_fallada', 'Acusación equivocada', 'Resta 1 punto y gasta una acusación'),
      ('sin_acusaciones', 'Sin acusaciones', 'La app no deja acusar más'),
      ('retirada', 'Alguien se va a casa', 'El círculo se cierra solo'),
      ('conexion', 'Se corta la conexión', 'Al volver con el QR y el PIN, todo sigue igual'),
      ('quedan_dos', 'Quedan dos', 'La partida acaba sola y los dos suman 3 puntos'),
      ('empate', 'Empate a puntos', 'Decide quien tenga más eliminaciones')
    ) x (clave, nombre, debe)) y
$$;

-- ¿Los que siguen en pie forman un único círculo completo?
create function circulo_entero(p_partida uuid) returns boolean
language sql stable set search_path = killer_privado, pg_temp as $$
  with recursive vivos as (select id from jugadores where partida = p_partida and estado in ('vivo', 'pendiente')),
  vuelta as (
    select (select id from vivos limit 1) as id, 0 as pasos
    union all
    select o.presa, v.pasos + 1 from vuelta v
      join objetivos o on o.cazador = v.id and o.estado = 'vigente' and o.origen <> 'contra'
    where v.pasos < (select count(*) from vivos))
  select count(distinct id) = (select count(*) from vivos)
    and (select id from vuelta order by pasos desc limit 1) = (select id from vivos limit 1)
    and max(pasos) = (select count(*) from vivos)
  from vuelta
$$;

create function killer.probar_caso(p_clave text) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare
  v uuid := killer.crear_prueba(8);
  -- a caza a b, b caza a c, c caza a d.
  a uuid; b uuid; c uuid; d uuid; ab uuid; bc uuid;
  v_si uuid; v_no uuid; r jsonb; t text; ok boolean := false; pasa text := ''; v_baja uuid; v_baja2 uuid;
begin
  select o1.cazador, o1.presa, o2.presa, o3.presa, o1.id, o2.id into a, b, c, d, ab, bc
  from objetivos o1 join objetivos o2 on o2.cazador = o1.presa join objetivos o3 on o3.cazador = o2.presa
  where o1.partida = v and o2.partida = v and o3.partida = v limit 1;
  select id into v_si from zonas where partida = v and jugable limit 1;
  select id into v_no from zonas where partida = v and not jugable limit 1;
  if p_clave <> 'tregua' then perform killer.siguiente_suceso(v); end if;

  case p_clave
  when 'correcta' then
    t := killer.estado_jugador(b) -> 'objetivos' -> 0 ->> 'mision';
    perform killer.resolver_baja(hacer_caer(ab), true);
    r := killer.estado_jugador(a);
    pasa := nombre(b) || ' es testigo y ' || nombre(a) || ' busca a ' || (r -> 'objetivos' -> 0 ->> 'presa');
    ok := (select estado from jugadores where id = b) = 'testigo' and (r -> 'yo' ->> 'puntos')::int >= 2
      and r -> 'objetivos' -> 0 ->> 'presa' = nombre(c) and r -> 'objetivos' -> 0 ->> 'mision' = t
      and killer.estado_jugador(b) -> 'herencia' ->> 'presa' = nombre(c) and circulo_entero(v);
  when 'codigo_ajeno' then
    r := killer.mostrar_codigo(c);
    r := killer.reclamar(a, r ->> 'codigo', v_si);
    pasa := r ->> 'motivo';
    ok := not (r ->> 'ok')::boolean and not exists (select 1 from bajas where partida = v);
  when 'codigo_caducado' then
    t := killer.mostrar_codigo(b) ->> 'codigo';
    perform killer.pasar_tiempo(v, 61);
    r := killer.reclamar(a, t, v_si);
    pasa := r ->> 'motivo';
    ok := not (r ->> 'ok')::boolean and pasa like '%caducado%';
  when 'zona' then
    r := killer.reclamar(a, killer.mostrar_codigo(b) ->> 'codigo', v_no);
    pasa := r ->> 'motivo';
    ok := (select sum(cantidad) from puntos where jugador = a) = -2 and (select estado from jugadores where id = b) = 'vivo';
  when 'tregua' then
    begin perform hacer_caer(ab); exception when raise_exception then pasa := sqlerrm; ok := pasa like '%tregua%'; end;
  when 'descanso' then
    perform killer.resolver_baja(hacer_caer(ab), true);
    begin
      perform hacer_caer((select id from objetivos where cazador = a and estado = 'vigente'));
    exception when raise_exception then pasa := sqlerrm; end;
    ok := pasa like '%Descansa%';
    perform killer.pasar_tiempo(v, 180);
    ok := ok and hacer_caer((select id from objetivos where cazador = a and estado = 'vigente')) is not null;
  when 'desacuerdo' then
    v_baja := hacer_caer(ab);
    perform killer.responder_baja(b, false);
    r := killer.estado_director(v) -> 'bajas_pendientes' -> 0;
    pasa := 'El director ve que ' || (r ->> 'victima') || ' no está de acuerdo';
    ok := r ->> 'de_acuerdo' = 'false' and (select estado from jugadores where id = b) = 'pendiente';
  when 'sin_respuesta' then
    v_baja := hacer_caer(ab);
    perform killer.pasar_tiempo(v, 1200);
    pasa := nombre(b) || ' sigue pendiente después de 20 minutos y los demás no se enteran';
    ok := (select estado from jugadores where id = b) = 'pendiente'
      and not exists (select 1 from noticias where partida = v and jugador is null and texto like '%está fuera%')
      and not exists (select 1 from jsonb_array_elements(killer.estado_jugador(d) -> 'jugadores') x where x ->> 'estado' <> 'vivo');
  when 'anulada' then
    perform killer.resolver_baja(hacer_caer(ab), false);
    ok := (select estado from jugadores where id = b) = 'vivo'
      and (select mision is null from objetivos where id = ab) and circulo_entero(v)
      and not exists (select 1 from puntos where jugador = a);
    perform killer.pasar_tiempo(v, 180);
    ok := ok and (select mision is not null from objetivos where id = ab);
    pasa := nombre(b) || ' sigue en juego y ' || nombre(a) || ' recibe otra misión a los 3 minutos';
  when 'dos_a_la_vez' then
    -- b elimina a c y, sin que dé tiempo a confirmarlo, a elimina a b.
    v_baja := hacer_caer(bc); v_baja2 := hacer_caer(ab);
    if random() < 0.5 then
      perform killer.resolver_baja(v_baja, true); perform killer.resolver_baja(v_baja2, true);
    else
      perform killer.resolver_baja(v_baja2, true); perform killer.resolver_baja(v_baja, true);
    end if;
    r := killer.estado_jugador(a);
    pasa := 'Caen los dos y ' || nombre(a) || ' busca a ' || (r -> 'objetivos' -> 0 ->> 'presa');
    ok := r -> 'objetivos' -> 0 ->> 'presa' = nombre(d) and circulo_entero(v)
      and (select sum(cantidad) from puntos where jugador = b) >= 2;
  when 'acusacion_acertada' then
    r := killer.acusar(b, a);
    pasa := nombre(a) || ' se queda sin misión y ' || nombre(b) || ' puede contraatacar';
    ok := (r ->> 'ok')::boolean and (select mision is null and mision_desde = 900 from objetivos where id = ab)
      and jsonb_array_length(killer.estado_jugador(b) -> 'objetivos') = 2;
    perform killer.pasar_tiempo(v, 600);
    ok := ok and jsonb_array_length(killer.estado_jugador(b) -> 'objetivos') = 1
      and (select mision is not null from objetivos where id = ab);
  when 'contraasesinato' then
    perform killer.acusar(b, a);
    perform killer.resolver_baja(hacer_caer((select id from objetivos where cazador = b and origen = 'contra')), true);
    pasa := nombre(a) || ' está fuera y ' || nombre(b) || ' tiene otro cazador';
    ok := (select estado from jugadores where id = a) = 'testigo' and circulo_entero(v)
      and killer.estado_jugador(a) -> 'herencia' = 'null'::jsonb
      and exists (select 1 from objetivos where presa = b and estado = 'vigente' and origen = 'herencia');
  when 'acusacion_fallada' then
    r := killer.acusar(b, d);
    pasa := r ->> 'motivo';
    ok := not (r ->> 'ok')::boolean and (select acusaciones from jugadores where id = b) = 2
      and (select sum(cantidad) from puntos where jugador = b) = -1;
  when 'sin_acusaciones' then
    perform killer.acusar(b, d); perform killer.acusar(b, d); perform killer.acusar(b, d);
    begin perform killer.acusar(b, a); exception when raise_exception then pasa := sqlerrm; ok := pasa like '%no te quedan%'; end;
  when 'retirada' then
    perform killer.retirarse(b);
    r := killer.estado_jugador(a);
    pasa := nombre(b) || ' se va y ' || nombre(a) || ' busca a ' || (r -> 'objetivos' -> 0 ->> 'presa');
    ok := r -> 'objetivos' -> 0 ->> 'presa' = nombre(c) and circulo_entero(v);
  when 'conexion' then
    t := killer.crear_acceso(a);
    perform killer.entrar(t, '1234', true);
    r := killer.estado_jugador(a);
    ok := not (killer.entrar(t, '9999', true) ->> 'ok')::boolean and (killer.entrar(t, '1234', true) ->> 'ok')::boolean
      and killer.estado_jugador(a) = r;
    pasa := nombre(a) || ' vuelve a entrar y encuentra lo mismo';
  when 'quedan_dos' then
    while (select fase from partidas where id = v) <> 'final' loop
      perform killer.resolver_baja(hacer_caer((select o.id from objetivos o where o.partida = v and o.estado = 'vigente'
        and o.origen <> 'contra' order by random() limit 1)), true);
      if (select fase from partidas where id = v) <> 'final' then perform killer.pasar_tiempo(v, 180); end if;
    end loop;
    pasa := 'La partida acaba con ' || (select count(*) from jugadores where partida = v and estado = 'vivo') || ' en pie';
    ok := (select count(*) from jugadores where partida = v and estado = 'vivo') = 2
      and (select count(*) from puntos x join jugadores j on j.id = x.jugador where j.partida = v and x.cantidad = 3
        and x.motivo like 'Llegar%' and j.estado = 'vivo') = 2;
  when 'empate' then
    perform killer.resolver_baja(hacer_caer(ab), true);
    perform killer.cerrar_partida(v);
    perform killer.ajustar_puntos(d, (select sum(cantidad)::int from puntos where jugador = a) - 3, 'Forzar el empate');
    r := clasificacion(v);
    pasa := 'Gana ' || (r -> 0 ->> 'nombre') || ', empatando a ' || (r -> 0 ->> 'puntos') || ' puntos con ' || (r -> 1 ->> 'nombre');
    ok := (r -> 0 ->> 'id')::uuid = a and r -> 0 -> 'puntos' = r -> 1 -> 'puntos' and (r -> 1 ->> 'puesto')::int = 2;
  else raise exception 'No existe ese caso.';
  end case;

  delete from partidas where id = v;
  return jsonb_build_object('ok', coalesce(ok, false), 'pasa', pasa);
end $$;
reset search_path;
