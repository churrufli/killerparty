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
