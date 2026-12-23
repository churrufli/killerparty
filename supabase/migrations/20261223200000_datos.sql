-- Killer Party. Datos del juego.
--
-- killer: solo funciones. Es lo único que ve la app.
-- killer_privado: todas las tablas y las piezas internas. No se expone en la API.
--
-- Todos los tiempos del juego son segundos del reloj de la partida, no hora real.

create schema killer;
create schema killer_privado;
set search_path = killer_privado;

-- Quién puede crear partidas. Se rellena a mano.
create table directores (
  usuario uuid primary key references auth.users (id) on delete cascade
);

create table partidas (
  id uuid primary key default gen_random_uuid(),
  director uuid not null references auth.users (id) on delete cascade,
  nombre text not null check (length(nombre) between 1 and 60),
  modo text not null check (modo in ('normal', 'rapido')),
  es_prueba boolean not null default false,
  fase text not null default 'registro'
    check (fase in ('registro', 'repartida', 'tregua', 'caza', 'final')),
  pausada boolean not null default false,
  material text[] not null default '{}'
    check (material <@ array['papel', 'servilletas', 'cocina', 'aperitivos']),
  tregua_fin int,
  -- Reloj propio: base acumulada y, si está en marcha, desde cuándo cuenta.
  reloj_base double precision not null default 0,
  reloj_desde timestamptz,
  velocidad numeric not null default 1 check (velocidad between 0 and 60),
  creada timestamptz not null default now()
);
create index on partidas (director);

create table jugadores (
  id uuid primary key default gen_random_uuid(),
  partida uuid not null references partidas (id) on delete cascade,
  usuario uuid references auth.users (id) on delete set null,
  nombre text not null check (length(nombre) between 1 and 30),
  alias text,
  -- pendiente: le han eliminado y falta que el director lo confirme.
  estado text not null default 'vivo'
    check (estado in ('vivo', 'pendiente', 'testigo', 'retirado')),
  acusaciones int not null default 3 check (acusaciones >= 0),
  descanso_hasta int not null default 0,
  acepto_contrato timestamptz
);
create unique index on jugadores (partida, lower(nombre));
create index on jugadores (usuario);

create table accesos (
  jugador uuid primary key references jugadores (id) on delete cascade,
  huella_qr bytea not null unique,
  huella_pin text,
  fallos int not null default 0,
  bloqueado_hasta timestamptz
);

create table zonas (
  id uuid primary key default gen_random_uuid(),
  partida uuid not null references partidas (id) on delete cascade,
  nombre text not null check (length(nombre) between 1 and 40),
  jugable boolean not null default true
);
create index on zonas (partida);

create table catalogo (
  id int primary key,
  tipo text not null check (tipo in ('mision', 'encargo')),
  texto text not null,
  excusa text,
  puntos int not null check (puntos between 1 and 4),
  material text
);

-- Misiones ya usadas esta noche o retiradas por el director.
create table catalogo_partida (
  partida uuid references partidas (id) on delete cascade,
  mision int references catalogo (id),
  usada boolean not null default false,
  quitada boolean not null default false,
  primary key (partida, mision)
);

create table objetivos (
  id uuid primary key default gen_random_uuid(),
  partida uuid not null references partidas (id) on delete cascade,
  cazador uuid not null references jugadores (id) on delete cascade,
  presa uuid not null references jugadores (id) on delete cascade,
  origen text not null check (origen in ('reparto', 'herencia', 'contra')),
  -- Sin misión: llegará cuando el reloj alcance mision_desde.
  mision int references catalogo (id),
  mision_desde int not null default 0,
  caduca int,
  estado text not null default 'vigente'
    check (estado in ('vigente', 'cumplido', 'heredado', 'cerrado')),
  check (cazador <> presa)
);
-- El círculo no se puede romper: un solo cazador y una sola presa por jugador.
create unique index un_objetivo on objetivos (cazador) where estado = 'vigente' and origen <> 'contra';
create unique index un_cazador on objetivos (presa) where estado = 'vigente' and origen <> 'contra';
create index on objetivos (partida, estado);

create table encargos (
  id uuid primary key default gen_random_uuid(),
  jugador uuid not null references jugadores (id) on delete cascade,
  mision int not null references catalogo (id),
  con uuid references jugadores (id) on delete set null,
  hecho_en int
);
create index on encargos (jugador);

create table codigos (
  jugador uuid primary key references jugadores (id) on delete cascade,
  codigo text not null,
  caduca int not null,
  fallos int not null default 0
);

create table bajas (
  id uuid primary key default gen_random_uuid(),
  partida uuid not null references partidas (id) on delete cascade,
  objetivo uuid not null references objetivos (id) on delete cascade,
  asesino uuid not null references jugadores (id) on delete cascade,
  victima uuid not null references jugadores (id) on delete cascade,
  mision int not null references catalogo (id),
  zona uuid references zonas (id) on delete set null,
  de_acuerdo boolean,
  estado text not null default 'pendiente'
    check (estado in ('pendiente', 'confirmada', 'anulada')),
  pedida_en int not null,
  resuelta_en int
);
create index on bajas (partida, estado);
create unique index una_baja_pendiente on bajas (victima) where estado = 'pendiente';

create table puntos (
  id bigint generated always as identity primary key,
  jugador uuid not null references jugadores (id) on delete cascade,
  cantidad int not null,
  motivo text not null,
  en int not null
);
create index on puntos (jugador);

-- Sin jugador, la lee todo el mundo. Con jugador, solo esa persona.
create table noticias (
  id bigint generated always as identity primary key,
  partida uuid not null references partidas (id) on delete cascade,
  jugador uuid references jugadores (id) on delete cascade,
  texto text not null check (length(texto) between 1 and 280),
  en int not null
);
create index on noticias (partida, id desc);

create table registro (
  id bigint generated always as identity primary key,
  partida uuid not null references partidas (id) on delete cascade,
  texto text not null,
  en int not null
);
create index on registro (partida, id desc);

-- Nadie lee ni escribe tablas directamente: RLS activada y ninguna regla que abra paso.
do $$
declare t text;
begin
  for t in select tablename from pg_tables where schemaname = 'killer_privado' loop
    execute format('alter table killer_privado.%I enable row level security', t);
  end loop;
end $$;
revoke all on schema killer_privado from public;
revoke all on all tables in schema killer_privado from public;
reset search_path;
