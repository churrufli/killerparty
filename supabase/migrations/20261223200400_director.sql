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
