-- Piezas internas de las reglas. Ninguna se puede llamar desde la app.
set search_path = killer_privado;

-- Tiempos en segundos según el modo.
create function tiempo(modo text, clave text) returns int
language sql immutable set search_path = killer_privado, pg_temp as $$
  select case clave
    when 'tregua'   then case modo when 'rapido' then 300 else 600 end
    when 'descanso' then case modo when 'rapido' then 120 else 180 end
    when 'cambio'   then case modo when 'rapido' then 120 else 180 end
    when 'acusado'  then case modo when 'rapido' then 180 else 300 end
    when 'contra'   then case modo when 'rapido' then 420 else 600 end
    when 'codigo'   then 60
  end
$$;

create function ahora(p partidas) returns int
language sql volatile set search_path = killer_privado, pg_temp as $$
  select floor(p.reloj_base + case when p.reloj_desde is null then 0
    else extract(epoch from clock_timestamp() - p.reloj_desde) * p.velocidad end)::int
$$;

-- Cambia fase, pausa o velocidad sin perder ni un segundo de reloj.
create function ajustar(p partidas, p_fase text, p_pausada boolean, p_velocidad numeric)
returns partidas language plpgsql set search_path = killer_privado, pg_temp as $$
declare base double precision;
begin
  base := p.reloj_base + case when p.reloj_desde is null then 0
    else extract(epoch from clock_timestamp() - p.reloj_desde) * p.velocidad end;
  update partidas set reloj_base = base, fase = p_fase, pausada = p_pausada, velocidad = p_velocidad,
    reloj_desde = case when p_fase in ('tregua', 'caza') and not p_pausada and p_velocidad > 0
      then clock_timestamp() end
  where id = p.id returning * into p;
  return p;
end $$;

create function contar(p partidas, p_texto text, p_jugador uuid default null) returns void
language sql set search_path = killer_privado, pg_temp as $$
  insert into noticias (partida, jugador, texto, en) values (p.id, p_jugador, p_texto, ahora(p))
$$;

create function anotar(p partidas, p_texto text) returns void
language sql set search_path = killer_privado, pg_temp as $$
  insert into registro (partida, texto, en) values (p.id, p_texto, ahora(p))
$$;

create function sumar(p partidas, p_jugador uuid, p_cantidad int, p_motivo text) returns void
language sql set search_path = killer_privado, pg_temp as $$
  insert into puntos (jugador, cantidad, motivo, en) values (p_jugador, p_cantidad, p_motivo, ahora(p))
$$;

create function nombre(p_jugador uuid) returns text
language sql stable set search_path = killer_privado, pg_temp as $$
  select nombre from jugadores where id = p_jugador
$$;

-- Misión al azar que se pueda hacer en esta fiesta y no haya salido.
-- Si se agotan, se repiten las usadas, nunca las retiradas.
create function elegir_mision(p partidas) returns int
language plpgsql set search_path = killer_privado, pg_temp as $$
declare v int;
begin
  select c.id into v from catalogo c
    left join catalogo_partida cp on cp.partida = p.id and cp.mision = c.id
  where c.tipo = 'mision' and not coalesce(cp.quitada, false)
    and (c.material is null or c.material = any (p.material))
    and (p.modo = 'normal' or c.puntos <= 3)
  order by coalesce(cp.usada, false), random() limit 1;
  if v is null then raise exception 'No queda ninguna misión disponible. Activa alguna.'; end if;
  insert into catalogo_partida (partida, mision, usada) values (p.id, v, true)
  on conflict (partida, mision) do update set usada = true;
  return v;
end $$;

-- Pone al día lo que depende del reloj. Se llama al empezar cualquier acción,
-- así que no hace falta ningún proceso en segundo plano.
create function poner_al_dia(p partidas) returns partidas
language plpgsql set search_path = killer_privado, pg_temp as $$
declare v_ahora int := ahora(p); o record;
begin
  if p.fase = 'tregua' and v_ahora >= p.tregua_fin then
    p := ajustar(p, 'caza', p.pausada, p.velocidad);
    perform contar(p, 'Se acabó la tregua. Empieza la caza.');
  end if;
  if p.fase in ('tregua', 'caza') then
    for o in update objetivos set estado = 'cerrado'
      where partida = p.id and estado = 'vigente' and caduca <= v_ahora
        -- Si ya hay una baja pedida con esta misión, espera a que se resuelva.
        and not exists (select 1 from bajas b where b.objetivo = objetivos.id and b.estado = 'pendiente')
      returning cazador, presa loop
      perform contar(p, 'Se acabó el tiempo de tu misión contra ' || nombre(o.presa) || '.', o.cazador);
    end loop;
    for o in select id, cazador from objetivos
      where partida = p.id and estado = 'vigente' and mision is null and mision_desde <= v_ahora loop
      update objetivos set mision = elegir_mision(p) where id = o.id;
      perform contar(p, 'Ha llegado tu nueva misión.', o.cazador);
    end loop;
  end if;
  return p;
end $$;

-- Bloquea la partida: las acciones de una misma partida van siempre de una en una.
create function abrir(p_partida uuid) returns partidas
language plpgsql set search_path = killer_privado, pg_temp as $$
declare p partidas;
begin
  select * into p from partidas where id = p_partida for update;
  return poner_al_dia(p);
end $$;

-- Un jugador solo actúa por sí mismo. El director puede actuar por
-- cualquiera, pero solo en partidas de prueba.
create function como_jugador(p_jugador uuid) returns partidas
language plpgsql set search_path = killer_privado, pg_temp as $$
declare v uuid;
begin
  select j.partida into v from jugadores j join partidas p on p.id = j.partida
  where j.id = p_jugador
    and (j.usuario = auth.uid() or (p.es_prueba and p.director = auth.uid()));
  if v is null then raise exception 'No tienes acceso a este jugador.' using errcode = '42501'; end if;
  return abrir(v);
end $$;

create function como_director(p_partida uuid) returns partidas
language plpgsql set search_path = killer_privado, pg_temp as $$
begin
  if not exists (select 1 from partidas where id = p_partida and director = auth.uid()) then
    raise exception 'No diriges esta partida.' using errcode = '42501';
  end if;
  return abrir(p_partida);
end $$;

-- Comprueba que se puede jugar ahora mismo y devuelve al jugador.
create function en_juego(p partidas, p_jugador uuid) returns jugadores
language plpgsql set search_path = killer_privado, pg_temp as $$
declare j jugadores;
begin
  if p.pausada then raise exception 'La partida está en pausa.'; end if;
  if p.fase = 'tregua' then raise exception 'Todavía hay tregua.'; end if;
  if p.fase <> 'caza' then raise exception 'Ahora no se puede.'; end if;
  select * into j from jugadores where id = p_jugador;
  if j.estado = 'pendiente' then raise exception 'Espera a que el director confirme.'; end if;
  if j.estado <> 'vivo' then raise exception 'Ya estás fuera.'; end if;
  return j;
end $$;

-- Saca a un jugador del círculo: quien le cazaba hereda a su presa y su misión.
-- Hereda el cazador del círculo, no quien hizo la baja. Por eso da igual en qué
-- orden confirme el director dos bajas seguidas.
create function cerrar_circulo(p partidas, p_jugador uuid) returns void
language plpgsql set search_path = killer_privado, pg_temp as $$
declare suyo objetivos; tras objetivos;
begin
  update objetivos set estado = 'cerrado'
  where partida = p.id and estado = 'vigente' and origen = 'contra' and p_jugador in (cazador, presa);
  update objetivos set estado = 'cumplido'
  where presa = p_jugador and estado = 'vigente' returning * into tras;
  update objetivos set estado = 'heredado'
  where cazador = p_jugador and estado = 'vigente' returning * into suyo;
  delete from codigos where jugador = p_jugador;
  if tras.cazador <> suyo.presa then
    insert into objetivos (partida, cazador, presa, origen, mision, mision_desde)
    values (p.id, tras.cazador, suyo.presa, 'herencia', suyo.mision, suyo.mision_desde);
    perform contar(p, 'Tu nuevo objetivo es ' || nombre(suyo.presa) || '.', tras.cazador);
  end if;
end $$;

create function terminar(p partidas) returns partidas
language plpgsql set search_path = killer_privado, pg_temp as $$
begin
  update jugadores set estado = 'vivo' where partida = p.id and estado = 'pendiente';
  update bajas set estado = 'anulada', resuelta_en = ahora(p) where partida = p.id and estado = 'pendiente';
  perform sumar(p, id, 3, 'Llegar en pie al final') from jugadores where partida = p.id and estado = 'vivo';
  delete from codigos where jugador in (select id from jugadores where partida = p.id);
  p := ajustar(p, 'final', false, p.velocidad);
  perform contar(p, 'Fin de la partida.');
  return p;
end $$;

-- Acaba cuando quedan dos y no hay ninguna baja por resolver.
create function comprobar_final(p partidas) returns partidas
language plpgsql set search_path = killer_privado, pg_temp as $$
begin
  if p.fase in ('tregua', 'caza')
    and not exists (select 1 from bajas where partida = p.id and estado = 'pendiente')
    and (select count(*) from jugadores where partida = p.id and estado = 'vivo') <= 2
  then return terminar(p); end if;
  return p;
end $$;

create function sacar(p partidas, p_jugador uuid) returns partidas
language plpgsql set search_path = killer_privado, pg_temp as $$
begin
  if p.fase = 'final' then raise exception 'La partida ha terminado.'; end if;
  if (select estado from jugadores where id = p_jugador) = 'retirado' then return p; end if;
  if p.fase in ('tregua', 'caza') then
    update bajas set estado = 'anulada', resuelta_en = ahora(p)
    where victima = p_jugador and estado = 'pendiente';
    perform cerrar_circulo(p, p_jugador);
    perform contar(p, nombre(p_jugador) || ' se retira de la partida.');
  elsif p.fase = 'repartida' then
    raise exception 'Vuelve a repartir después de quitar a alguien.';
  end if;
  update jugadores set estado = 'retirado' where id = p_jugador;
  return comprobar_final(p);
end $$;

create function clasificacion(p_partida uuid) returns jsonb
language sql stable set search_path = killer_privado, pg_temp as $$
  select coalesce(jsonb_agg(to_jsonb(x) order by x.puesto, x.nombre), '[]') from (
    select t.id, t.nombre, t.alias, t.estado, t.puntos, t.bajas, t.encargos,
      rank() over (order by t.puntos desc, t.bajas desc, t.encargos desc) as puesto
    from (select j.id, j.nombre, j.alias, j.estado,
        (select coalesce(sum(cantidad), 0) from puntos where jugador = j.id) as puntos,
        (select count(*) from bajas where asesino = j.id and estado = 'confirmada') as bajas,
        (select count(*) from encargos where jugador = j.id and hecho_en is not null) as encargos
      from jugadores j where j.partida = p_partida and j.estado <> 'retirado') t
  ) x
$$;
reset search_path;
