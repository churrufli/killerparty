-- Killer Party: lo que falta por instalar, después de los datos y el catálogo.
-- Reúne las demás migraciones. Pegar entero en el SQL Editor y ejecutar una sola vez.
begin;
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

-- Lo que puede hacer un jugador desde su móvil.
-- Un «no» esperable (código o PIN equivocados) se devuelve con ok = false, para
-- que el intento fallido quede guardado. Lo demás es un error con su explicación.
set search_path = killer_privado;

create function killer.ver_invitacion(p_qr text) returns jsonb
language sql stable security definer set search_path = killer_privado, pg_temp as $$
  select jsonb_build_object('partida', p.nombre, 'nombre', j.nombre, 'tiene_pin', a.huella_pin is not null)
  from accesos a join jugadores j on j.id = a.jugador join partidas p on p.id = j.partida
  where a.huella_qr = sha256(convert_to(p_qr, 'UTF8'))
$$;

create function killer.entrar(p_qr text, p_pin text, p_acepto boolean) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare a accesos;
begin
  if auth.uid() is null then raise exception 'Falta la sesión.' using errcode = '42501'; end if;
  if p_pin is null or p_pin !~ '^[0-9]{4}$' then raise exception 'El PIN tiene cuatro cifras.'; end if;
  if p_acepto is not true then raise exception 'Antes de entrar hay que aceptar las normas.'; end if;
  select * into a from accesos where huella_qr = sha256(convert_to(p_qr, 'UTF8')) for update;
  if not found then return jsonb_build_object('ok', false, 'motivo', 'Este QR ya no vale. Pide otro al director.'); end if;
  -- Esto es seguridad, no juego: usa la hora real.
  if a.bloqueado_hasta > now() then
    return jsonb_build_object('ok', false, 'motivo', 'Demasiados intentos. Espera cinco minutos o avisa al director.');
  end if;
  if a.huella_pin is null then
    update accesos set huella_pin = extensions.crypt(p_pin, extensions.gen_salt('bf')) where jugador = a.jugador;
  elsif a.huella_pin <> extensions.crypt(p_pin, a.huella_pin) then
    update accesos set
      fallos = case when a.fallos >= 4 then 0 else a.fallos + 1 end,
      bloqueado_hasta = case when a.fallos >= 4 then now() + interval '5 minutes' end
    where jugador = a.jugador;
    return jsonb_build_object('ok', false, 'motivo', 'Ese no es tu PIN.');
  end if;
  update accesos set fallos = 0, bloqueado_hasta = null where jugador = a.jugador;
  -- Vincular este móvil desconecta el anterior.
  update jugadores set usuario = auth.uid(), acepto_contrato = coalesce(acepto_contrato, now()) where id = a.jugador;
  return jsonb_build_object('ok', true, 'jugador', a.jugador);
end $$;

create function killer.mostrar_codigo(p_jugador uuid) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_jugador(p_jugador); v text; v_caduca int;
begin
  perform en_juego(p, p_jugador);
  delete from codigos where jugador = p_jugador
    or (caduca <= ahora(p) and jugador in (select id from jugadores where partida = p.id));
  loop
    v := lpad(floor(random() * 10000)::int::text, 4, '0');
    exit when not exists (select 1 from codigos c join jugadores j on j.id = c.jugador
      where j.partida = p.id and c.codigo = v);
  end loop;
  v_caduca := ahora(p) + tiempo(p.modo, 'codigo');
  insert into codigos (jugador, codigo, caduca) values (p_jugador, v, v_caduca);
  return jsonb_build_object('codigo', v, 'caduca', v_caduca);
end $$;

create function killer.reclamar(p_jugador uuid, p_codigo text, p_zona uuid) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare
  p partidas := como_jugador(p_jugador);
  j jugadores := en_juego(p, p_jugador);
  o objetivos; z zonas; v_caduca int; v_victima text;
begin
  if j.descanso_hasta > ahora(p) then raise exception 'Acabas de eliminar a alguien. Descansa un momento.'; end if;
  select * into z from zonas where id = p_zona and partida = p.id;
  if not found then raise exception 'Elige en qué zona ha sido.'; end if;

  select ob.* into o from codigos c join objetivos ob on ob.presa = c.jugador
  where ob.cazador = p_jugador and ob.estado = 'vigente' and c.codigo = p_codigo
  -- Si la misma persona es tu objetivo por dos caminos, cuenta el del círculo.
  order by (ob.mision is null), (ob.origen = 'contra') limit 1;
  if not found then
    -- Cinco números equivocados anulan el código, para que no se pueda adivinar.
    update codigos set fallos = fallos + 1
    where jugador in (select presa from objetivos where cazador = p_jugador and estado = 'vigente');
    delete from codigos where fallos >= 5;
    return jsonb_build_object('ok', false, 'motivo', 'Ese número no es el de tu objetivo.');
  end if;
  select caduca into v_caduca from codigos where jugador = o.presa;
  if v_caduca <= ahora(p) then
    return jsonb_build_object('ok', false, 'motivo', 'Ese número ha caducado. Que saque otro.');
  end if;
  if o.mision is null then raise exception 'Todavía no tienes misión.'; end if;
  if (select estado from jugadores where id = o.presa) <> 'vivo' then raise exception 'Tu objetivo ya está fuera.'; end if;

  v_victima := nombre(o.presa);
  delete from codigos where jugador = o.presa;
  if not z.jugable then
    perform sumar(p, p_jugador, -2, 'Eliminar en una zona no jugable');
    perform anotar(p, j.nombre || ' intentó eliminar a ' || v_victima || ' en ' || z.nombre || '.');
    return jsonb_build_object('ok', false, 'motivo', z.nombre || ' es zona no jugable. No cuenta y pierdes 2 puntos.');
  end if;
  insert into bajas (partida, objetivo, asesino, victima, mision, zona, pedida_en)
  values (p.id, o.id, p_jugador, o.presa, o.mision, z.id, ahora(p));
  update jugadores set estado = 'pendiente' where id = o.presa;
  perform anotar(p, j.nombre || ' dice que ha eliminado a ' || v_victima || ' en ' || z.nombre || '.');
  return jsonb_build_object('ok', true, 'victima', v_victima);
end $$;

-- La víctima dice si está de acuerdo. El director decide igualmente.
create function killer.responder_baja(p_jugador uuid, p_de_acuerdo boolean) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_jugador(p_jugador);
begin
  update bajas set de_acuerdo = p_de_acuerdo where victima = p_jugador and estado = 'pendiente';
  if not found then raise exception 'No hay nada que responder.'; end if;
  perform anotar(p, nombre(p_jugador) || case when p_de_acuerdo then ' reconoce la eliminación.' else ' no está de acuerdo.' end);
end $$;

-- «¡Te veo venir!»
create function killer.acusar(p_jugador uuid, p_sospechoso uuid) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare
  p partidas := como_jugador(p_jugador);
  j jugadores := en_juego(p, p_jugador);
  o objetivos; v_circulo boolean;
begin
  if j.acusaciones = 0 then raise exception 'Ya no te quedan acusaciones.'; end if;
  if p_sospechoso = p_jugador or not exists (select 1 from jugadores
    where id = p_sospechoso and partida = p.id and estado in ('vivo', 'pendiente')) then
    raise exception 'Elige a alguien que siga en juego.';
  end if;
  if (select estado from jugadores where id = p_sospechoso) = 'pendiente' then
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

create function killer.cambiar_mision(p_jugador uuid) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_jugador(p_jugador);
begin
  if p.fase not in ('tregua', 'caza') or p.pausada then raise exception 'Ahora no se puede.'; end if;
  if (select estado from jugadores where id = p_jugador) <> 'vivo' then raise exception 'Ya estás fuera.'; end if;
  if exists (select 1 from bajas where asesino = p_jugador and estado = 'pendiente') then
    raise exception 'Espera a que el director confirme.';
  end if;
  update objetivos set mision = null, mision_desde = ahora(p) + tiempo(p.modo, 'cambio')
  where cazador = p_jugador and estado = 'vigente' and origen <> 'contra' and mision is not null;
  if not found then raise exception 'Tu nueva misión ya está en camino.'; end if;
end $$;

create function killer.cumplir_encargo(p_jugador uuid, p_encargo uuid, p_con uuid) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_jugador(p_jugador); v_texto text;
begin
  if p.fase not in ('tregua', 'caza') or p.pausada then raise exception 'Ahora no se puede.'; end if;
  if (select estado from jugadores where id = p_jugador) <> 'vivo' then raise exception 'Ya estás fuera.'; end if;
  if p_con = p_jugador or not exists (select 1 from jugadores where id = p_con and partida = p.id) then
    raise exception 'Di con quién lo has conseguido.';
  end if;
  update encargos e set hecho_en = ahora(p), con = p_con from catalogo c
  where e.id = p_encargo and e.jugador = p_jugador and e.hecho_en is null and c.id = e.mision
  returning c.texto into v_texto;
  if not found then raise exception 'Ese encargo ya está hecho.'; end if;
  perform sumar(p, p_jugador, 1, 'Encargo cumplido');
  perform anotar(p, nombre(p_jugador) || ' cumple un encargo con ' || nombre(p_con) || ': ' || v_texto || '.');
end $$;

create function killer.retirarse(p_jugador uuid) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_jugador(p_jugador);
begin
  perform sacar(p, p_jugador);
end $$;

-- Todo lo que un jugador puede ver, y nada más.
create function killer.estado_jugador(p_jugador uuid) returns jsonb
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
    -- Una baja sin confirmar es secreta: para los demás, esa persona sigue en pie.
    'jugadores', (select jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre,
        'estado', case estado when 'pendiente' then 'vivo' else estado end) order by nombre)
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
    'noticias', (select coalesce(jsonb_agg(to_jsonb(n) order by n.id desc), '[]') from (
      select id, texto, en, jugador is not null as solo_para_mi from noticias
      where partida = p.id and (jugador is null or jugador = j.id) order by id desc limit 30) n),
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

-- Mis partidas, para volver a entrar sin escanear de nuevo.
create function killer.mis_jugadores() returns jsonb
language sql stable security definer set search_path = killer_privado, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('jugador', j.id, 'nombre', j.nombre, 'partida', p.nombre)
    order by p.creada desc), '[]')
  from jugadores j join partidas p on p.id = j.partida where j.usuario = auth.uid()
$$;
reset search_path;

-- Lo que puede hacer el director de juego.
set search_path = killer_privado;

create function killer.crear_partida(p_nombre text, p_modo text default 'normal', p_prueba boolean default false)
returns uuid language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare v uuid;
begin
  if not exists (select 1 from directores where usuario = auth.uid()) then
    raise exception 'Tu cuenta no puede crear partidas.' using errcode = '42501';
  end if;
  insert into partidas (director, nombre, modo, es_prueba) values (auth.uid(), p_nombre, p_modo, p_prueba)
  returning id into v;
  insert into zonas (partida, nombre, jugable) values
    (v, 'Salón', true), (v, 'Pasillo', true), (v, 'Terraza', true),
    (v, 'Baño', false), (v, 'Cocina', false), (v, 'Escaleras', false), (v, 'Habitaciones', false);
  return v;
end $$;

create function killer.mis_partidas() returns jsonb
language sql stable security definer set search_path = killer_privado, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'fase', fase, 'modo', modo,
    'es_prueba', es_prueba, 'creada', creada) order by creada desc), '[]')
  from partidas where director = auth.uid()
$$;

create function killer.borrar_partida(p_partida uuid) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
begin
  perform como_director(p_partida);
  delete from partidas where id = p_partida;
end $$;

create function killer.configurar(p_partida uuid, p_modo text, p_material text[]) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director(p_partida);
begin
  if p.fase <> 'registro' then raise exception 'La partida ya está repartida.'; end if;
  update partidas set modo = p_modo, material = p_material where id = p.id;
end $$;

create function killer.poner_zona(p_partida uuid, p_nombre text, p_jugable boolean) returns uuid
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare v uuid;
begin
  perform como_director(p_partida);
  update zonas set jugable = p_jugable where partida = p_partida and lower(nombre) = lower(p_nombre) returning id into v;
  if v is null then
    insert into zonas (partida, nombre, jugable) values (p_partida, p_nombre, p_jugable) returning id into v;
  end if;
  return v;
end $$;

create function killer.quitar_zona(p_zona uuid) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
begin
  perform como_director((select partida from zonas where id = p_zona));
  delete from zonas where id = p_zona;
end $$;

create function killer.ver_misiones(p_partida uuid) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
begin
  perform como_director(p_partida);
  return (select jsonb_agg(jsonb_build_object('id', c.id, 'texto', c.texto, 'excusa', c.excusa, 'puntos', c.puntos,
      'material', c.material, 'quitada', coalesce(cp.quitada, false), 'usada', coalesce(cp.usada, false)) order by c.id)
    from catalogo c left join catalogo_partida cp on cp.mision = c.id and cp.partida = p_partida
    where c.tipo = 'mision');
end $$;

create function killer.quitar_mision(p_partida uuid, p_mision int, p_quitada boolean) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
begin
  perform como_director(p_partida);
  insert into catalogo_partida (partida, mision, quitada) values (p_partida, p_mision, p_quitada)
  on conflict (partida, mision) do update set quitada = p_quitada;
end $$;

create function killer.invitar(p_partida uuid, p_nombre text) returns uuid
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director(p_partida); v uuid;
begin
  if p.fase <> 'registro' then raise exception 'La partida ya está repartida.'; end if;
  if (select count(*) from jugadores where partida = p.id) >= 30 then raise exception 'Caben 30 personas como mucho.'; end if;
  insert into jugadores (partida, nombre) values (p.id, trim(p_nombre)) returning id into v;
  return v;
exception when unique_violation then raise exception 'Ya hay alguien con ese nombre.';
end $$;

create function killer.quitar_invitado(p_jugador uuid) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director((select partida from jugadores where id = p_jugador));
begin
  if p.fase <> 'registro' then raise exception 'La partida ya está repartida.'; end if;
  delete from jugadores where id = p_jugador;
end $$;

-- Devuelve el secreto del QR una sola vez. Aquí solo queda su huella.
-- Repetirlo anula el QR anterior, borra el PIN y desconecta el móvil.
create function killer.crear_acceso(p_jugador uuid) returns text
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare v text;
begin
  perform como_director((select partida from jugadores where id = p_jugador));
  v := encode(extensions.gen_random_bytes(16), 'hex');
  insert into accesos (jugador, huella_qr) values (p_jugador, sha256(convert_to(v, 'UTF8')))
  on conflict (jugador) do update set huella_qr = excluded.huella_qr, huella_pin = null, fallos = 0, bloqueado_hasta = null;
  update jugadores set usuario = null where id = p_jugador;
  return v;
end $$;

-- Reparte el círculo, los alias, las misiones y los encargos. Se puede repetir
-- hasta que empiece la partida.
create function killer.repartir(p_partida uuid) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director(p_partida); v uuid[]; v_alias text[]; n int; i int;
begin
  if p.fase not in ('registro', 'repartida') then raise exception 'La partida ya ha empezado.'; end if;
  if not p.es_prueba and exists (select 1 from jugadores where partida = p.id and estado = 'vivo' and usuario is null) then
    raise exception 'Falta gente por entrar. Espera o quítala de la lista.';
  end if;
  select array_agg(id order by random()) into v from jugadores where partida = p.id and estado = 'vivo';
  n := coalesce(cardinality(v), 0);
  if n < 4 then raise exception 'Hacen falta al menos cuatro personas.'; end if;
  select array_agg(a order by random()) into v_alias from unnest(array[
    'Faro', 'Ceniza', 'Brújula', 'Paraguas', 'Mercurio', 'Alfil', 'Cuervo', 'Lacre', 'Eclipse', 'Bisagra',
    'Topacio', 'Niebla', 'Dedal', 'Zorro', 'Ancla', 'Pólvora', 'Marfil', 'Reloj', 'Cometa', 'Hiedra',
    'Grafito', 'Búho', 'Candado', 'Delta', 'Terciopelo', 'Ópalo', 'Ficha', 'Tinta', 'Garza', 'Nudo']) a;

  delete from objetivos where partida = p.id;
  delete from encargos where jugador = any (v);
  update catalogo_partida set usada = false where partida = p.id;
  for i in 1..n loop
    update jugadores set alias = v_alias[i] where id = v[i];
    insert into objetivos (partida, cazador, presa, origen, mision)
    values (p.id, v[i], v[i % n + 1], 'reparto', elegir_mision(p));
    insert into encargos (jugador, mision)
    select v[i], id from catalogo where tipo = 'encargo' and (material is null or material = any (p.material))
    order by random() limit 2;
  end loop;
  perform ajustar(p, 'repartida', false, p.velocidad);
end $$;

-- Vuelve al registro para añadir o quitar gente.
create function killer.deshacer_reparto(p_partida uuid) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director(p_partida);
begin
  if p.fase <> 'repartida' then raise exception 'Ahora no se puede.'; end if;
  delete from objetivos where partida = p.id;
  delete from encargos where jugador in (select id from jugadores where partida = p.id);
  perform ajustar(p, 'registro', false, p.velocidad);
end $$;

create function killer.empezar(p_partida uuid) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director(p_partida);
begin
  if p.fase <> 'repartida' then raise exception 'Antes hay que repartir.'; end if;
  if not exists (select 1 from zonas where partida = p.id and jugable) then raise exception 'Hace falta una zona jugable.'; end if;
  update partidas set tregua_fin = tiempo(modo, 'tregua') where id = p.id;
  p := ajustar(p, 'tregua', false, p.velocidad);
  perform contar(p, 'Empieza la partida. Hay tregua: leed vuestra misión y no eliminéis a nadie todavía.');
end $$;

create function killer.pausar(p_partida uuid, p_pausada boolean) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director(p_partida);
begin
  if p.fase not in ('tregua', 'caza') or p.pausada = p_pausada then raise exception 'Ahora no se puede.'; end if;
  p := ajustar(p, p.fase, p_pausada, p.velocidad);
  perform contar(p, case when p_pausada then 'Partida en pausa.' else 'Se reanuda la partida.' end);
end $$;

create function killer.resolver_baja(p_baja uuid, p_confirmar boolean) returns void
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
    perform contar(p, nombre(b.victima) || ' está fuera.');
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

create function killer.sacar_jugador(p_jugador uuid) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director((select partida from jugadores where id = p_jugador));
begin
  perform sacar(p, p_jugador);
end $$;

create function killer.ajustar_puntos(p_jugador uuid, p_cantidad int, p_motivo text) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director((select partida from jugadores where id = p_jugador));
begin
  if p_cantidad not between -10 and 10 or p_cantidad = 0 then raise exception 'Entre 1 y 10 puntos cada vez.'; end if;
  perform sumar(p, p_jugador, p_cantidad, p_motivo);
  perform anotar(p, 'El director da ' || p_cantidad || ' puntos a ' || nombre(p_jugador) || ': ' || p_motivo || '.');
end $$;

create function killer.publicar(p_partida uuid, p_texto text) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
begin
  perform contar(como_director(p_partida), trim(p_texto));
end $$;

create function killer.cerrar_partida(p_partida uuid) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director(p_partida);
begin
  if p.fase not in ('tregua', 'caza') then raise exception 'La partida no está en marcha.'; end if;
  perform terminar(p);
end $$;

create function killer.estado_director(p_partida uuid) returns jsonb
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
    'noticias', (select coalesce(jsonb_agg(to_jsonb(n) order by n.id desc), '[]') from (
      select id, texto, en from noticias where partida = p.id and jugador is null order by id desc limit 30) n),
    'registro', (select coalesce(jsonb_agg(to_jsonb(r) order by r.id desc), '[]') from (
      select id, texto, en from registro where partida = p.id order by id desc limit 50) r),
    -- Quince minutos sin bajas: conviene animar la noche.
    'ritmo_lento', p.fase = 'caza' and ahora(p) - greatest(p.tregua_fin,
      (select max(resuelta_en) from bajas where partida = p.id and estado = 'confirmada')) > 900,
    'clasificacion', clasificacion(p.id)
  );
end $$;
reset search_path;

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

-- La app solo puede llamar a las funciones de killer, y siempre con sesión.
revoke all on schema killer from public;
grant usage on schema killer to authenticated;
revoke execute on all functions in schema killer_privado from public;
revoke execute on all functions in schema killer from public;
grant execute on all functions in schema killer to authenticated;

commit;
select 'Instalado' as resultado, count(*) as funciones from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname like 'killer%';
