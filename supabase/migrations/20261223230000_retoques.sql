-- Los demás se enteran de una baja cinco minutos después, para que el momento no
-- delate a quien la ha hecho. Y cada noticia dice de qué tipo es, para que suene distinto.
begin;
set search_path = killer_privado;

alter table noticias add column tipo text not null default 'sistema' check (tipo in ('sistema', 'tablon', 'baja'));

create or replace function tiempo(modo text, clave text) returns int
language sql immutable set search_path = killer_privado, pg_temp as $$
  select case clave
    when 'tregua'   then case modo when 'rapido' then 300 else 600 end
    when 'descanso' then case modo when 'rapido' then 120 else 180 end
    when 'cambio'   then case modo when 'rapido' then 120 else 180 end
    when 'acusado'  then case modo when 'rapido' then 180 else 300 end
    when 'contra'   then case modo when 'rapido' then 420 else 600 end
    when 'codigo'   then 60
    when 'aviso'    then 300
  end
$$;

drop function contar(partidas, text, uuid);
create function contar(p partidas, p_texto text, p_jugador uuid default null, p_tipo text default 'sistema', p_espera int default 0)
returns void language sql set search_path = killer_privado, pg_temp as $$
  insert into noticias (partida, jugador, texto, en, tipo) values (p.id, p_jugador, p_texto, ahora(p) + p_espera, p_tipo)
$$;

-- ¿Hay que callarle a quien mira que esta persona ya está fuera? Lo saben desde el
-- principio ella, quien la ha eliminado y quien la buscaba.
create function baja_callada(p partidas, p_victima uuid, p_mira uuid) returns boolean
language sql volatile set search_path = killer_privado, pg_temp as $$
  select p.fase <> 'final' and p_mira <> p_victima and exists (select 1 from bajas
    where victima = p_victima and estado = 'confirmada' and asesino <> p_mira
      and resuelta_en + tiempo(p.modo, 'aviso') > ahora(p))
    and not exists (select 1 from objetivos where presa = p_victima and cazador = p_mira and estado = 'cumplido')
$$;

create or replace function terminar(p partidas) returns partidas
language plpgsql set search_path = killer_privado, pg_temp as $$
begin
  update jugadores set estado = 'vivo' where partida = p.id and estado = 'pendiente';
  update bajas set estado = 'anulada', resuelta_en = ahora(p) where partida = p.id and estado = 'pendiente';
  perform sumar(p, id, 3, 'Llegar en pie al final') from jugadores where partida = p.id and estado = 'vivo';
  delete from codigos where jugador in (select id from jugadores where partida = p.id);
  p := ajustar(p, 'final', false, p.velocidad);
  -- Al acabar ya no hay nada que callar.
  update noticias set en = ahora(p) where partida = p.id and en > ahora(p);
  perform contar(p, 'Fin de la partida.');
  return p;
end $$;

create or replace function killer.acusar(p_jugador uuid, p_sospechoso uuid) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare
  p partidas := como_jugador(p_jugador);
  j jugadores := en_juego(p, p_jugador);
  o objetivos; v_circulo boolean;
begin
  if j.acusaciones = 0 then raise exception 'Ya no te quedan acusaciones.'; end if;
  if p_sospechoso = p_jugador or not exists (select 1 from jugadores
    where id = p_sospechoso and partida = p.id and (estado in ('vivo', 'pendiente') or baja_callada(p, id, p_jugador))) then
    raise exception 'Elige a alguien que siga en juego.';
  end if;
  if (select estado from jugadores where id = p_sospechoso) <> 'vivo' then
    raise exception 'Ahora mismo no se puede. Prueba en un momento.';
  end if;
  update jugadores set acusaciones = acusaciones - 1 where id = p_jugador;

  if not exists (select 1 from objetivos
    where cazador = p_sospechoso and presa = p_jugador and estado = 'vigente') then
    perform sumar(p, p_jugador, -1, 'Acusación equivocada');
    perform anotar(p, j.nombre || ' acusa a ' || nombre(p_sospechoso) || ' y falla.');
    return jsonb_build_object('ok', false, 'motivo', nombre(p_sospechoso) || ' no te está buscando. Pierdes 1 punto.');
  end if;

  update objetivos set estado = 'cerrado'
  where cazador = p_sospechoso and presa = p_jugador and estado = 'vigente' and origen = 'contra';
  update objetivos set mision = null, mision_desde = greatest(mision_desde, ahora(p) + tiempo(p.modo, 'acusado'))
  where cazador = p_sospechoso and presa = p_jugador and estado = 'vigente';
  v_circulo := found;
  -- Contraasesinato: solo contra quien te caza en el círculo, y una misión cada vez.
  if v_circulo and not exists (select 1 from objetivos
    where cazador = p_jugador and presa = p_sospechoso and estado = 'vigente') then
    insert into objetivos (partida, cazador, presa, origen, mision, caduca)
    values (p.id, p_jugador, p_sospechoso, 'contra', elegir_mision(p), ahora(p) + tiempo(p.modo, 'contra'));
  end if;
  perform contar(p, j.nombre || ' te ha visto venir. Has perdido esa misión.', p_sospechoso);
  perform anotar(p, j.nombre || ' acusa a ' || nombre(p_sospechoso) || ' y acierta.');
  return jsonb_build_object('ok', true);
end $$;

create or replace function killer.estado_jugador(p_jugador uuid) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_jugador(p_jugador); j jugadores; v_final boolean := p.fase = 'final';
begin
  select * into j from jugadores where id = p_jugador;
  return jsonb_build_object(
    'partida', jsonb_build_object('nombre', p.nombre, 'modo', p.modo, 'fase', p.fase, 'pausada', p.pausada,
      'es_prueba', p.es_prueba, 'ahora', ahora(p), 'tregua_fin', p.tregua_fin,
      'velocidad', case when p.reloj_desde is null then 0 else p.velocidad end),
    'yo', jsonb_build_object('id', j.id, 'nombre', j.nombre, 'alias', j.alias, 'estado', j.estado,
      'acusaciones', j.acusaciones, 'descanso_hasta', j.descanso_hasta,
      'puntos', (select coalesce(sum(cantidad), 0) from puntos where jugador = j.id)),
    -- Una baja sin confirmar o recién confirmada es secreta: para los demás, esa persona sigue en pie.
    'jugadores', (select jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre,
        'estado', case when estado = 'pendiente' or baja_callada(p, id, j.id) then 'vivo' else estado end) order by nombre)
      from jugadores where partida = p.id),
    'zonas', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'jugable', jugable)
      order by not jugable, nombre), '[]') from zonas where partida = p.id),
    'objetivos', case when j.estado in ('vivo', 'pendiente') and p.fase in ('tregua', 'caza') then
      (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'presa', nombre(o.presa), 'origen', o.origen,
          'mision', c.texto, 'excusa', c.excusa, 'puntos', c.puntos,
          'mision_desde', o.mision_desde, 'caduca', o.caduca) order by o.origen = 'contra'), '[]')
       from objetivos o left join catalogo c on c.id = o.mision
       where o.cazador = j.id and o.estado = 'vigente') else '[]' end,
    'encargos', case when j.estado in ('vivo', 'pendiente') and p.fase <> 'repartida' then
      (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'texto', c.texto, 'hecho', e.hecho_en is not null)
        order by e.mision), '[]') from encargos e join catalogo c on c.id = e.mision where e.jugador = j.id)
      else '[]' end,
    'codigo', (select jsonb_build_object('codigo', codigo, 'caduca', caduca) from codigos
      where jugador = j.id and caduca > ahora(p)),
    'baja_pendiente', (select jsonb_build_object('soy_victima', victima = j.id, 'de_acuerdo', de_acuerdo,
        'mision', case when victima = j.id then c.texto end)
      from bajas b join catalogo c on c.id = b.mision
      where b.estado = 'pendiente' and j.id in (victima, asesino) order by victima = j.id desc limit 1),
    -- Lo que la víctima enseña a quien la ha eliminado. En un contraasesinato no
    -- hay nada que enseñar: hereda otra persona.
    'herencia', case when j.estado = 'testigo' then
      (select jsonb_build_object('presa', nombre(suyo.presa), 'mision', c.texto, 'puntos', c.puntos)
       from bajas b
         join objetivos por on por.id = b.objetivo and por.origen <> 'contra'
         join objetivos suyo on suyo.cazador = j.id and suyo.estado = 'heredado' and suyo.presa <> b.asesino
         left join catalogo c on c.id = suyo.mision
       where b.victima = j.id and b.estado = 'confirmada') end,
    'noticias', (select coalesce(jsonb_agg(to_jsonb(n) order by n.en desc, n.id desc), '[]') from (
      select id, texto, en, tipo, jugador is not null as solo_para_mi from noticias
      where partida = p.id and (jugador is null or jugador = j.id) and en <= ahora(p) order by en desc, id desc limit 30) n),
    'puntos', (select coalesce(jsonb_agg(jsonb_build_object('cantidad', cantidad, 'motivo', motivo, 'en', en) order by id), '[]')
      from puntos where jugador = j.id),
    'clasificacion', case when v_final then clasificacion(p.id) end,
    'historia', case when v_final then (select coalesce(jsonb_agg(jsonb_build_object(
        'asesino', nombre(b.asesino), 'victima', nombre(b.victima), 'mision', c.texto,
        'zona', z.nombre, 'en', b.pedida_en) order by b.pedida_en), '[]')
      from bajas b join catalogo c on c.id = b.mision left join zonas z on z.id = b.zona
      where b.partida = p.id and b.estado = 'confirmada') end
  );
end $$;

create or replace function killer.resolver_baja(p_baja uuid, p_confirmar boolean) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director((select partida from bajas where id = p_baja)); b bajas; v_puntos int;
begin
  update bajas set estado = case when p_confirmar then 'confirmada' else 'anulada' end, resuelta_en = ahora(p)
  where id = p_baja and estado = 'pendiente' returning * into b;
  if not found then raise exception 'Esa eliminación ya está resuelta.'; end if;
  if p_confirmar then
    select puntos into v_puntos from catalogo where id = b.mision;
    update jugadores set estado = 'testigo' where id = b.victima;
    update jugadores set descanso_hasta = ahora(p) + tiempo(p.modo, 'descanso') where id = b.asesino;
    perform sumar(p, b.asesino, v_puntos, 'Eliminar a ' || nombre(b.victima));
    perform contar(p, nombre(b.victima) || ' está fuera.', null, 'baja', tiempo(p.modo, 'aviso'));
    perform cerrar_circulo(p, b.victima);
  else
    update jugadores set estado = 'vivo' where id = b.victima;
    -- La víctima ya conoce la misión, así que no sirve: llega otra.
    update objetivos set mision = null, mision_desde = ahora(p) + tiempo(p.modo, 'cambio')
    where id = b.objetivo and estado = 'vigente' and origen <> 'contra';
    update objetivos set estado = 'cerrado' where id = b.objetivo and estado = 'vigente' and origen = 'contra';
    perform contar(p, 'El director ha anulado la eliminación. Sigues en juego.', b.victima);
    perform contar(p, 'El director ha anulado tu eliminación de ' || nombre(b.victima) || '.', b.asesino);
  end if;
  perform anotar(p, 'El director ' || case when p_confirmar then 'confirma' else 'anula' end || ' la eliminación de '
    || nombre(b.victima) || ' por ' || nombre(b.asesino) || '.');
  perform comprobar_final(p);
end $$;

create or replace function killer.publicar(p_partida uuid, p_texto text) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
begin
  perform contar(como_director(p_partida), trim(p_texto), null, 'tablon');
end $$;

create or replace function killer.estado_director(p_partida uuid) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director(p_partida);
begin
  return jsonb_build_object(
    'partida', jsonb_build_object('id', p.id, 'nombre', p.nombre, 'modo', p.modo, 'fase', p.fase, 'pausada', p.pausada,
      'es_prueba', p.es_prueba, 'ahora', ahora(p), 'tregua_fin', p.tregua_fin, 'material', to_jsonb(p.material),
      'velocidad', case when p.reloj_desde is null then 0 else p.velocidad end),
    'jugadores', (select coalesce(jsonb_agg(jsonb_build_object('id', j.id, 'nombre', j.nombre, 'alias', j.alias,
        'estado', j.estado, 'dentro', j.usuario is not null, 'acusaciones', j.acusaciones,
        'puntos', (select coalesce(sum(cantidad), 0) from puntos where jugador = j.id),
        'objetivos', (select coalesce(jsonb_agg(jsonb_build_object('presa', nombre(o.presa), 'mision', c.texto,
            'origen', o.origen, 'mision_desde', o.mision_desde) order by o.origen = 'contra'), '[]')
          from objetivos o left join catalogo c on c.id = o.mision where o.cazador = j.id and o.estado = 'vigente')
      ) order by j.nombre), '[]') from jugadores j where j.partida = p.id),
    'bajas_pendientes', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'asesino', nombre(b.asesino),
        'victima', nombre(b.victima), 'mision', c.texto, 'puntos', c.puntos, 'zona', z.nombre,
        'de_acuerdo', b.de_acuerdo, 'pedida_en', b.pedida_en) order by b.pedida_en), '[]')
      from bajas b join catalogo c on c.id = b.mision left join zonas z on z.id = b.zona
      where b.partida = p.id and b.estado = 'pendiente'),
    'zonas', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'jugable', jugable)
      order by not jugable, nombre), '[]') from zonas where partida = p.id),
    'noticias', (select coalesce(jsonb_agg(to_jsonb(n) order by n.en desc, n.id desc), '[]') from (
      select id, texto, en, tipo from noticias where partida = p.id and jugador is null order by en desc, id desc limit 30) n),
    'registro', (select coalesce(jsonb_agg(to_jsonb(r) order by r.id desc), '[]') from (
      select id, texto, en from registro where partida = p.id order by id desc limit 50) r),
    -- Quince minutos sin bajas: conviene animar la noche.
    'ritmo_lento', p.fase = 'caza' and ahora(p) - greatest(p.tregua_fin,
      (select max(resuelta_en) from bajas where partida = p.id and estado = 'confirmada')) > 900,
    'clasificacion', clasificacion(p.id)
  );
end $$;

create or replace function killer.siguiente_suceso(p_partida uuid) returns int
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
    union all select en from noticias where partida = p.id
  ) x (t) where t > ahora(p);
  v := coalesce(v - ahora(p), 0);
  if v > 0 then perform killer.pasar_tiempo(p.id, v); end if;
  return v;
end $$;

create or replace function killer.lista_casos() returns jsonb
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
      ('aviso_tarde', 'Los demás se enteran de una baja', 'Lo ven a los 5 minutos, y antes solo los implicados'),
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

create or replace function killer.probar_caso(p_clave text) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare
  v uuid := killer.crear_prueba(8);
  -- a caza a b, b caza a c, c caza a d.
  a uuid; b uuid; c uuid; d uuid; ab uuid; bc uuid;
  v_si uuid; v_no uuid; r jsonb; t text; ok boolean := false; pasa text := ''; v_baja uuid; v_baja2 uuid; v_estados text[];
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
  when 'aviso_tarde' then
    perform killer.resolver_baja(hacer_caer(ab), true);
    select array_agg(x ->> 'estado' order by m.n) into v_estados
    from unnest(array[a, b, d]) with ordinality m (id, n), jsonb_array_elements(killer.estado_jugador(m.id) -> 'jugadores') x
    where (x ->> 'id')::uuid = b;
    ok := v_estados = array['testigo', 'testigo', 'vivo']
      and not exists (select 1 from jsonb_array_elements(killer.estado_jugador(d) -> 'noticias') x where x ->> 'tipo' = 'baja');
    begin perform killer.acusar(d, b); ok := false; exception when raise_exception then ok := ok and sqlerrm like 'Ahora mismo%'; end;
    perform killer.pasar_tiempo(v, 300);
    r := killer.estado_jugador(d);
    ok := ok and exists (select 1 from jsonb_array_elements(r -> 'noticias') x where x ->> 'tipo' = 'baja')
      and exists (select 1 from jsonb_array_elements(r -> 'jugadores') x where (x ->> 'id')::uuid = b and x ->> 'estado' = 'testigo');
    pasa := nombre(d) || ' no sabe que ' || nombre(b) || ' está fuera hasta 5 minutos después';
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
revoke execute on all functions in schema killer_privado from public;
revoke execute on all functions in schema killer from public;
grant execute on all functions in schema killer to authenticated;
commit;
select 'Actualizado' as resultado, count(*) as funciones from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname like 'killer%';
