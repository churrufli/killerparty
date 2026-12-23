-- Lo que completa el juego: roles, alianzas, pistas, pruebas con QR, tareas de
-- los testigos y avisos urgentes del director.
begin;
set search_path = killer_privado;

alter table partidas
  add column con_roles boolean not null default true,
  add column con_alianzas boolean not null default true,
  -- Avisos urgentes: hasta qué segundo del reloj de la partida duran.
  add column amnistia_hasta int not null default 0,
  add column dobles_hasta int not null default 0,
  add column sin_esperas_hasta int not null default 0;

create table roles (
  clave text primary key,
  nombre text not null,
  habilidad text not null
);
insert into roles values
  ('diplomatico', 'Diplomático', 'Propón a alguien una tregua de 10 minutos entre los dos. Tiene que aceptarla.'),
  ('criptografo', 'Criptógrafo', 'Cuando hayas superado una prueba, consigue otra pista.'),
  ('falsificador', 'Falsificador', 'Borra la misión de quien te busca. Se enterará y recibirá otra más tarde.'),
  ('confidente', 'Confidente', 'Descubre el rol de otra persona.'),
  ('archivista', 'Archivista', 'Lee una pista que ha recibido otra persona, sin saber quién.'),
  ('saboteador', 'Saboteador', 'Cierra una prueba durante 5 minutos.'),
  ('anonimo', 'Anónimo', 'Publica una nota sin firmar, si el director la aprueba.'),
  ('agente_doble', 'Agente doble', 'Quédate tú con todo lo de tu alianza. Tu aliado lo sabrá al momento.');

alter table jugadores
  add column rol text references roles (clave),
  add column rol_usado boolean not null default false,
  add column salvoconducto boolean not null default false;

create table treguas (
  id uuid primary key default gen_random_uuid(),
  partida uuid not null references partidas (id) on delete cascade,
  de uuid not null references jugadores (id) on delete cascade,
  con uuid not null references jugadores (id) on delete cascade,
  estado text not null default 'propuesta' check (estado in ('propuesta', 'aceptada', 'rechazada')),
  hasta int not null
);
create index on treguas (partida, estado);

-- pendiente: aún no se han encontrado. rota: uno de los dos ha caído antes de aprovecharla.
create table alianzas (
  id uuid primary key default gen_random_uuid(),
  partida uuid not null references partidas (id) on delete cascade,
  estado text not null default 'pendiente'
    check (estado in ('pendiente', 'sellada', 'propuesta', 'votando', 'resuelta', 'rota')),
  ventaja text check (ventaja in ('sobre', 'salvoconducto', 'exclusiva')),
  para uuid references jugadores (id) on delete cascade,
  propuesta_de uuid references jugadores (id) on delete cascade
);
create index on alianzas (partida, estado);
create table alianza_partes (
  jugador uuid primary key references jugadores (id) on delete cascade,
  alianza uuid not null references alianzas (id) on delete cascade,
  empieza boolean not null,
  frase text not null,
  codigo text not null,
  fallos int not null default 0,
  bloqueado_hasta int not null default 0,
  comparte boolean
);
create index on alianza_partes (alianza);

create table pistas (
  id bigint generated always as identity primary key,
  jugador uuid not null references jugadores (id) on delete cascade,
  tipo text not null check (tipo in ('asesino', 'objetivo', 'aliado', 'rol', 'archivo')),
  sobre uuid references jugadores (id) on delete cascade,
  texto text not null,
  en int not null
);
create index on pistas (jugador);

create table pruebas (
  clave text primary key,
  orden int not null,
  nombre text not null,
  instrucciones text not null
);
insert into pruebas values
  ('telegrama', 1, 'El telegrama mutilado', 'Ordena las palabras para recuperar el mensaje.'),
  ('coartada', 2, 'La coartada imposible', 'Lee los tres testimonios. Solo uno no puede ser verdad.'),
  ('maleta', 3, 'La maleta del agente', 'Tienes 20 segundos para memorizar ocho objetos.'),
  ('censura', 4, 'La edición censurada', 'La noticia esconde un mensaje. El censor solo respetó el principio de cada línea.'),
  ('rumor', 5, 'El rumor controlado', 'Consigue que dos personas digan esta palabra. No puedes decirla tú ni pedir que la digan.'),
  ('observacion', 6, 'El ojo del agente', 'Mira bien a tu alrededor y responde.');

create table pruebas_variantes (
  prueba text not null references pruebas (clave),
  variante int not null,
  contenido jsonb not null,
  respuestas text[] not null,
  primary key (prueba, variante)
);
insert into pruebas_variantes values
  ('telegrama', 1, '{"palabras": ["maleta", "el", "medianoche", "trae", "a", "pingüino", "la", "roja"]}',
    array['el pingüino trae la maleta roja a medianoche', 'a medianoche el pingüino trae la maleta roja', 'el pingüino trae a medianoche la maleta roja', 'a medianoche trae el pingüino la maleta roja', 'a medianoche trae la maleta roja el pingüino', 'trae el pingüino la maleta roja a medianoche', 'el pingüino a medianoche trae la maleta roja']),
  ('telegrama', 2, '{"palabras": ["camarero", "nunca", "nadie", "que", "parpadea", "del", "sospecha"]}',
    array['nadie sospecha del camarero que nunca parpadea', 'del camarero que nunca parpadea nadie sospecha', 'del camarero que nunca parpadea sospecha nadie']),
  ('telegrama', 3, '{"palabras": ["secretos", "guarda", "porque", "paraguas", "lloverán", "el", "mañana"]}',
    array['guarda el paraguas porque mañana lloverán secretos', 'guarda el paraguas porque lloverán secretos mañana', 'mañana guarda el paraguas porque lloverán secretos', 'guarda mañana el paraguas porque lloverán secretos', 'guarda el paraguas mañana porque lloverán secretos', 'guarda el paraguas porque lloverán mañana secretos', 'porque mañana lloverán secretos guarda el paraguas']),
  ('coartada', 1, '{"texto": "A las diez se fue la luz en toda la casa durante media hora. Justo entonces desapareció el collar.", "testigos": [["Marta", "Estaba en la cocina, con una vela."], ["Julio", "Veía una película en la tele del salón."], ["Rosa", "Subía la escalera a tientas."]], "opciones": ["Marta", "Julio", "Rosa"]}', array['Julio']),
  ('coartada', 2, '{"texto": "Dejó de nevar a las nueve y el reloj desapareció a las diez. En la nieve del jardín no hay ni una huella.", "testigos": [["Clara", "A las diez leía junto a la ventana."], ["Tomás", "Me había dormido en el sofá."], ["Andrés", "A las diez paseaba por el jardín."]], "opciones": ["Clara", "Tomás", "Andrés"]}', array['Andrés']),
  ('coartada', 3, '{"texto": "Nadie recuerda qué día desapareció el cuadro. Cada uno cuenta dónde estaba, y uno se lo inventa.", "testigos": [["Pablo", "El 31 de abril estaba de viaje."], ["Elena", "El 30 de abril estuve en mi cumpleaños."], ["Nuria", "El 31 de mayo me quedé en casa."]], "opciones": ["Pablo", "Elena", "Nuria"]}', array['Pablo']),
  ('maleta', 1, '{"objetos": ["pasaporte", "linterna", "guantes", "mapa", "brújula", "llave", "paraguas", "reloj"], "opciones": ["mapa", "reloj", "lupa", "guantes", "llave", "pasaporte", "paraguas", "brújula"]}', array['lupa']),
  ('maleta', 2, '{"objetos": ["cuaderno", "gafas", "cuerda", "billete", "espejo", "bufanda", "radio", "peine"], "opciones": ["radio", "espejo", "cuaderno", "peine", "bufanda", "cinturón", "gafas", "cuerda"]}', array['cinturón']),
  ('maleta', 3, '{"objetos": ["sombrero", "sobre", "vela", "imán", "dado", "pluma", "silbato", "botón"], "opciones": ["dado", "vela", "botón", "sombrero", "silbato", "imán", "sobre", "tijeras"]}', array['tijeras']),
  ('censura', 1, '{"lineas": ["La ciudad amaneció sin pan.", "Llave en mano, un vecino esperó dos horas.", "Está previsto que llueva el jueves.", "En el mercado suben los tomates.", "El alcalde promete más bancos.", "Piano de segunda mano, se vende barato."]}', array['la llave está en el piano']),
  ('censura', 2, '{"lineas": ["Nadie ganó el sorteo del domingo.", "Vio la luz el nuevo puente.", "Salir a pasear alarga la vida.", "Al cine se podrá ir por la mañana.", "Mago busca ayudante que no desaparezca."]}', array['nadie vio salir al mago']),
  ('censura', 3, '{"lineas": ["Mañana cierran la calle Mayor.", "Todos los relojes van cinco minutos tarde.", "Vendrán lluvias desde el norte.", "Con suerte, habrá tren el lunes.", "Sombrero perdido en el parque. Se gratificará."]}', array['mañana todos vendrán con sombrero']),
  ('rumor', 1, '{"palabra": "paraguas"}', '{}'),
  ('rumor', 2, '{"palabra": "croqueta"}', '{}'),
  ('rumor', 3, '{"palabra": "semáforo"}', '{}');

-- El código del QR se guarda tal cual: abre un acertijo, no la cuenta de nadie,
-- y así el director puede volver a imprimir los carteles.
create table estaciones (
  id uuid primary key default gen_random_uuid(),
  partida uuid not null references partidas (id) on delete cascade,
  prueba text not null references pruebas (clave),
  codigo text not null unique default encode(extensions.gen_random_bytes(8), 'hex'),
  activa boolean not null default true,
  cerrada_hasta int not null default 0,
  pregunta text check (length(pregunta) between 1 and 200),
  respuesta text check (length(respuesta) between 1 and 60),
  unique (partida, prueba)
);

create table respuestas (
  jugador uuid not null references jugadores (id) on delete cascade,
  estacion uuid not null references estaciones (id) on delete cascade,
  variante int not null,
  mirada boolean not null default false,
  espera_hasta int not null default 0,
  resuelta_en int,
  primary key (jugador, estacion)
);

create table tareas_catalogo (
  id int primary key,
  texto text not null,
  -- texto: se escribe y el director decide si se publica. quien: basta con decir con quién.
  pide text not null check (pide in ('texto', 'quien'))
);
insert into tareas_catalogo values
  (1, 'Consigue una frase absurda de alguien que siga en juego y publícala con su permiso', 'texto'),
  (2, 'Reúne a tres personas e inventad el titular de la noche', 'texto'),
  (3, 'Pregunta a alguien quién cree que va a ganar y publica su apuesta sin decir quién es', 'texto'),
  (4, 'Escribe el parte meteorológico de la fiesta', 'texto'),
  (5, 'Inventa un anuncio por palabras para algo que haya en la sala', 'texto'),
  (6, 'Haz reír a alguien sin decir ni una palabra', 'quien'),
  (7, 'Consigue que alguien presente a otra persona como si fuera famosa', 'quien'),
  (8, 'Consigue que alguien cante contigo un trozo de una canción', 'quien'),
  (9, 'Consigue que alguien te cuente su peor excusa para llegar tarde', 'quien'),
  (10, 'Inventa con alguien un saludo sin tocaros', 'quien'),
  (11, 'Consigue que alguien haga de guía turístico de la sala', 'quien'),
  (12, 'Pide a alguien un favor rarísimo, para que los demás sospechen', 'quien');
create table tareas (
  id uuid primary key default gen_random_uuid(),
  jugador uuid not null references jugadores (id) on delete cascade,
  tarea int not null references tareas_catalogo (id),
  estado text not null default 'pendiente' check (estado in ('pendiente', 'enviada', 'hecha')),
  unique (jugador, tarea)
);

-- Lo que espera el visto bueno del director.
create table solicitudes (
  id uuid primary key default gen_random_uuid(),
  partida uuid not null references partidas (id) on delete cascade,
  jugador uuid not null references jugadores (id) on delete cascade,
  tipo text not null check (tipo in ('anonima', 'tarea', 'rumor')),
  -- La tarea o la estación a la que se refiere.
  origen uuid,
  texto text not null check (length(texto) between 1 and 200),
  estado text not null default 'pendiente' check (estado in ('pendiente', 'aprobada', 'rechazada')),
  en int not null
);
create index on solicitudes (partida, estado);

do $$
declare t text;
begin
  foreach t in array array['roles', 'treguas', 'alianzas', 'alianza_partes', 'pistas', 'pruebas', 'pruebas_variantes',
    'estaciones', 'respuestas', 'tareas_catalogo', 'tareas', 'solicitudes'] loop
    execute format('alter table killer_privado.%I enable row level security', t);
  end loop;
end $$;

-- Piezas internas ------------------------------------------------------------

-- Para comparar respuestas sin que importen tildes, mayúsculas ni signos.
create function limpia(p_texto text) returns text
language sql immutable set search_path = killer_privado, pg_temp as $$
  select trim(regexp_replace(translate(lower(p_texto), 'áéíóúüÁÉÍÓÚÜÑ', 'aeiouuaeiouuñ'), '[^a-z0-9ñ]+', ' ', 'g'))
$$;

-- Para que «3» y «tres» valgan lo mismo.
create function en_cifras(p_texto text) returns text
language sql immutable set search_path = killer_privado, pg_temp as $$
  select coalesce(array_position(array['uno', 'dos', 'tres', 'cuatro', 'cinco', 'seis', 'siete', 'ocho', 'nueve', 'diez', 'once', 'doce'],
    limpia(p_texto))::text, limpia(p_texto))
$$;

create function en_marcha(p partidas, p_jugador uuid, p_estado text default 'vivo') returns jugadores
language plpgsql set search_path = killer_privado, pg_temp as $$
declare j jugadores;
begin
  if p.pausada then raise exception 'La partida está en pausa.'; end if;
  if p.fase not in ('tregua', 'caza') then raise exception 'La partida no está en marcha.'; end if;
  select * into j from jugadores where id = p_jugador;
  if j.estado = 'pendiente' then raise exception 'Espera a que el director confirme.'; end if;
  if j.estado <> p_estado then
    raise exception '%', case p_estado when 'vivo' then 'Ya estás fuera.' else 'Eso es solo para los testigos.' end;
  end if;
  return j;
end $$;

-- Nombres en una frase: «Ana, Bruno o Carla».
create function o_lista(p_nombres text[]) returns text
language sql immutable set search_path = killer_privado, pg_temp as $$
  select case when cardinality(p_nombres) < 2 then p_nombres[1]
    else array_to_string(p_nombres[1:cardinality(p_nombres) - 1], ', ') || ' o ' || p_nombres[cardinality(p_nombres)] end
$$;

-- Da una pista sobre cómo está la partida en este momento. Por eso lleva hora: puede quedar vieja.
-- Con p_fina, la de quién te busca tiene solo dos nombres.
create function dar_pista(p partidas, p_jugador uuid, p_tipo text default null, p_fina boolean default false) returns void
language plpgsql set search_path = killer_privado, pg_temp as $$
declare v_tipo text; v_sobre uuid; v_texto text; v_cazador uuid; v_presa uuid; v_aliado uuid; v_nombres text[];
begin
  select cazador into v_cazador from objetivos where presa = p_jugador and estado = 'vigente' and origen <> 'contra';
  select presa into v_presa from objetivos where cazador = p_jugador and estado = 'vigente' and origen <> 'contra';
  select otra.jugador into v_aliado from alianza_partes mia
    join alianzas a on a.id = mia.alianza and a.estado = 'pendiente'
    join alianza_partes otra on otra.alianza = a.id and otra.jugador <> mia.jugador
  where mia.jugador = p_jugador;
  select t, s into v_tipo, v_sobre from (values
      ('asesino', v_cazador, false),
      ('objetivo', case when p.con_roles then v_presa end, exists (select 1 from pistas where jugador = p_jugador and tipo = 'objetivo' and sobre = v_presa)),
      ('aliado', v_aliado, exists (select 1 from pistas where jugador = p_jugador and tipo = 'aliado' and sobre = v_aliado))
    ) x (t, s, repetida)
  where s is not null and not repetida and t = coalesce(p_tipo, t) order by random() limit 1;
  if v_tipo is null then return; end if;

  if v_tipo = 'objetivo' then
    select nombre(v_sobre) || ' es ' || lower(r.nombre) || '. ' || r.habilidad into v_texto
    from jugadores j join roles r on r.clave = j.rol where j.id = v_sobre;
  else
    select array_agg(n order by n) into v_nombres from (
      select nombre(v_sobre) as n
      union all
      (select j.nombre from jugadores j where j.partida = p.id and j.id not in (p_jugador, v_sobre)
        and (j.estado in ('vivo', 'pendiente') or baja_callada(p, j.id, p_jugador))
        order by random()
        -- Siempre queda fuera al menos un nombre, si hay gente para eso.
        limit least(case when p_fina then 1 when v_tipo = 'aliado' then 2 else 3 end, greatest(1,
          (select count(*) from jugadores where partida = p.id and estado in ('vivo', 'pendiente')) - 3)))) x;
    v_texto := case v_tipo when 'asesino' then 'Quien te busca es ' else 'Tu aliado es ' end || o_lista(v_nombres) || '.';
  end if;
  if v_texto is null then return; end if;
  insert into pistas (jugador, tipo, sobre, texto, en) values (p_jugador, v_tipo, v_sobre, v_texto, ahora(p));
  perform contar(p, 'Tienes una pista nueva. Mira en «Agente».', p_jugador);
end $$;

-- Cuatro tareas neutrales para quien cae: dos de escribir y dos de hacer.
create function dar_tareas(p_jugador uuid) returns void
language sql set search_path = killer_privado, pg_temp as $$
  insert into tareas (jugador, tarea)
  select p_jugador, id from (select id, row_number() over (partition by pide order by random()) as n from tareas_catalogo) x where n <= 2
$$;

create function superar_prueba(p partidas, p_jugador uuid, p_estacion uuid) returns void
language plpgsql set search_path = killer_privado, pg_temp as $$
declare v_nombre text;
begin
  update respuestas set resuelta_en = ahora(p) where jugador = p_jugador and estacion = p_estacion and resuelta_en is null;
  if not found then return; end if;
  select pr.nombre into v_nombre from estaciones e join pruebas pr on pr.clave = e.prueba where e.id = p_estacion;
  -- Dan puntos las cuatro primeras. Las demás, solo pista.
  if (select count(*) from respuestas where jugador = p_jugador and resuelta_en is not null) <= 4 then
    perform sumar(p, p_jugador, case when p.dobles_hasta > ahora(p) then 2 else 1 end, 'Prueba: ' || v_nombre);
  end if;
  perform dar_pista(p, p_jugador);
  perform anotar(p, nombre(p_jugador) || ' supera la prueba «' || v_nombre || '».');
end $$;

-- Reparte roles y parejas. Recibe el círculo en orden, así que nadie se alía con
-- su cazador ni con su objetivo.
create function repartir_extras(p partidas, v uuid[]) returns void
language plpgsql set search_path = killer_privado, pg_temp as $$
declare
  n int := cardinality(v); m int := n / 2; i int; a uuid; v_roles text[] := '{}'; v_tanda text[]; v_todos text[]; v_frases text[]; v_cod text[];
  v_pruebas boolean := exists (select 1 from estaciones where partida = p.id and activa);
begin
  delete from alianzas where partida = p.id;
  delete from pistas where jugador = any (v);
  delete from noticias where partida = p.id and jugador is not null;
  update jugadores set rol = null, rol_usado = false, salvoconducto = false where partida = p.id;
  if p.con_roles then
    v_todos := array['diplomatico', 'falsificador', 'confidente', 'archivista', 'anonimo'];
    if v_pruebas then v_todos := v_todos || array['criptografo', 'saboteador']; end if;
    if p.con_alianzas then v_todos := v_todos || 'agente_doble'::text; end if;
    while cardinality(v_roles) < n loop
      -- A partir de la segunda vuelta solo se repiten los que no se estorban.
      select array_agg(r order by random()) into v_tanda from unnest(v_todos) r
      where v_roles = '{}' or r in ('diplomatico', 'confidente', 'anonimo', 'criptografo');
      v_roles := v_roles || v_tanda;
    end loop;
    -- Con un número impar, el último se queda sin aliado: no puede ser el agente doble.
    if n % 2 = 1 and v_roles[n] = 'agente_doble' then
      v_roles[n] := v_roles[1]; v_roles[1] := 'agente_doble';
    end if;
    for i in 1..n loop update jugadores set rol = v_roles[i] where id = v[i]; end loop;
  end if;
  if p.con_alianzas then
    select array_agg(f order by random()) into v_frases from unnest(array[
      'El pingüino lleva|corbata los martes', 'En mi barrio los gatos|leen el periódico', 'Nunca compres un paraguas|a un hombre mojado',
      'Mi abuela decía que la sopa|no guarda secretos', 'El tren de las ocho|siempre sale ayer', 'Quien tiene tres relojes|llega tarde a todo',
      'He soñado con un faro|que pedía la cuenta', 'Las palomas de la plaza|cobran los lunes', 'Dicen que en Soria|la luna es de queso',
      'No hay mejor escondite|que la cola del banco', 'El violinista del quinto|solo ensaya en silencio', 'Si llueve en agosto|los cuadros se tuercen',
      'Mi primo el astronauta|se marea en ascensor', 'Un buen espía|nunca pide postre', 'La estatua del parque|me ha guiñado un ojo']) f;
    select array_agg(lpad(c::text, 4, '0')) into v_cod from (select c from generate_series(0, 9999) c order by random() limit n) x;
    for i in 1..m loop
      insert into alianzas (partida) values (p.id) returning id into a;
      insert into alianza_partes (jugador, alianza, empieza, frase, codigo) values
        (v[i], a, true, split_part(v_frases[i], '|', 1), v_cod[i]),
        (v[i + m], a, false, split_part(v_frases[i], '|', 2), v_cod[i + m]);
    end loop;
    if n % 2 = 1 then perform dar_pista(p, v[n], 'asesino'); end if;
  end if;
end $$;

-- Si un aliado ya no está, y se puede saber, el otro se queda con una pista.
create function romper_alianzas(p partidas) returns void
language plpgsql set search_path = killer_privado, pg_temp as $$
declare o record;
begin
  for o in select a.id, yo.jugador, otro.jugador as caido from alianzas a
      join alianza_partes yo on yo.alianza = a.id
      join alianza_partes otro on otro.alianza = a.id and otro.jugador <> yo.jugador
      join jugadores jo on jo.id = otro.jugador
    where a.partida = p.id and a.estado not in ('resuelta', 'rota')
      and jo.estado in ('testigo', 'retirado') and not baja_callada(p, jo.id, yo.jugador) loop
    update alianzas set estado = 'rota' where id = o.id;
    if (select estado from jugadores where id = o.jugador) in ('vivo', 'pendiente') then
      perform contar(p, 'Tu aliado, ' || nombre(o.caido) || ', está fuera. Te quedas con una pista.', o.jugador);
      perform dar_pista(p, o.jugador, 'asesino');
    end if;
  end loop;
end $$;

-- Lo que puede hacer un jugador ----------------------------------------------

create function killer.usar_habilidad(p_jugador uuid, p_sobre uuid default null, p_texto text default null) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_jugador(p_jugador); j jugadores := en_marcha(p, p_jugador); v_texto text; v_cazador uuid; v_alianza uuid; v_gastada boolean := true;
begin
  if j.rol is null then raise exception 'En esta partida no hay roles.'; end if;
  if j.rol_usado then raise exception 'Ya has usado tu habilidad.'; end if;
  if j.rol in ('diplomatico', 'confidente') and (p_sobre = p_jugador or not exists (select 1 from jugadores
    where id = p_sobre and partida = p.id and estado <> 'retirado')) then
    raise exception 'Elige a alguien de la partida.';
  end if;

  case j.rol
  when 'diplomatico' then
    if exists (select 1 from treguas where de = p_jugador and estado = 'propuesta' and hasta > ahora(p)) then
      raise exception 'Ya has propuesto una tregua. Espera a que respondan.';
    end if;
    -- Se gasta cuando la aceptan. Sin respuesta, la propuesta caduca a los cinco minutos.
    insert into treguas (partida, de, con, hasta) values (p.id, p_jugador, p_sobre, ahora(p) + 300);
    perform contar(p, j.nombre || ' te propone una tregua. Mira en «Agente».', p_sobre);
    v_gastada := false;
  when 'criptografo' then
    if not exists (select 1 from respuestas where jugador = p_jugador and resuelta_en is not null) then
      raise exception 'Antes tienes que superar una prueba.';
    end if;
    perform dar_pista(p, p_jugador);
  when 'falsificador' then
    update objetivos o set mision = null, mision_desde = ahora(p) + tiempo(p.modo, 'acusado')
    where presa = p_jugador and estado = 'vigente' and origen <> 'contra' and mision is not null
    returning cazador into v_cazador;
    if v_cazador is null then raise exception 'Quien te busca no tiene misión ahora mismo. Guárdate la habilidad.'; end if;
    perform contar(p, 'Alguien ha borrado tu misión. Recibirás otra dentro de un rato.', v_cazador);
  when 'confidente' then
    select nombre(p_sobre) || ' es ' || lower(r.nombre) || '. ' || r.habilidad into v_texto
    from jugadores x join roles r on r.clave = x.rol where x.id = p_sobre;
    insert into pistas (jugador, tipo, sobre, texto, en) values (p_jugador, 'rol', p_sobre, v_texto, ahora(p));
  when 'archivista' then
    select 'Alguien ha recibido esta pista: «' || t.texto || '»' into v_texto from pistas t join jugadores x on x.id = t.jugador
    where x.partida = p.id and x.id <> p_jugador and t.tipo in ('asesino', 'objetivo', 'aliado') order by random() limit 1;
    if v_texto is null then raise exception 'Todavía nadie ha recibido pistas. Prueba más tarde.'; end if;
    insert into pistas (jugador, tipo, texto, en) values (p_jugador, 'archivo', v_texto, ahora(p));
  when 'saboteador' then
    update estaciones set cerrada_hasta = ahora(p) + 300 where id = p_sobre and partida = p.id and activa;
    if not found then raise exception 'Elige una prueba.'; end if;
  when 'anonimo' then
    if length(trim(coalesce(p_texto, ''))) not between 1 and 200 then raise exception 'Escribe la nota, de 200 letras como mucho.'; end if;
    insert into solicitudes (partida, jugador, tipo, texto, en) values (p.id, p_jugador, 'anonima', trim(p_texto), ahora(p));
  when 'agente_doble' then
    update alianzas a set estado = 'resuelta', ventaja = null, para = p_jugador
    from alianza_partes x where x.alianza = a.id and x.jugador = p_jugador and a.estado in ('sellada', 'propuesta', 'votando')
    returning a.id into v_alianza;
    if v_alianza is null then raise exception 'Primero tienes que sellar tu alianza, y sin haber repartido la ventaja.'; end if;
    update jugadores set salvoconducto = true where id = p_jugador;
    perform dar_pista(p, p_jugador, 'asesino', true);
    perform contar(p, j.nombre || ' era agente doble. Se ha quedado con todo.', jugador)
    from alianza_partes where alianza = v_alianza and jugador <> p_jugador;
  end case;
  if v_gastada then update jugadores set rol_usado = true where id = p_jugador; end if;
  perform anotar(p, j.nombre || ' usa su habilidad de ' || (select lower(nombre) from roles where clave = j.rol)
    || coalesce(' con ' || nombre(p_sobre), '') || '.');
end $$;

create function killer.responder_tregua(p_jugador uuid, p_tregua uuid, p_acepto boolean) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_jugador(p_jugador); j jugadores := en_marcha(p, p_jugador); t treguas;
begin
  update treguas set estado = case when p_acepto then 'aceptada' else 'rechazada' end,
    hasta = case when p_acepto then ahora(p) + 600 else hasta end
  where id = p_tregua and con = p_jugador and estado = 'propuesta' and hasta > ahora(p) returning * into t;
  if not found then raise exception 'Esa propuesta ya no vale.'; end if;
  if p_acepto then update jugadores set rol_usado = true where id = t.de; end if;
  perform contar(p, j.nombre || case when p_acepto then ' acepta tu tregua. Dura 10 minutos.' else ' no quiere tregua. Puedes proponérsela a otra persona.' end, t.de);
  perform anotar(p, j.nombre || case when p_acepto then ' acepta' else ' rechaza' end || ' una tregua con ' || nombre(t.de) || '.');
end $$;

create function killer.sellar_alianza(p_jugador uuid, p_codigo text) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_jugador(p_jugador); j jugadores := en_marcha(p, p_jugador); mia alianza_partes; otra alianza_partes;
begin
  select x.* into mia from alianza_partes x join alianzas a on a.id = x.alianza where x.jugador = p_jugador and a.estado = 'pendiente';
  if not found then raise exception 'No tienes ninguna alianza por sellar.'; end if;
  if mia.bloqueado_hasta > ahora(p) then
    return jsonb_build_object('ok', false, 'motivo', 'Demasiados intentos. Espera unos minutos.');
  end if;
  select x.* into otra from alianza_partes x join jugadores o on o.id = x.jugador
  where x.alianza = mia.alianza and x.jugador <> p_jugador and x.codigo = p_codigo and o.estado = 'vivo';
  if not found then
    update alianza_partes set fallos = case when mia.fallos >= 4 then 0 else mia.fallos + 1 end,
      bloqueado_hasta = case when mia.fallos >= 4 then ahora(p) + 300 else 0 end where jugador = p_jugador;
    return jsonb_build_object('ok', false, 'motivo', 'Ese no es el número de tu aliado.');
  end if;
  update alianzas set estado = 'sellada' where id = mia.alianza;
  perform sumar(p, p_jugador, 1, 'Alianza sellada'), sumar(p, otra.jugador, 1, 'Alianza sellada'),
    contar(p, 'Alianza sellada con ' || nombre(otra.jugador) || '.', p_jugador), contar(p, 'Alianza sellada con ' || j.nombre || '.', otra.jugador),
    anotar(p, j.nombre || ' y ' || nombre(otra.jugador) || ' sellan su alianza.');
  return jsonb_build_object('ok', true);
end $$;

-- Mi alianza en un estado concreto, y mi aliado.
create function mi_alianza(p_jugador uuid, p_estados text[], out alianza alianzas, out aliado uuid)
language plpgsql set search_path = killer_privado, pg_temp as $$
begin
  select a.* into alianza from alianzas a join alianza_partes x on x.alianza = a.id where x.jugador = p_jugador and a.estado = any (p_estados);
  if (alianza).id is null then raise exception 'Ahora no se puede.'; end if;
  select jugador into aliado from alianza_partes where alianza_partes.alianza = (mi_alianza.alianza).id and jugador <> p_jugador;
end $$;

create function killer.proponer_ventaja(p_jugador uuid, p_ventaja text, p_para uuid default null) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_jugador(p_jugador); j jugadores := en_marcha(p, p_jugador); m record;
begin
  select * into m from mi_alianza(p_jugador, array['sellada', 'propuesta']);
  if p_ventaja is null or p_ventaja not in ('sobre', 'salvoconducto', 'exclusiva') then raise exception 'Elige una ventaja.'; end if;
  if p_ventaja <> 'exclusiva' and (p_para is null or p_para not in (p_jugador, m.aliado)) then raise exception 'Di para quién es.'; end if;
  update alianzas set estado = 'propuesta', ventaja = p_ventaja, propuesta_de = p_jugador,
    para = case when p_ventaja <> 'exclusiva' then p_para end where id = (m.alianza).id;
  perform contar(p, j.nombre || ' te propone cómo aprovechar la alianza. Mira en «Agente».', m.aliado);
end $$;

create function killer.aceptar_ventaja(p_jugador uuid) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_jugador(p_jugador); j jugadores := en_marcha(p, p_jugador); m record; a alianzas;
begin
  select * into m from mi_alianza(p_jugador, array['propuesta']);
  a := m.alianza;
  if a.propuesta_de = p_jugador then raise exception 'Tiene que aceptarlo tu aliado.'; end if;
  update alianzas set estado = case when a.ventaja = 'exclusiva' then 'votando' else 'resuelta' end where id = a.id;
  if a.ventaja = 'salvoconducto' then
    update jugadores set salvoconducto = true where id = a.para;
    perform contar(p, 'Tienes un salvoconducto. Te salvará de una eliminación.', a.para);
  elsif a.ventaja = 'sobre' then
    perform dar_pista(p, a.para, 'asesino', true);
  end if;
  perform contar(p, j.nombre || ' acepta tu propuesta.', a.propuesta_de);
end $$;

create function killer.votar_exclusiva(p_jugador uuid, p_comparte boolean) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_jugador(p_jugador); j jugadores := en_marcha(p, p_jugador); m record; v_mia int; v_suya int; v_suyo boolean;
begin
  select * into m from mi_alianza(p_jugador, array['votando']);
  if p_comparte is null then raise exception 'Elige una opción.'; end if;
  update alianza_partes set comparte = p_comparte where jugador = p_jugador and comparte is null;
  if not found then raise exception 'Ya has elegido.'; end if;
  select comparte into v_suyo from alianza_partes where jugador = m.aliado;
  if v_suyo is null then return; end if;
  v_mia := case when p_comparte and v_suyo then 2 when not p_comparte and v_suyo then 4 else 0 end;
  v_suya := case when p_comparte and v_suyo then 2 when p_comparte and not v_suyo then 4 else 0 end;
  update alianzas set estado = 'resuelta' where id = (m.alianza).id;
  if v_mia > 0 then perform sumar(p, p_jugador, v_mia, 'Exclusiva'); end if;
  if v_suya > 0 then perform sumar(p, m.aliado, v_suya, 'Exclusiva'); end if;
  perform contar(p, nombre(m.aliado) || case when v_suyo then ' ha compartido' else ' ha competido' end || '. Ganas ' || v_mia || ' puntos.', p_jugador),
    contar(p, j.nombre || case when p_comparte then ' ha compartido' else ' ha competido' end || '. Ganas ' || v_suya || ' puntos.', m.aliado);
end $$;

-- Quién abre el QR de una prueba. Se sabe por la sesión, salvo en las partidas de
-- mentira, donde el director dice en nombre de quién.
create function en_estacion(p_codigo text, p_jugador uuid, out p partidas, out e estaciones, out j jugadores, out r respuestas)
language plpgsql set search_path = killer_privado, pg_temp as $$
begin
  select * into e from estaciones where codigo = p_codigo and activa;
  if e.id is null then raise exception 'Este QR no es de ninguna prueba en marcha.'; end if;
  if p_jugador is null then
    select id into p_jugador from jugadores where partida = e.partida and usuario = auth.uid();
    if p_jugador is null then raise exception 'Entra primero en la partida con el QR de tu tarjeta, desde este mismo navegador.' using errcode = '42501'; end if;
  end if;
  p := como_jugador(p_jugador);
  if p.id <> e.partida then raise exception 'Esta prueba es de otra partida.' using errcode = '42501'; end if;
  j := en_marcha(p, p_jugador);
  insert into respuestas (jugador, estacion, variante) values (j.id, e.id, 1 + floor(random() * 3)::int) on conflict do nothing;
  select * into r from respuestas where jugador = j.id and estacion = e.id;
end $$;

create function killer.abrir_prueba(p_codigo text, p_jugador uuid default null) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare x record; v_estado text; v_contenido jsonb;
begin
  select * into x from en_estacion(p_codigo, p_jugador);
  v_estado := case
    when (x.r).resuelta_en is not null then 'superada'
    when exists (select 1 from solicitudes where jugador = (x.j).id and origen = (x.e).id and estado = 'pendiente') then 'enviada'
    when (x.e).cerrada_hasta > ahora(x.p) then 'cerrada'
    when (x.r).espera_hasta > ahora(x.p) then 'espera'
    else 'abierta' end;
  if v_estado = 'abierta' then
    if (x.e).prueba = 'observacion' then v_contenido := jsonb_build_object('pregunta', (x.e).pregunta);
    else
      select contenido into v_contenido from pruebas_variantes where prueba = (x.e).prueba and variante = (x.r).variante;
      -- Los objetos de la maleta solo se ven una vez, y las opciones, después.
      if (x.e).prueba = 'maleta' then
        v_contenido := case when (x.r).mirada then v_contenido - 'objetos' else '{}'::jsonb end;
      end if;
    end if;
  end if;
  return (select jsonb_build_object('jugador', (x.j).id, 'prueba', clave, 'nombre', nombre, 'instrucciones', instrucciones,
      'estado', v_estado, 'contenido', v_contenido, 'falta', greatest((x.e).cerrada_hasta, (x.r).espera_hasta) - ahora(x.p),
      'jugadores', case when clave = 'rumor' then (select jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre) order by nombre)
        from jugadores where partida = (x.p).id and estado <> 'retirado' and id <> (x.j).id) end)
    from pruebas where clave = (x.e).prueba);
end $$;

create function killer.mirar_maleta(p_codigo text, p_jugador uuid default null) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare x record;
begin
  select * into x from en_estacion(p_codigo, p_jugador);
  if (x.e).prueba <> 'maleta' or (x.r).mirada or (x.r).resuelta_en is not null
    or greatest((x.e).cerrada_hasta, (x.r).espera_hasta) > ahora(x.p) then raise exception 'Ahora no se puede.'; end if;
  update respuestas set mirada = true where jugador = (x.j).id and estacion = (x.e).id;
  return (select contenido -> 'objetos' from pruebas_variantes where prueba = 'maleta' and variante = (x.r).variante);
end $$;

create function killer.responder_prueba(p_codigo text, p_respuesta text, p_jugador uuid default null) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare x record; v_bien boolean;
begin
  select * into x from en_estacion(p_codigo, p_jugador);
  if (x.r).resuelta_en is not null then raise exception 'Ya has superado esta prueba.'; end if;
  if (x.e).cerrada_hasta > ahora(x.p) then raise exception 'La prueba está cerrada. Vuelve en un rato.'; end if;
  if (x.r).espera_hasta > ahora(x.p) then raise exception 'Espera un poco antes de volver a intentarlo.'; end if;
  if limpia(coalesce(p_respuesta, '')) = '' then raise exception 'Escribe una respuesta.'; end if;
  if (x.e).prueba = 'rumor' then
    if exists (select 1 from solicitudes where jugador = (x.j).id and origen = (x.e).id and estado = 'pendiente') then
      raise exception 'El director lo está mirando.';
    end if;
    insert into solicitudes (partida, jugador, tipo, origen, texto, en) values ((x.p).id, (x.j).id, 'rumor', (x.e).id,
      'Han dicho «' || (select contenido ->> 'palabra' from pruebas_variantes where prueba = 'rumor' and variante = (x.r).variante)
      || '»: ' || left(p_respuesta, 120), ahora(x.p));
    return jsonb_build_object('ok', true, 'enviada', true);
  end if;
  if (x.e).prueba = 'maleta' and not (x.r).mirada then raise exception 'Antes tienes que mirar la maleta.'; end if;
  v_bien := case when (x.e).prueba = 'observacion' then en_cifras(p_respuesta) = en_cifras((x.e).respuesta)
    else exists (select 1 from pruebas_variantes v, unnest(v.respuestas) s
      where v.prueba = (x.e).prueba and v.variante = (x.r).variante and limpia(s) = limpia(p_respuesta)) end;
  if v_bien then
    perform superar_prueba(x.p, (x.j).id, (x.e).id);
    return jsonb_build_object('ok', true);
  end if;
  -- La siguiente vez sale otra versión.
  update respuestas set variante = variante % 3 + 1, mirada = false, espera_hasta = ahora(x.p) + 120
  where jugador = (x.j).id and estacion = (x.e).id;
  return jsonb_build_object('ok', false, 'motivo', 'No es eso. Puedes volver a intentarlo en 2 minutos.');
end $$;

create function killer.entregar_tarea(p_jugador uuid, p_tarea uuid, p_texto text default null, p_con uuid default null) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_jugador(p_jugador); j jugadores := en_marcha(p, p_jugador, 'testigo'); c tareas_catalogo;
begin
  select k.* into c from tareas t join tareas_catalogo k on k.id = t.tarea where t.id = p_tarea and t.jugador = p_jugador and t.estado = 'pendiente';
  if not found then raise exception 'Esa tarea ya está entregada.'; end if;
  if c.pide = 'texto' then
    if length(trim(coalesce(p_texto, ''))) not between 1 and 200 then raise exception 'Escríbelo, en 200 letras como mucho.'; end if;
    insert into solicitudes (partida, jugador, tipo, origen, texto, en) values (p.id, p_jugador, 'tarea', p_tarea, trim(p_texto), ahora(p));
    update tareas set estado = 'enviada' where id = p_tarea;
  else
    if p_con is null or p_con = p_jugador or not exists (select 1 from jugadores where id = p_con and partida = p.id) then
      raise exception 'Di con quién lo has hecho.';
    end if;
    update tareas set estado = 'hecha' where id = p_tarea;
    perform sumar(p, p_jugador, 1, 'Tarea de testigo');
    perform anotar(p, j.nombre || ' cumple una tarea de testigo con ' || nombre(p_con) || ': ' || c.texto || '.');
  end if;
end $$;

-- Lo que puede hacer el director ---------------------------------------------

create function killer.configurar_extras(p_partida uuid, p_roles boolean, p_alianzas boolean) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director(p_partida);
begin
  if p.fase <> 'registro' then raise exception 'La partida ya está repartida.'; end if;
  update partidas set con_roles = p_roles, con_alianzas = p_alianzas where id = p.id;
end $$;

create function killer.poner_estacion(p_partida uuid, p_prueba text, p_activa boolean, p_pregunta text default null, p_respuesta text default null) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director(p_partida);
begin
  if p.fase = 'final' then raise exception 'La partida ha terminado.'; end if;
  if p_prueba = 'observacion' and p_activa and (limpia(coalesce(p_pregunta, '')) = '' or limpia(coalesce(p_respuesta, '')) = '') then
    raise exception 'Escribe la pregunta y su respuesta.';
  end if;
  insert into estaciones (partida, prueba, activa, pregunta, respuesta) values (p.id, p_prueba, p_activa, trim(p_pregunta), trim(p_respuesta))
  on conflict (partida, prueba) do update set activa = excluded.activa,
    pregunta = coalesce(excluded.pregunta, estaciones.pregunta), respuesta = coalesce(excluded.respuesta, estaciones.respuesta);
end $$;

create function killer.resolver_solicitud(p_solicitud uuid, p_aprobar boolean) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director((select partida from solicitudes where id = p_solicitud)); s solicitudes; v_espera int;
begin
  if p.fase not in ('tregua', 'caza') then raise exception 'La partida no está en marcha.'; end if;
  update solicitudes set estado = case when p_aprobar then 'aprobada' else 'rechazada' end
  where id = p_solicitud and estado = 'pendiente' returning * into s;
  if not found then raise exception 'Eso ya está resuelto.'; end if;
  if s.tipo = 'anonima' then
    if p_aprobar then perform contar(p, 'Nota anónima: ' || s.texto, null, 'tablon');
    else
      update jugadores set rol_usado = false where id = s.jugador;
      perform contar(p, 'El director no publica tu nota. Puedes escribir otra.', s.jugador);
    end if;
  elsif s.tipo = 'tarea' then
    update tareas set estado = case when p_aprobar then 'hecha' else 'pendiente' end where id = s.origen;
    if p_aprobar then
      -- Si aún no se sabe que hay un testigo más, el texto espera para no delatarlo.
      select greatest(0, max(resuelta_en) + tiempo(p.modo, 'aviso') - ahora(p)) into v_espera
      from bajas where victima = s.jugador and estado = 'confirmada';
      perform sumar(p, s.jugador, 1, 'Tarea de testigo'), contar(p, 'Desde la grada: ' || s.texto, null, 'tablon', coalesce(v_espera, 0));
    else perform contar(p, 'El director no publica tu texto. Puedes enviar otro.', s.jugador); end if;
  elsif p_aprobar then perform superar_prueba(p, s.jugador, s.origen);
  else
    update respuestas set variante = variante % 3 + 1, espera_hasta = ahora(p) + 120 where jugador = s.jugador and estacion = s.origen;
    perform contar(p, 'El director no da por bueno tu rumor. Puedes probar con otra palabra.', s.jugador);
  end if;
end $$;

-- Avisos urgentes, para animar la noche.
create function killer.lanzar_aviso(p_partida uuid, p_tipo text) returns void
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director(p_partida); v_dura int; v_min text;
begin
  if p.fase <> 'caza' or p.pausada then raise exception 'Solo durante la caza.'; end if;
  if ahora(p) < greatest(p.amnistia_hasta, p.dobles_hasta, p.sin_esperas_hasta) then raise exception 'Espera a que acabe el aviso anterior.'; end if;
  v_dura := case p.modo when 'rapido' then 300 else 600 end;
  v_min := (v_dura / 60) || ' minutos';
  case p_tipo
  when 'amnistia' then
    update partidas set amnistia_hasta = ahora(p) + v_dura where id = p.id;
    -- Los contraataques no pierden su tiempo por una amnistía.
    update objetivos set caduca = caduca + v_dura where partida = p.id and estado = 'vigente' and caduca is not null;
    perform contar(p, 'Amnistía. Durante ' || v_min || ' no se puede eliminar a nadie.', null, 'tablon'),
      contar(p, 'Se acabó la amnistía.', null, 'tablon', v_dura);
  when 'concurso' then
    if not exists (select 1 from estaciones where partida = p.id and activa) then raise exception 'Esta partida no tiene pruebas.'; end if;
    update partidas set dobles_hasta = ahora(p) + v_dura where id = p.id;
    perform contar(p, 'Hora de las pruebas. Durante ' || v_min || ' valen el doble.', null, 'tablon'),
      contar(p, 'Las pruebas vuelven a valer lo de siempre.', null, 'sistema', v_dura);
  when 'sin_esperas' then
    update partidas set sin_esperas_hasta = ahora(p) + v_dura where id = p.id;
    perform contar(p, 'Sin descanso. Durante ' || v_min || ' no hay que esperar después de eliminar.', null, 'tablon'),
      contar(p, 'Vuelve el descanso después de eliminar.', null, 'sistema', v_dura);
  when 'filtracion' then
    if not p.con_roles then raise exception 'Esta partida no tiene roles.'; end if;
    perform contar(p, 'Filtración. Cada uno acaba de recibir el rol de la persona a la que busca.', null, 'tablon');
    perform dar_pista(p, id, 'objetivo') from jugadores where partida = p.id and estado in ('vivo', 'pendiente');
  else raise exception 'Ese aviso no existe.';
  end case;
end $$;

-- Cambios en lo que ya había --------------------------------------------------

create or replace function poner_al_dia(p partidas) returns partidas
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
    perform romper_alianzas(p);
    perform dar_tareas(id) from jugadores j where partida = p.id and estado = 'testigo'
      and not exists (select 1 from tareas where jugador = j.id);
  end if;
  return p;
end $$;

create or replace function terminar(p partidas) returns partidas
language plpgsql set search_path = killer_privado, pg_temp as $$
begin
  update jugadores set estado = 'vivo' where partida = p.id and estado = 'pendiente';
  update bajas set estado = 'anulada', resuelta_en = ahora(p) where partida = p.id and estado = 'pendiente';
  perform sumar(p, id, 3, 'Llegar en pie al final') from jugadores where partida = p.id and estado = 'vivo';
  delete from codigos where jugador in (select id from jugadores where partida = p.id);
  p := ajustar(p, 'final', false, p.velocidad);
  -- Al acabar ya no hay nada que callar.
  delete from noticias where partida = p.id and en > ahora(p) and tipo <> 'baja' and texto not like 'Desde la grada%';
  update noticias set en = ahora(p) where partida = p.id and en > ahora(p);
  perform contar(p, 'Fin de la partida.');
  return p;
end $$;

create or replace function killer.reclamar(p_jugador uuid, p_codigo text, p_zona uuid) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare
  p partidas := como_jugador(p_jugador);
  j jugadores := en_juego(p, p_jugador);
  o objetivos; z zonas; v_caduca int; v_victima text;
begin
  if p.amnistia_hasta > ahora(p) then raise exception 'Hay amnistía. Ahora no se puede eliminar a nadie.'; end if;
  if j.descanso_hasta > ahora(p) and p.sin_esperas_hasta <= ahora(p) then raise exception 'Acabas de eliminar a alguien. Descansa un momento.'; end if;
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

  if exists (select 1 from treguas where estado = 'aceptada' and hasta > ahora(p)
    and ((de = p_jugador and con = o.presa) or (con = p_jugador and de = o.presa))) then
    raise exception 'Tenéis una tregua. Espera a que acabe.';
  end if;

  v_victima := nombre(o.presa);
  delete from codigos where jugador = o.presa;
  if not z.jugable then
    perform sumar(p, p_jugador, -2, 'Eliminar en una zona no jugable');
    perform anotar(p, j.nombre || ' intentó eliminar a ' || v_victima || ' en ' || z.nombre || '.');
    return jsonb_build_object('ok', false, 'motivo', z.nombre || ' es zona no jugable. No cuenta y pierdes 2 puntos.');
  end if;
  update jugadores set salvoconducto = false where id = o.presa and salvoconducto;
  if found then
    -- La víctima ya conoce la misión: llega otra, como cuando el director anula.
    update objetivos set mision = null, mision_desde = ahora(p) + tiempo(p.modo, 'cambio') where id = o.id and origen <> 'contra';
    update objetivos set estado = 'cerrado' where id = o.id and origen = 'contra';
    perform contar(p, 'Tu salvoconducto te ha salvado. ' || j.nombre || ' iba a por ti.', o.presa);
    perform anotar(p, v_victima || ' se salva de ' || j.nombre || ' con un salvoconducto.');
    return jsonb_build_object('ok', false, 'motivo', v_victima || ' tenía un salvoconducto. Se salva, y tú recibirás otra misión.');
  end if;
  insert into bajas (partida, objetivo, asesino, victima, mision, zona, pedida_en)
  values (p.id, o.id, p_jugador, o.presa, o.mision, z.id, ahora(p));
  update jugadores set estado = 'pendiente' where id = o.presa;
  perform anotar(p, j.nombre || ' dice que ha eliminado a ' || v_victima || ' en ' || z.nombre || '.');
  return jsonb_build_object('ok', true, 'victima', v_victima);
end $$;

create or replace function killer.repartir(p_partida uuid) returns void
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
  perform repartir_extras(p, v);
  perform ajustar(p, 'repartida', false, p.velocidad);
end $$;

create or replace function killer.crear_prueba(p_jugadores int default 10, p_modo text default 'normal') returns uuid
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
  perform killer.poner_estacion(v, clave, true, '¿De qué color es la puerta?', 'verde') from pruebas;
  perform killer.repartir(v);
  perform killer.empezar(v);
  return v;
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
    union all select hasta from treguas where partida = p.id and estado <> 'rechazada'
    union all select cerrada_hasta from estaciones where partida = p.id
    union all select r.espera_hasta from respuestas r join estaciones e on e.id = r.estacion where e.partida = p.id and r.resuelta_en is null
    union all select en from noticias where partida = p.id
  ) x (t) where t > ahora(p);
  v := coalesce(v - ahora(p), 0);
  if v > 0 then perform killer.pasar_tiempo(p.id, v); end if;
  return v;
end $$;

-- Lo nuevo se añade a lo que ya devolvía cada pantalla.
alter function killer.estado_jugador(uuid) rename to estado_jugador_base;
alter function killer.estado_jugador_base(uuid) set schema killer_privado;
alter function killer.estado_director(uuid) rename to estado_director_base;
alter function killer.estado_director_base(uuid) set schema killer_privado;

create function avisos_vigentes(p partidas) returns jsonb
language sql volatile set search_path = killer_privado, pg_temp as $$
  select coalesce(jsonb_agg(jsonb_build_object('tipo', t, 'hasta', h)), '[]')
  from (values ('amnistia', p.amnistia_hasta), ('concurso', p.dobles_hasta), ('sin_esperas', p.sin_esperas_hasta)) x (t, h)
  where h > ahora(p) and p.fase = 'caza'
$$;

create function killer.estado_jugador(p_jugador uuid) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare
  p partidas := como_jugador(p_jugador); j jugadores; v jsonb := estado_jugador_base(p_jugador);
  v_dentro boolean; v_marcha boolean := p.fase in ('tregua', 'caza');
begin
  select * into j from jugadores where id = p_jugador;
  v_dentro := v_marcha and j.estado in ('vivo', 'pendiente');
  return v || jsonb_build_object(
    'rol', case when v_dentro then (select jsonb_build_object('clave', clave, 'nombre', nombre, 'habilidad', habilidad,
      'usado', j.rol_usado) from roles where clave = j.rol) end,
    'salvoconducto', v_dentro and j.salvoconducto,
    'avisos', avisos_vigentes(p),
    'treguas', case when v_dentro then (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'con', nombre(case when de = j.id then con else de end),
        'estado', estado, 'mia', de = j.id, 'hasta', hasta) order by hasta), '[]')
      from treguas where j.id in (de, con) and estado <> 'rechazada' and hasta > ahora(p)) else '[]' end,
    -- El nombre del aliado no se dice hasta que se encuentran.
    'alianza', case when v_dentro then (select jsonb_build_object('estado', a.estado, 'empieza', x.empieza, 'frase', x.frase, 'codigo', x.codigo,
        'aliado', case when a.estado <> 'pendiente' then nombre(otra.jugador) end, 'ventaja', a.ventaja,
        'para_mi', a.para = j.id, 'propuesta_mia', a.propuesta_de = j.id, 'ya_vote', x.comparte is not null)
      from alianza_partes x join alianzas a on a.id = x.alianza
        join alianza_partes otra on otra.alianza = a.id and otra.jugador <> x.jugador where x.jugador = j.id) end,
    'pistas', case when v_dentro then (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'texto', texto, 'en', en) order by id desc), '[]')
      from pistas where jugador = j.id) else '[]' end,
    'pruebas', case when v_marcha then (select coalesce(jsonb_agg(jsonb_build_object('id', e.id, 'nombre', pr.nombre,
        'superada', r.resuelta_en is not null, 'cerrada_hasta', e.cerrada_hasta) order by pr.orden), '[]')
      from estaciones e join pruebas pr on pr.clave = e.prueba left join respuestas r on r.estacion = e.id and r.jugador = j.id
      where e.partida = p.id and e.activa) else '[]' end,
    'tareas', case when v_marcha and j.estado = 'testigo' then (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'texto', c.texto,
        'pide', c.pide, 'estado', t.estado) order by t.tarea), '[]')
      from tareas t join tareas_catalogo c on c.id = t.tarea where t.jugador = j.id) else '[]' end,
    'revelado', case when p.fase = 'final' then (select jsonb_agg(jsonb_build_object('nombre', o.nombre, 'rol', r.nombre,
        'aliado', nombre(otra.jugador)) order by o.nombre)
      from jugadores o left join roles r on r.clave = o.rol left join alianza_partes x on x.jugador = o.id
        left join alianza_partes otra on otra.alianza = x.alianza and otra.jugador <> o.id where o.partida = p.id) end
  );
end $$;

create function killer.estado_director(p_partida uuid) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare p partidas := como_director(p_partida); v jsonb := estado_director_base(p_partida);
begin
  return v || jsonb_build_object(
    'extras', jsonb_build_object('roles', p.con_roles, 'alianzas', p.con_alianzas),
    'avisos', avisos_vigentes(p),
    'papeles', (select coalesce(jsonb_object_agg(j.id, jsonb_build_object('rol', r.nombre, 'usado', j.rol_usado, 'salvoconducto', j.salvoconducto,
        'aliado', nombre(otra.jugador), 'alianza', a.estado)), '{}')
      from jugadores j left join roles r on r.clave = j.rol left join alianza_partes x on x.jugador = j.id
        left join alianzas a on a.id = x.alianza left join alianza_partes otra on otra.alianza = x.alianza and otra.jugador <> j.id
      where j.partida = p.id),
    'estaciones', (select jsonb_agg(jsonb_build_object('prueba', pr.clave, 'nombre', pr.nombre, 'activa', coalesce(e.activa, false),
        'codigo', e.codigo, 'pregunta', e.pregunta, 'respuesta', e.respuesta,
        'superadas', (select count(*) from respuestas where estacion = e.id and resuelta_en is not null)) order by pr.orden)
      from pruebas pr left join estaciones e on e.prueba = pr.clave and e.partida = p.id),
    'solicitudes', case when p.fase in ('tregua', 'caza') then (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'tipo', s.tipo,
        'quien', nombre(s.jugador), 'texto', s.texto, 'tarea', c.texto, 'en', s.en) order by s.en), '[]')
      from solicitudes s left join tareas t on t.id = s.origen left join tareas_catalogo c on c.id = t.tarea
      where s.partida = p.id and s.estado = 'pendiente') else '[]' end
  );
end $$;

-- Casos nuevos del modo prueba.
alter function killer.lista_casos() rename to lista_casos_base;
alter function killer.lista_casos_base() set schema killer_privado;
alter function killer.probar_caso(text) rename to probar_caso_base;
alter function killer.probar_caso_base(text) set schema killer_privado;

create function casos_nuevos() returns jsonb
language sql immutable set search_path = killer_privado, pg_temp as $$
  select jsonb_agg(jsonb_build_object('clave', clave, 'nombre', nombre, 'debe', debe)) from (values
    ('alianza', 'Dos aliados se encuentran', 'Un punto para cada uno, y solo con el número del otro'),
    ('salvoconducto', 'Salvoconducto', 'Salva de una eliminación y se gasta'),
    ('exclusiva', 'Exclusiva', 'Uno compite, el otro comparte: 4 puntos y ninguno'),
    ('alianza_rota', 'Tu aliado cae antes', 'Te enteras a los 5 minutos y recibes una pista'),
    ('agente_doble', 'Agente doble', 'Se queda con todo y su aliado lo sabe'),
    ('tregua_pactada', 'Tregua entre dos', 'No se pueden eliminar durante 10 minutos'),
    ('falsificador', 'Misión borrada', 'El cazador pierde la misión y recibe otra'),
    ('confidente', 'Confidente', 'Descubre un rol y no puede repetir'),
    ('nota_anonima', 'Nota anónima', 'Solo sale si el director la aprueba, y sin decir quién es'),
    ('prueba_bien', 'Prueba superada', 'Un punto y una pista, una sola vez'),
    ('prueba_mal', 'Prueba fallada', 'Hay que esperar 2 minutos y cambia'),
    ('prueba_cerrada', 'Prueba saboteada', 'Nadie puede hacerla durante 5 minutos'),
    ('rumor', 'El rumor', 'No cuenta hasta que lo confirma el director'),
    ('testigo', 'Tareas de los testigos', 'Dan puntos, pero no se puede eliminar'),
    ('amnistia', 'Amnistía', 'Nadie puede eliminar hasta que acabe'),
    ('sin_esperas', 'Sin descanso', 'Se puede eliminar dos veces seguidas')
  ) x (clave, nombre, debe)
$$;

create function killer.lista_casos() returns jsonb
language sql immutable security definer set search_path = killer_privado, pg_temp as $$
  select lista_casos_base() || casos_nuevos()
$$;

create function killer.probar_caso(p_clave text) returns jsonb
language plpgsql security definer set search_path = killer_privado, pg_temp as $$
declare
  v uuid; a uuid; b uuid; c uuid; d uuid; ab uuid; al uuid; r jsonb; t text; t2 text; ok boolean := false; pasa text := ''; x uuid;
begin
  if not casos_nuevos() @> jsonb_build_array(jsonb_build_object('clave', p_clave)) then return probar_caso_base(p_clave); end if;
  v := killer.crear_prueba(8);
  -- a caza a b, b caza a c, c caza a d. al es el aliado de a.
  select o1.cazador, o1.presa, o2.presa, o3.presa, o1.id into a, b, c, d, ab
  from objetivos o1 join objetivos o2 on o2.cazador = o1.presa join objetivos o3 on o3.cazador = o2.presa
  where o1.partida = v and o2.partida = v and o3.partida = v limit 1;
  select y.jugador into al from alianza_partes z join alianza_partes y on y.alianza = z.alianza and y.jugador <> a where z.jugador = a;
  perform killer.siguiente_suceso(v);

  case p_clave
  when 'alianza' then
    select codigo into t from alianza_partes where jugador = al;
    ok := not (killer.sellar_alianza(a, (select codigo from alianza_partes where jugador = c)) ->> 'ok')::boolean
      and killer.estado_jugador(a) -> 'alianza' ->> 'aliado' is null
      and (killer.sellar_alianza(a, t) ->> 'ok')::boolean;
    ok := ok and (select count(*) from puntos where jugador in (a, al) and cantidad = 1) = 2
      and killer.estado_jugador(al) -> 'alianza' ->> 'aliado' = nombre(a);
    pasa := nombre(a) || ' y ' || nombre(al) || ' ya son aliados';
  when 'salvoconducto' then
    select y.jugador, y.codigo into x, t from alianza_partes z join alianza_partes y on y.alianza = z.alianza and y.jugador <> b where z.jugador = b;
    perform killer.sellar_alianza(b, t);
    perform killer.proponer_ventaja(b, 'salvoconducto', b);
    perform killer.aceptar_ventaja(x);
    r := killer.reclamar(a, killer.mostrar_codigo(b) ->> 'codigo', (select id from zonas where partida = v and jugable limit 1));
    pasa := r ->> 'motivo';
    ok := not (r ->> 'ok')::boolean and (select estado = 'vivo' and not salvoconducto from jugadores where id = b)
      and (select mision is null from objetivos where id = ab);
    perform killer.pasar_tiempo(v, 180);
    ok := ok and hacer_caer(ab) is not null;
  when 'exclusiva' then
    perform killer.sellar_alianza(a, (select codigo from alianza_partes where jugador = al));
    perform killer.proponer_ventaja(a, 'exclusiva');
    perform killer.aceptar_ventaja(al);
    perform killer.votar_exclusiva(a, false);
    perform killer.votar_exclusiva(al, true);
    pasa := nombre(a) || ' compite y se lleva 4 puntos. ' || nombre(al) || ' comparte y no gana nada';
    ok := (select sum(cantidad) from puntos where jugador = a) = 5 and (select sum(cantidad) from puntos where jugador = al) = 1;
  when 'alianza_rota' then
    perform killer.resolver_baja(hacer_caer((select id from objetivos where presa = al and estado = 'vigente')), true);
    -- Si quien caza a su aliado es también a, ya lo sabría; con ocho personas nunca coincide.
    ok := killer.estado_jugador(a) -> 'alianza' ->> 'estado' = 'pendiente' and jsonb_array_length(killer.estado_jugador(a) -> 'pistas') = 0;
    perform killer.pasar_tiempo(v, 300);
    r := killer.estado_jugador(a);
    ok := ok and r -> 'alianza' ->> 'estado' = 'rota' and jsonb_array_length(r -> 'pistas') = 1;
    pasa := nombre(a) || ' recibe: ' || (r -> 'pistas' -> 0 ->> 'texto');
  when 'agente_doble' then
    update jugadores set rol = 'agente_doble' where id = a;
    begin perform killer.usar_habilidad(a); exception when raise_exception then ok := sqlerrm like 'Primero%'; end;
    perform killer.sellar_alianza(a, (select codigo from alianza_partes where jugador = al));
    perform killer.usar_habilidad(a);
    r := killer.estado_jugador(a);
    ok := ok and (r ->> 'salvoconducto')::boolean and jsonb_array_length(r -> 'pistas') = 1
      and exists (select 1 from noticias where jugador = al and texto like '%agente doble%');
    begin perform killer.proponer_ventaja(al, 'exclusiva'); ok := false; exception when raise_exception then null; end;
    pasa := nombre(a) || ' se queda con todo y ' || nombre(al) || ' se entera';
  when 'tregua_pactada' then
    update jugadores set rol = 'diplomatico', rol_usado = false where id = b;
    perform killer.usar_habilidad(b, a);
    perform killer.responder_tregua(a, (select id from treguas where partida = v), true);
    begin perform hacer_caer(ab); exception when raise_exception then pasa := sqlerrm; end;
    ok := pasa like 'Tenéis una tregua%';
    perform killer.pasar_tiempo(v, 600);
    ok := ok and hacer_caer(ab) is not null;
  when 'falsificador' then
    update jugadores set rol = 'falsificador' where id = b;
    perform killer.usar_habilidad(b);
    ok := (select mision is null from objetivos where id = ab) and not exists (select 1 from noticias where jugador = a and texto like '%' || nombre(b) || '%');
    perform killer.pasar_tiempo(v, 300);
    ok := ok and (select mision is not null from objetivos where id = ab);
    pasa := nombre(a) || ' se queda sin misión y recibe otra a los 5 minutos';
  when 'confidente' then
    update jugadores set rol = 'confidente' where id = a;
    perform killer.usar_habilidad(a, d);
    pasa := killer.estado_jugador(a) -> 'pistas' -> 0 ->> 'texto';
    ok := pasa like nombre(d) || ' es %';
    begin perform killer.usar_habilidad(a, c); ok := false; exception when raise_exception then ok := ok and sqlerrm like 'Ya has usado%'; end;
  when 'nota_anonima' then
    update jugadores set rol = 'anonimo' where id = a;
    perform killer.usar_habilidad(a, null, 'Sé lo de las croquetas');
    ok := not exists (select 1 from noticias where partida = v and texto like '%croquetas%');
    perform killer.resolver_solicitud((select id from solicitudes where partida = v), true);
    select texto into pasa from noticias where partida = v and texto like '%croquetas%';
    ok := ok and pasa not like '%' || nombre(a) || '%';
  when 'prueba_bien' then
    select codigo into t from estaciones where partida = v and prueba = 'coartada';
    perform killer.abrir_prueba(t, a);
    select respuestas[1] into t2 from pruebas_variantes w join respuestas s on s.variante = w.variante where w.prueba = 'coartada' and s.jugador = a;
    ok := (killer.responder_prueba(t, upper(t2), a) ->> 'ok')::boolean;
    ok := ok and (select sum(cantidad) from puntos where jugador = a) = 1;
    r := killer.estado_jugador(a);
    pasa := nombre(a) || ' recibe: ' || (r -> 'pistas' -> 0 ->> 'texto');
    ok := ok and jsonb_array_length(r -> 'pistas') = 1 and killer.abrir_prueba(t, a) ->> 'estado' = 'superada';
    begin perform killer.responder_prueba(t, t2, a); ok := false; exception when raise_exception then null; end;
  when 'prueba_mal' then
    select codigo into t from estaciones where partida = v and prueba = 'maleta';
    perform killer.abrir_prueba(t, a);
    ok := jsonb_array_length(killer.mirar_maleta(t, a)) = 8;
    begin perform killer.mirar_maleta(t, a); ok := false; exception when raise_exception then null; end;
    r := killer.responder_prueba(t, 'nada de eso', a);
    pasa := r ->> 'motivo';
    ok := ok and not (r ->> 'ok')::boolean and killer.abrir_prueba(t, a) ->> 'estado' = 'espera';
    perform killer.pasar_tiempo(v, 120);
    ok := ok and killer.abrir_prueba(t, a) ->> 'estado' = 'abierta' and jsonb_array_length(killer.mirar_maleta(t, a)) = 8;
  when 'prueba_cerrada' then
    update jugadores set rol = 'saboteador' where id = c;
    select codigo, id into t, x from estaciones where partida = v and prueba = 'telegrama';
    perform killer.usar_habilidad(c, x);
    ok := killer.abrir_prueba(t, a) ->> 'estado' = 'cerrada';
    begin perform killer.responder_prueba(t, 'hola', a); ok := false; exception when raise_exception then pasa := sqlerrm; end;
    perform killer.pasar_tiempo(v, 300);
    ok := ok and killer.abrir_prueba(t, a) ->> 'estado' = 'abierta';
  when 'rumor' then
    select codigo into t from estaciones where partida = v and prueba = 'rumor';
    perform killer.abrir_prueba(t, a);
    perform killer.responder_prueba(t, nombre(b) || ' y ' || nombre(c), a);
    ok := not exists (select 1 from puntos where jugador = a) and killer.abrir_prueba(t, a) ->> 'estado' = 'enviada';
    select texto into pasa from solicitudes where partida = v;
    perform killer.resolver_solicitud((select id from solicitudes where partida = v), true);
    ok := ok and (select sum(cantidad) from puntos where jugador = a) = 1;
  when 'testigo' then
    perform killer.resolver_baja(hacer_caer(ab), true);
    r := killer.estado_jugador(b) -> 'tareas';
    ok := jsonb_array_length(r) = 4;
    perform killer.entregar_tarea(b, (y ->> 'id')::uuid, 'La gala', c) from jsonb_array_elements(r) y;
    ok := ok and (select count(*) from puntos where jugador = b) = 2;
    perform killer.resolver_solicitud(id, true) from solicitudes where partida = v;
    ok := ok and (select count(*) from puntos where jugador = b) = 4
      and not exists (select 1 from jsonb_array_elements(killer.estado_jugador(d) -> 'noticias') y where y ->> 'texto' like 'Desde la grada%');
    begin perform killer.mostrar_codigo(b); ok := false; exception when raise_exception then pasa := nombre(b) || ' suma 4 puntos desde fuera'; end;
  when 'amnistia' then
    perform killer.lanzar_aviso(v, 'amnistia');
    begin perform hacer_caer(ab); exception when raise_exception then pasa := sqlerrm; end;
    ok := pasa like 'Hay amnistía%';
    perform killer.pasar_tiempo(v, 600);
    ok := ok and hacer_caer(ab) is not null;
  when 'sin_esperas' then
    perform killer.lanzar_aviso(v, 'sin_esperas');
    perform killer.resolver_baja(hacer_caer(ab), true);
    ok := hacer_caer((select id from objetivos where cazador = a and estado = 'vigente')) is not null;
    pasa := nombre(a) || ' elimina a ' || nombre(b) || ' y a ' || nombre(c) || ' sin esperar';
  end case;

  delete from partidas where id = v;
  return jsonb_build_object('ok', coalesce(ok, false), 'pasa', pasa);
end $$;

reset search_path;
revoke execute on all functions in schema killer_privado from public, authenticated;
revoke execute on all functions in schema killer from public;
grant execute on all functions in schema killer to authenticated;
commit;
select 'Actualizado' as resultado, count(*) as funciones from pg_proc p join pg_namespace n on n.oid = p.pronamespace where n.nspname like 'killer%';
