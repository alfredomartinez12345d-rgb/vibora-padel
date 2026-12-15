-- ============================================================================
-- Fantasy Víbora · MODO MÁNAGER (ligas con amigos, sobre, mercado y cláusulas)
-- Cómo instalarlo: Supabase → SQL Editor → New query → pegar TODO esto → Run.
-- Se puede volver a ejecutar sin perder datos. Necesita la tabla «perfiles»
-- del fantasy anterior (supabase/fantasy.sql), que ya está instalada.
--
-- Reglas:
--   · Ligas de hasta 15 mánagers (si se llena, el mismo enlace lleva a otra de su grupo): solo chicos (M), solo chicas (F) o mixta (X).
--   · Cada jugador solo puede ser de un mánager dentro de la liga.
--   · Al entrar, un sobre con 4 jugadores (2 de relleno, 1 bueno del 21 al 40
--     y 1 estrella; el top 6 sale muy poco) que vale entre 45 y 60 M, y 100 M para fichar.
--   · Plantilla de 6 como máximo; se alinean 4: 2 revés + 2 drive (y en mixta,
--     2 chicos + 2 chicas), con una Pala de Oro que puntúa doble.
--   · Mercado diario de 8 jugadores libres; cierra cada día a la hora en que se
--     creó la liga (hora de Madrid). Pujas ciegas; gana la más alta.
--   · Cláusulas (si la liga las tiene): se pueden pagar para quedarse un
--     jugador de otro al momento; el dueño puede blindarlas.
--   · Cuando empieza un torneo Premier se congelan las alineaciones (GitHub);
--     al acabar se cobran 0,2 M por punto. Si empiezas en negativo, 0 puntos.
--     Los Major puntúan doble.
--   · MODO FINALS (select m_finals_arrancar(true)): todas las ligas pasan a ser mixtas, de 15 mánagers
--     como máximo, con 1 chico + 1 chica de los 32 jugadores del Finals (sin revés ni drive). Sobre de
--     1 jugador y caja que lo compensa (120 M entre los dos). Fichar a alguien del mismo sexo que uno
--     tuyo (puja, cláusula u oferta) vende el tuyo a la liga por su valor y vuelve al mercado.
--   · Lo que pongas en venta recibe cada día una oferta de la liga (valor ± 10 %).
-- Los valores, el bloqueo y los puntos los escribe GitHub con la clave
-- service_role; los usuarios solo actúan a través de las funciones m_*.
-- ============================================================================

-- --- Tablas ------------------------------------------------------------------
create table if not exists public.m_jugadores (
  id          int primary key,
  nombre      text not null,
  corto       text,
  genero      char(1) not null check (genero in ('M', 'F')),
  lado        char(1) check (lado in ('R', 'D')),
  rank        int,
  valor       numeric(5,1) not null check (valor > 0),
  actualizado timestamptz not null default now()
);

create table if not exists public.m_estado (
  id            int primary key default 1 check (id = 1),
  bloqueado     boolean not null default false,
  torneo        int,
  torneo_nombre text,
  actualizado   timestamptz not null default now()
);
insert into public.m_estado (id) values (1) on conflict do nothing;

create table if not exists public.m_torneos (
  id      int primary key,
  nombre  text not null,
  inicio  timestamptz not null default now(),
  pagado  boolean not null default false
);

create table if not exists public.m_puntos (
  torneo   int not null,
  jugador  int not null,
  puntos   numeric(5,1) not null,
  detalle  jsonb,
  primary key (torneo, jugador)
);

create table if not exists public.m_ligas (
  id         uuid primary key default gen_random_uuid(),
  nombre     text not null check (char_length(nombre) between 3 and 30),
  codigo     text not null unique,
  genero     char(1) not null check (genero in ('M', 'F', 'X')),
  clausulas  boolean not null default true,
  hora       time not null,
  cierre     timestamptz not null,
  mercado    int[] not null default '{}',
  creador    uuid references public.perfiles on delete set null,
  creada     timestamptz not null default now()
);

create table if not exists public.m_miembros (
  liga         uuid not null references public.m_ligas on delete cascade,
  user_id      uuid not null references public.perfiles on delete cascade,
  caja         numeric(6,1) not null,
  sobre        int[] not null default '{}',
  sobre_visto  boolean not null default false,
  clausulazo   date,
  unido        timestamptz not null default now(),
  primary key (liga, user_id)
);

create table if not exists public.m_plantilla (
  liga       uuid not null,
  jugador    int not null references public.m_jugadores,
  user_id    uuid not null,
  precio     numeric(6,1) not null,
  clausula   numeric(6,1) not null,
  protegido  timestamptz not null default now(),
  venta      numeric(6,1),
  desde      timestamptz not null default now(),
  primary key (liga, jugador),
  foreign key (liga, user_id) references public.m_miembros on delete cascade
);
create index if not exists m_plantilla_user on public.m_plantilla (liga, user_id);

create table if not exists public.m_alineacion (
  liga       uuid not null,
  user_id    uuid not null,
  jugadores  int[] not null default '{}',
  capitan    int,
  primary key (liga, user_id),
  foreign key (liga, user_id) references public.m_miembros on delete cascade
);

create table if not exists public.m_pujas (
  liga      uuid not null,
  user_id   uuid not null,
  jugador   int not null,
  cantidad  numeric(6,1) not null check (cantidad > 0),
  creada    timestamptz not null default now(),
  primary key (liga, user_id, jugador),
  foreign key (liga, user_id) references public.m_miembros on delete cascade
);

create table if not exists public.m_fotos (
  liga       uuid not null,
  user_id    uuid not null,
  torneo     int not null,
  jugadores  int[] not null,
  capitan    int,
  negativo   boolean not null default false,
  primary key (liga, user_id, torneo),
  foreign key (liga, user_id) references public.m_miembros on delete cascade
);

create table if not exists public.m_actividad (
  id        bigserial primary key,
  liga      uuid not null references public.m_ligas on delete cascade,
  cuando    timestamptz not null default now(),
  tipo      text not null,
  quien     uuid,
  otro      uuid,
  jugador   int,
  cantidad  numeric(6,1)
);
create index if not exists m_actividad_liga on public.m_actividad (liga, cuando desc);

-- Valor de referencia: el que tenía al acabar el último torneo (entre torneos cambia como mucho un 10 %)
alter table public.m_jugadores add column if not exists ref numeric(5,1);
alter table public.m_jugadores add column if not exists ref_torneo int;

-- Avisos al móvil (OneSignal): configuración y control para no repetir avisos
alter table public.m_ligas  add column if not exists aviso10 timestamptz;          -- último «cierra en 10 min» enviado
alter table public.m_ligas  add column if not exists publica boolean not null default false;   -- liga pública (sin dueño, entra cualquiera)
alter table public.m_miembros add column if not exists visto timestamptz;            -- última vez que abrió la liga
-- A quién ya se le ha recordado que no tiene liga (solo una vez)
create table if not exists public.m_recordado (
  user_id uuid primary key references public.perfiles on delete cascade,
  cuando  timestamptz not null default now()
);

-- Jugadores que sigue cada mánager en cada liga (⭐): aviso cuando salen al mercado o su dueño los pone en venta
create table if not exists public.m_seguidos (
  liga    uuid not null references public.m_ligas on delete cascade,
  user_id uuid not null references public.perfiles on delete cascade,
  jugador int not null,
  creado  timestamptz not null default now(),
  primary key (liga, user_id, jugador)
);

-- Chat: el de la liga (para = null) y los privados entre dos mánagers de la misma liga
create table if not exists public.m_mensajes (
  id      bigserial primary key,
  liga    uuid not null references public.m_ligas on delete cascade,
  de      uuid not null references public.perfiles on delete cascade,
  para    uuid references public.perfiles on delete cascade,
  texto   text not null check (char_length(texto) between 1 and 500),
  creado  timestamptz not null default now(),
  borrado boolean not null default false
);
create index if not exists m_mensajes_liga on public.m_mensajes (liga, id desc);
create index if not exists m_mensajes_para on public.m_mensajes (para, liga, id desc);
-- Hasta qué mensaje ha leído cada uno en cada conversación (canal = 'liga' o el id del otro mánager)
create table if not exists public.m_chat_leido (
  liga    uuid not null references public.m_ligas on delete cascade,
  user_id uuid not null references public.perfiles on delete cascade,
  canal   text not null,
  ultimo  bigint not null default 0,
  aviso   timestamptz,          -- último aviso al móvil por esta conversación (como mucho uno cada 5 min)
  primary key (liga, user_id, canal)
);
-- Bloqueos: quien bloquea no ve los mensajes del bloqueado y este no le puede escribir por privado
create table if not exists public.m_chat_bloqueos (
  user_id   uuid not null references public.perfiles on delete cascade,
  bloqueado uuid not null references public.perfiles on delete cascade,
  creado    timestamptz not null default now(),
  primary key (user_id, bloqueado)
);
-- Denuncias (se revisan en Supabase: select * from m_chat_denuncias)
create table if not exists public.m_chat_denuncias (
  id      bigserial primary key,
  mensaje bigint not null references public.m_mensajes on delete cascade,
  quien   uuid not null references public.perfiles on delete cascade,
  creada  timestamptz not null default now(),
  unique (mensaje, quien)
);
alter table public.m_estado add column if not exists proximo int;                  -- próximo torneo Premier (lo pone GitHub)
alter table public.m_estado add column if not exists proximo_nombre text;
alter table public.m_estado add column if not exists proximo_bloqueo timestamptz;  -- cuándo se congelan las alineaciones
alter table public.m_estado add column if not exists aviso_bloqueo int;            -- torneo del que ya se avisó
create table if not exists public.m_excepciones_liga (     -- excepción para una liga: sus mánagers pueden alinear en ella hasta «hasta»
  liga  uuid primary key references public.m_ligas on delete cascade,
  hasta timestamptz not null
);
create table if not exists public.m_excepciones (          -- excepción para un solo mánager: puede alinear hasta «hasta»
  user_id uuid primary key references public.perfiles on delete cascade,
  hasta   timestamptz not null
);
alter table public.perfiles add column if not exists foto_v bigint;
-- Aceptación de los términos de uso y la privacidad al crear la cuenta (versión y momento)
alter table public.perfiles add column if not exists terminos text;
alter table public.perfiles add column if not exists terminos_en timestamptz;   -- foto de perfil: versión (la imagen está en Storage, avatares/<id>.jpg)
-- Denuncias de fotos de perfil (se revisan en Supabase: select * from m_foto_denuncias)
create table if not exists public.m_foto_denuncias (
  user_id uuid not null references public.perfiles on delete cascade,
  quien   uuid not null references public.perfiles on delete cascade,
  creada  timestamptz not null default now(),
  primary key (user_id, quien)
);
alter table public.m_estado add column if not exists abierto_hasta timestamptz;    -- excepción: con el torneo empezado, se puede alinear y negociar hasta esta hora
create table if not exists public.m_config (clave text primary key, valor text);
create table if not exists public.m_avisos (user_id uuid primary key references public.perfiles on delete cascade, activo boolean not null default true);
insert into public.m_config values ('onesignal_app', '6f1f07fb-b432-4b84-9fb0-3367f1be7e51'),
  ('app_url', 'https://alfredomartinez12345d-rgb.github.io/vibora-padel/') on conflict (clave) do nothing;

create table if not exists public.m_ofertas (
  id        bigserial primary key,
  liga      uuid not null references public.m_ligas on delete cascade,
  de        uuid not null,
  para      uuid not null,
  jugador   int not null,
  cantidad  numeric(6,1) not null check (cantidad > 0),
  estado    text not null default 'pendiente' check (estado in ('pendiente', 'aceptada', 'rechazada', 'cancelada')),
  creada    timestamptz not null default now(),
  resuelta  timestamptz
);
create index if not exists m_ofertas_liga on public.m_ofertas (liga, estado);
-- Las ofertas de la propia liga (por lo que está en venta) no tienen «de»
alter table public.m_ofertas alter column de drop not null;

-- Modo Finals: formato de cada liga, desde cuándo cuenta su clasificación y quién juega el Finals
alter table public.m_ligas add column if not exists formato text not null default 'normal';   -- 'normal' o 'finals'
alter table public.m_ligas add column if not exists desde timestamptz;
alter table public.m_ligas add column if not exists madre uuid references public.m_ligas on delete set null;  -- Finals: liga de la que salió al dividirse (mismo grupo)                       -- la clasificación cuenta los torneos desde aquí (null = todos)
alter table public.m_jugadores add column if not exists finals boolean not null default false;  -- juega el Finals (lo pone GitHub o m_finals_jugadores)

-- --- Reglas en un solo sitio ---------------------------------------------------
create or replace function public.m_cfg(k text) returns numeric
language sql immutable as $$
  select case k
    when 'patrimonio' then 150      -- (antiguo) valor del sobre + caja al entrar
    when 'caja_min'   then 10       -- (antiguo) caja mínima al entrar
    when 'caja_ini'   then 100      -- dinero para fichar al entrar
    when 'inactivo_dias' then 100   -- días sin entrar para salir de una liga pública (21; en pausa hasta el lanzamiento en las tiendas)
    when 'sobre_min'  then 45       -- valor mínimo del sobre inicial
    when 'sobre_max'  then 60       -- valor máximo del sobre inicial
    when 'liga_oferta' then 0.10    -- la liga ofrece por lo que está en venta: valor ± 10 %
    when 'plantilla'  then 6        -- jugadores como máximo
    when 'miembros'   then 15       -- mánagers por liga (antes 58; desde el Finals de 2026, siempre 15)
    when 'mercado'    then 8        -- jugadores libres en el mercado diario
    when 'credito'    then 0.2      -- se puede pujar hasta caja + 20 % de la plantilla
    when 'clausula'   then 1.25     -- cláusula inicial = 1,25 × lo pagado
    when 'blindaje'   then 1.5      -- se puede blindar hasta 1,5 × el valor
    when 'proteccion' then 7        -- días sin poder pagar su cláusula tras ficharlo (o tras el sobre)
    when 'venganza'   then 7        -- días sin poder recuperar a quien te clausularon
    when 'por_punto'  then 0.2      -- millones por punto al acabar cada torneo
    when 'top'        then 100      -- solo se fichan jugadores del top 100 de su ranking
    when 'oferta_h'   then 48       -- horas que dura una oferta entre amigos
    when 'fin_patrimonio' then 120  -- Finals: valor del jugador del sobre + caja al entrar
    when 'fin_plantilla'  then 2    -- Finals: 1 chico + 1 chica
    when 'fin_miembros'   then 15   -- Finals: mánagers por liga (32 jugadores: 30 en equipos y 2 libres)
    when 'fin_mercado'    then 3    -- Finals: chicos (y chicas) que salen cada día al mercado
    when 'fin_proteccion' then 2    -- Finals: días sin poder pagar su cláusula tras ficharlo (o tras el sobre)
    when 'fin_margen_h'   then 24   -- Finals: los clausulazos cierran estas horas antes del bloqueo (margen para fichar otro)
  end
$$;

-- Modo del juego para las ligas nuevas ('normal' o 'finals') y formato de cada liga
create or replace function public.m_modo() returns text
language sql stable security definer set search_path = public as $$
  select coalesce((select valor from m_config where clave = 'modo'), 'normal') $$;
create or replace function public.m_fin(p_liga uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((select formato = 'finals' from m_ligas where id = p_liga), false) $$;
-- La regla que toca según el formato de la liga (plantilla, miembros, proteccion)
create or replace function public.m_tope(p_liga uuid, k text) returns numeric
language sql stable security definer set search_path = public as $$
  select case when m_fin(p_liga) and k in ('plantilla', 'miembros', 'proteccion') then m_cfg('fin_' || k) else m_cfg(k) end $$;

-- --- Ayudantes -------------------------------------------------------------------
create or replace function public.m_bloqueado() returns boolean
language sql stable as $$
  select coalesce((select bloqueado and not coalesce(abierto_hasta > now(), false) from public.m_estado where id = 1), false) $$;

create or replace function public.m_soy(p_liga uuid) returns void
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Entra en el fantasy primero.'; end if;
  if not exists (select 1 from m_miembros where liga = p_liga and user_id = auth.uid()) then
    raise exception 'No estás en esta liga.';
  end if;
end $$;

create or replace function public.m_valor_plantilla(p_liga uuid, p_user uuid) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce(sum(j.valor), 0) from m_plantilla p join m_jugadores j on j.id = p.jugador
  where p.liga = p_liga and p.user_id = p_user
$$;

create or replace function public.m_quitar_de_alineacion(p_liga uuid, p_user uuid, p_jugador int) returns void
language sql security definer set search_path = public as $$
  update m_alineacion set jugadores = array_remove(jugadores, p_jugador),
         capitan = case when capitan = p_jugador then null else capitan end
  where liga = p_liga and user_id = p_user
$$;

create or replace function public.m_log(p_liga uuid, p_tipo text, p_quien uuid, p_otro uuid, p_jugador int, p_cantidad numeric)
returns void language sql security definer set search_path = public as $$
  insert into m_actividad (liga, tipo, quien, otro, jugador, cantidad) values (p_liga, p_tipo, p_quien, p_otro, p_jugador, p_cantidad)
$$;

-- Aviso al móvil (OneSignal) a unos usuarios. Nunca rompe la acción que lo llama:
-- si falta la clave (Vault: onesignal_rest_key) o la extensión pg_net, no hace nada.
create or replace function public.m_push(p_users uuid[], p_titulo text, p_texto text) returns void
language plpgsql security definer set search_path = public as $$
declare v_app text; v_url text; v_key text;
begin
  -- solo a quien ha activado los avisos del fantasy en la app
  p_users := array(select x from unnest(p_users) x where exists (select 1 from m_avisos a where a.user_id = x and a.activo));
  if coalesce(array_length(p_users, 1), 0) = 0 then return; end if;
  select c.valor into v_app from m_config c where c.clave = 'onesignal_app';
  select c.valor into v_url from m_config c where c.clave = 'app_url';
  if v_app is null then return; end if;
  execute 'select decrypted_secret from vault.decrypted_secrets where name = $1 limit 1' into v_key using 'onesignal_rest_key';
  if v_key is null or trim(v_key) = '' then return; end if;
  execute 'select net.http_post(url := $1, body := $2, headers := $3)'
    using 'https://api.onesignal.com/notifications?c=push',
          jsonb_build_object('app_id', v_app, 'target_channel', 'push',
            'include_aliases', jsonb_build_object('external_id', to_jsonb(p_users::text[])),
            'headings', jsonb_build_object('en', p_titulo, 'es', p_titulo),
            'contents', jsonb_build_object('en', p_texto, 'es', p_texto),
            'web_url', coalesce(v_url, '') || '#fantasy', 'data', jsonb_build_object('ruta', '#fantasy')),   -- web_url: en la app nativa no abre el navegador
          jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Key ' || trim(both E' \n\r\t' from v_key));
exception when others then
  null;   -- un aviso que falla nunca rompe la jugada
end $$;

-- App nativa (App Store / Google Play): el móvil manda su token de avisos (APNs en iPhone, FCM en Android)
-- y aquí se apunta en OneSignal con el id del mánager como external_id, el mismo que usan los avisos de la web.
create table if not exists public.m_movil (
  user_id uuid not null references auth.users on delete cascade,
  token text not null,
  tipo text not null check (tipo in ('ios', 'android')),
  creado timestamptz not null default now(),
  primary key (user_id, token));
alter table public.m_movil enable row level security;
create or replace function public.m_push_movil(p_token text, p_tipo text) returns void
language plpgsql security definer set search_path = public as $$
declare yo uuid := auth.uid(); v_app text; v_key text;
begin
  if yo is null then raise exception 'Entra en tu cuenta para activar los avisos.'; end if;
  if p_tipo not in ('ios', 'android') or coalesce(length(p_token), 0) not between 20 and 4096 then raise exception 'Token no válido.'; end if;
  insert into m_movil (user_id, token, tipo) values (yo, p_token, p_tipo) on conflict (user_id, token) do update set creado = now();
  insert into m_avisos (user_id, activo) values (yo, true) on conflict (user_id) do update set activo = true;
  begin   -- si OneSignal o la clave fallan, el móvil queda apuntado igual y se reintenta al abrir la app
  select c.valor into v_app from m_config c where c.clave = 'onesignal_app';
  execute 'select decrypted_secret from vault.decrypted_secrets where name = $1 limit 1' into v_key using 'onesignal_rest_key';
  if v_app is null or v_key is null then return; end if;
  perform net.http_post(
    url := 'https://api.onesignal.com/apps/' || v_app || '/users',
    body := jsonb_build_object('identity', jsonb_build_object('external_id', yo::text),
              'subscriptions', jsonb_build_array(jsonb_build_object('type', case p_tipo when 'ios' then 'iOSPush' else 'AndroidPush' end,
                                                                     'token', p_token, 'enabled', true))),
    headers := jsonb_build_object('Content-Type', 'application/json', 'Authorization', 'Key ' || trim(both E' \n\r\t' from v_key)));
  exception when others then null;
  end;
end $$;
revoke execute on function public.m_push_movil(text, text) from public, anon;
grant execute on function public.m_push_movil(text, text) to authenticated;

create or replace function public.m_fmt(x numeric) returns text
language sql immutable as $$
  select case when round(x, 1) = trunc(round(x, 1)) then trunc(round(x, 1))::text else replace(round(x, 1)::text, '.', ',') end || ' M' $$;
create or replace function public.m_jn(p_jugador int) returns text
language sql stable security definer set search_path = public as $$ select coalesce(corto, nombre, 'un jugador') from m_jugadores where id = p_jugador $$;
create or replace function public.m_un(p_user uuid) returns text
language sql stable security definer set search_path = public as $$ select coalesce((select nombre from perfiles where id = p_user), 'Alguien') $$;

-- Jugadores que se pueden fichar en una liga (libres, del género de la liga y con lado; en el Finals, los 32 que lo juegan)
create or replace function public.m_libres(p_liga uuid) returns setof public.m_jugadores
language sql stable security definer set search_path = public as $$
  select j.* from m_jugadores j, m_ligas l
  where l.id = p_liga
    and case when l.formato = 'finals' then j.finals
             else j.lado is not null and (l.genero = 'X' or j.genero = l.genero)
               -- solo el top 100 de cada ranking; en ligas de más de 16 mánagers entran todos para que haya jugadores para todos
               and (coalesce(j.rank, 999) <= m_cfg('top') or (select count(*) from m_miembros m where m.liga = p_liga) > 16) end
    and not exists (select 1 from m_plantilla p where p.liga = p_liga and p.jugador = j.id)
$$;

-- Escoge un jugador libre al azar (con peso) según rango, género y lado
create or replace function public.m_escoger(p_liga uuid, p_rmin int, p_rmax int, p_genero char, p_lado char, p_excluir int[])
returns int language sql volatile security definer set search_path = public as $$
  select id from m_libres(p_liga)
  where coalesce(rank, 999) between p_rmin and p_rmax
    and (p_genero is null or genero = p_genero) and (p_lado is null or lado = p_lado)
    and not (id = any(coalesce(p_excluir, '{}')))
    -- los del mercado de hoy no salen en sobres (en el Finals están todos los libres en el mercado: ahí sí)
    and (m_fin(p_liga) or not (id = any(coalesce((select mercado from m_ligas where id = p_liga), '{}'))))
  order by -ln(greatest(random(), 1e-9)) /
           case when p_rmax <= 20 then case when rank <= 4 then 0.1 when rank <= 6 then 0.4 else 1 end else 1 end
  limit 1
$$;

-- Nuevo mercado: 8 jugadores libres al azar (en el Finals, todos los libres)
create or replace function public.m_nuevo_mercado(p_liga uuid) returns void
language sql security definer set search_path = public as $$
  update m_ligas set mercado = case when m_fin(p_liga) then
    -- Finals: cada día unos pocos chicos y chicas al azar (y siguen los que ya tienen pujas, para no anularlas)
    coalesce((select array_agg(id) from (
      (select l.id from m_libres(p_liga) l join m_jugadores j on j.id = l.id where j.genero = 'M' order by random() limit m_cfg('fin_mercado')::int)
      union
      (select l.id from m_libres(p_liga) l join m_jugadores j on j.id = l.id where j.genero = 'F' order by random() limit m_cfg('fin_mercado')::int)
      union
      select distinct pu.jugador from m_pujas pu where pu.liga = p_liga
        and not exists (select 1 from m_plantilla p where p.liga = p_liga and p.jugador = pu.jugador)) x), '{}')
  else coalesce((
    select array_agg(id) from (select id from m_libres(p_liga) order by random() limit m_cfg('mercado')::int) x), '{}') end
  where id = p_liga
$$;

-- Finals: alineación = toda la plantilla (1 chico + 1 chica); la Pala de Oro se queda si sigue en el equipo
create or replace function public.m_fin_alinear(p_liga uuid, p_user uuid) returns void
language sql security definer set search_path = public as $$
  insert into m_alineacion (liga, user_id, jugadores, capitan)
    select p_liga, p_user, coalesce(array_agg(p.jugador order by j.genero desc), '{}'),
           coalesce(max(a.capitan) filter (where p.jugador = a.capitan), (array_agg(p.jugador order by j.valor desc))[1])
    from m_plantilla p join m_jugadores j on j.id = p.jugador
    left join m_alineacion a on a.liga = p.liga and a.user_id = p.user_id
    where p.liga = p_liga and p.user_id = p_user
  on conflict (liga, user_id) do update set jugadores = excluded.jugadores, capitan = excluded.capitan
$$;

-- Finals: si el mánager ya tiene un jugador de ese sexo (que no sea p_excepto), se vende a la liga por su valor
-- y vuelve a quedar libre (y al mercado de hoy). Devuelve el jugador soltado (o null).
create or replace function public.m_fin_soltar(p_liga uuid, p_user uuid, p_genero char, p_excepto int) returns int
language plpgsql security definer set search_path = public as $$
declare x int; v numeric;
begin
  select p.jugador, j.valor into x, v from m_plantilla p join m_jugadores j on j.id = p.jugador
    where p.liga = p_liga and p.user_id = p_user and j.genero = p_genero and p.jugador is distinct from p_excepto limit 1;
  if x is null then return null; end if;
  delete from m_plantilla where liga = p_liga and jugador = x;
  delete from m_pujas where liga = p_liga and jugador = x;
  update m_ofertas set estado = 'cancelada', resuelta = now() where liga = p_liga and jugador = x and estado = 'pendiente';
  update m_miembros set caja = caja + v where liga = p_liga and user_id = p_user;
  update m_ligas set mercado = array_append(array_remove(mercado, x), x) where id = p_liga;
  perform m_log(p_liga, 'vende', p_user, null, x, v);
  return x;
end $$;

-- Finals: valor del jugador de ese sexo que se vendería al fichar a otro (0 si no hay)
create or replace function public.m_fin_valor_sale(p_liga uuid, p_user uuid, p_genero char, p_excepto int) returns numeric
language sql stable security definer set search_path = public as $$
  select coalesce((select j.valor from m_plantilla p join m_jugadores j on j.id = p.jugador
    where p.liga = p_liga and p.user_id = p_user and j.genero = p_genero and p.jugador is distinct from p_excepto limit 1), 0) $$;

-- Finals: sobre de 1 jugador del Finals. Se reparte el sexo que menos ha salido en la liga, para que el mercado
-- quede equilibrado, y la caja compensa su valor: jugador + caja = 120 M para todos.
create or replace function public.m_dar_sobre_fin(p_liga uuid, p_user uuid) returns int[]
language plpgsql security definer set search_path = public as $$
declare g char; nm int; nf int; x int; v numeric;
begin
  select count(*) filter (where j.genero = 'M'), count(*) filter (where j.genero = 'F') into nm, nf
    from m_miembros m join m_jugadores j on j.id = m.sobre[1] where m.liga = p_liga and cardinality(m.sobre) = 1 and m.user_id <> p_user;
  g := case when nm > nf then 'F' when nf > nm then 'M' when random() < 0.5 then 'M' else 'F' end;
  x := m_escoger(p_liga, 1, 99999, g, null, null);
  if x is null then x := m_escoger(p_liga, 1, 99999, case g when 'M' then 'F' else 'M' end, null, null); end if;
  if x is null then raise exception 'Esta liga ya no tiene jugadores del Finals libres para repartir más sobres.'; end if;
  select valor into v from m_jugadores where id = x;
  delete from m_plantilla where liga = p_liga and user_id = p_user;
  insert into m_plantilla (liga, jugador, user_id, precio, clausula, protegido)
    values (p_liga, x, p_user, v, round(v * m_cfg('clausula'), 1), now() + make_interval(days => m_tope(p_liga, 'proteccion')::int));
  update m_miembros set caja = m_cfg('fin_patrimonio') - v, sobre = array[x], sobre_visto = false where liga = p_liga and user_id = p_user;
  update m_ligas set mercado = array_remove(mercado, x) where id = p_liga;
  delete from m_alineacion where liga = p_liga and user_id = p_user;
  perform m_fin_alinear(p_liga, p_user);
  return array[x];
end $$;

create or replace function public.m_quitar_uno(a char[], x char) returns char[]
language plpgsql immutable as $$
declare i int;
begin
  for i in 1..coalesce(array_length(a, 1), 0) loop
    if a[i] = x then return a[1:i-1] || a[i+1:]; end if;
  end loop;
  return a;
end $$;

-- Sobre: 4 jugadores que forman una alineación válida
create or replace function public.m_dar_sobre(p_liga uuid, p_user uuid) returns int[]
language plpgsql security definer set search_path = public as $$
declare
  g char; est int; bue int; r1 int; r2 int; ge char; gb char; le char; lb char;
  lados char[]; generos char[]; elegidos int[]; v numeric; mejor int[]; mejor_d numeric := 1e9; d numeric; intento int;
  vmin numeric := m_cfg('sobre_min'); vmax numeric := m_cfg('sobre_max');
begin
  if m_fin(p_liga) then return m_dar_sobre_fin(p_liga, p_user); end if;
  select genero into g from m_ligas where id = p_liga;
  -- Se prueban varios sobres hasta que su valor quede entre 45 y 60 M (si no, el más cercano)
  for intento in 1..40 loop
    est := m_escoger(p_liga, 1, 20, case when g = 'X' then null else g end, null, null);
    -- en ligas grandes se acaban las estrellas: entonces el mejor del sobre sale del 21-40 o de más abajo
    if est is null then est := m_escoger(p_liga, 21, 40, case when g = 'X' then null else g end, null, null); end if;
    if est is null then est := m_escoger(p_liga, 41, 999, case when g = 'X' then null else g end, null, null); end if;
    exit when est is null;
    select genero, lado into ge, le from m_jugadores where id = est;
    bue := m_escoger(p_liga, 21, 40, case when g = 'X' then (case ge when 'M' then 'F' else 'M' end) else g end, null, array[est]);
    if bue is null then bue := m_escoger(p_liga, 21, 999, case when g = 'X' then (case ge when 'M' then 'F' else 'M' end) else g end, null, array[est]); end if;
    continue when bue is null;
    select genero, lado into gb, lb from m_jugadores where id = bue;
    -- Lados y géneros que faltan para 2 revés + 2 drive (y 2 + 2 en mixta)
    lados := m_quitar_uno(m_quitar_uno(array['R','R','D','D']::char[], le), lb);
    if g = 'X' then generos := array['M','F']; else generos := array[g, g]; end if;
    if random() < 0.5 then lados := array[lados[2], lados[1]]; end if;
    elegidos := array[est, bue];
    r1 := m_escoger(p_liga, 41, 100, generos[1], lados[1], elegidos);
    if r1 is null then r1 := m_escoger(p_liga, 21, 999, generos[1], lados[1], elegidos); end if;
    continue when r1 is null;
    elegidos := elegidos || r1;
    r2 := m_escoger(p_liga, 41, 100, generos[2], lados[2], elegidos);
    if r2 is null then r2 := m_escoger(p_liga, 21, 999, generos[2], lados[2], elegidos); end if;
    continue when r2 is null;
    select sum(valor) into v from m_jugadores where id = any(array[r1, r2, bue, est]);
    d := greatest(vmin - v, v - vmax, 0);
    if d < mejor_d then mejor_d := d; mejor := array[r1, r2, bue, est]; end if;   -- orden del sobre: de peor a mejor
    exit when d = 0;
  end loop;
  if mejor is null then raise exception 'Esta liga ya no tiene jugadores libres para repartir más sobres. Las ligas solo masculinas o solo femeninas tienen menos jugadores: para ligas muy grandes, crea una liga mixta.'; end if;
  elegidos := mejor;
  -- Si el sobre vale menos de 45 M (en ligas grandes se acaban los buenos), la diferencia va a la caja
  select sum(valor) into v from m_jugadores where id = any(elegidos);
  insert into m_plantilla (liga, jugador, user_id, precio, clausula, protegido)
    select p_liga, j.id, p_user, j.valor, round(j.valor * m_cfg('clausula'), 1), now() + make_interval(days => m_cfg('proteccion')::int)
    from m_jugadores j where j.id = any(elegidos);
  update m_miembros set caja = m_cfg('caja_ini') + greatest(vmin - coalesce(v, vmin), 0), sobre = elegidos
    where liga = p_liga and user_id = p_user;
  insert into m_alineacion (liga, user_id, jugadores, capitan) values (p_liga, p_user, elegidos, elegidos[4])
    on conflict (liga, user_id) do update set jugadores = excluded.jugadores, capitan = excluded.capitan;
  return elegidos;
end $$;


-- --- Mercado: cierre diario ---------------------------------------------------------
create or replace function public.m_procesar(p_liga uuid) returns void
language plpgsql security definer set search_path = public as $$
declare
  l m_ligas; b record; hechos int[] := '{}'; cnt int; v numeric; cred numeric; vend record; val numeric; ganadas text[] := '{}'; r record;
  fin boolean := m_fin(p_liga); bg char; sale numeric := 0; genes text[] := '{}';
begin
  select * into l from m_ligas where id = p_liga for update;
  if l.id is null or now() < l.cierre then return; end if;
  -- Pujas de mayor a menor: cada jugador para la puja más alta que se pueda pagar
  for b in
    select pu.*, j.valor from m_pujas pu join m_jugadores j on j.id = pu.jugador
    where pu.liga = p_liga order by pu.cantidad desc, pu.creada
  loop
    continue when b.jugador = any(hechos);
    select * into vend from m_plantilla where liga = p_liga and jugador = b.jugador;
    if vend.jugador is not null then
      -- Solo si sigue en venta, no es suyo y llega al mínimo
      continue when vend.venta is null or vend.user_id = b.user_id or b.cantidad < vend.venta;
    else
      continue when not (b.jugador = any(l.mercado));
    end if;
    if fin then
      -- Finals: si ya tiene uno de ese sexo, se vende al ganar; y solo un fichaje por sexo cada día
      select genero into bg from m_jugadores where id = b.jugador;
      continue when (b.user_id::text || ':' || bg) = any(genes);
      sale := m_fin_valor_sale(p_liga, b.user_id, bg, b.jugador);
    else
      select count(*) into cnt from m_plantilla where liga = p_liga and user_id = b.user_id;
      continue when cnt >= m_cfg('plantilla');
    end if;
    select caja into v from m_miembros where liga = p_liga and user_id = b.user_id;
    cred := v + sale + m_cfg('credito') * m_valor_plantilla(p_liga, b.user_id);
    continue when b.cantidad > cred;
    if vend.jugador is not null then
      update m_miembros set caja = caja + b.cantidad where liga = p_liga and user_id = vend.user_id;
      perform m_quitar_de_alineacion(p_liga, vend.user_id, b.jugador);
      delete from m_plantilla where liga = p_liga and jugador = b.jugador;
      if fin then perform m_fin_alinear(p_liga, vend.user_id); end if;
      perform m_log(p_liga, 'vende', vend.user_id, b.user_id, b.jugador, b.cantidad);
      perform m_push(array[vend.user_id], '🏷️ Vendido', m_jn(b.jugador) || ' se va con ' || m_un(b.user_id) || ' por ' || m_fmt(b.cantidad) || ' en «' || l.nombre || '».');
    end if;
    insert into m_plantilla (liga, jugador, user_id, precio, clausula, protegido)
      values (p_liga, b.jugador, b.user_id, b.cantidad,
              round(greatest(b.cantidad, b.valor) * m_cfg('clausula'), 1), now() + make_interval(days => m_tope(p_liga, 'proteccion')::int));
    update m_miembros set caja = caja - b.cantidad where liga = p_liga and user_id = b.user_id;
    if fin then
      perform m_fin_soltar(p_liga, b.user_id, bg, b.jugador);
      perform m_fin_alinear(p_liga, b.user_id);
      genes := genes || (b.user_id::text || ':' || bg);
    end if;
    perform m_log(p_liga, 'ficha', b.user_id, vend.user_id, b.jugador, b.cantidad);
    perform m_push(array[b.user_id], '💰 ¡Puja ganada!', m_jn(b.jugador) || ' es tuyo por ' || m_fmt(b.cantidad) || ' en «' || l.nombre || '».');
    hechos := hechos || b.jugador;
    ganadas := ganadas || (b.user_id::text || ':' || b.jugador);
  end loop;
  -- Lo que sigue en venta recibe cada día una oferta de la propia liga: su valor ± 10 %.
  -- La de ayer caduca; el dueño la acepta o la rechaza desde el vestuario.
  update m_ofertas set estado = 'cancelada', resuelta = now() where liga = p_liga and de is null and estado = 'pendiente';
  for vend in select p.*, j.valor from m_plantilla p join m_jugadores j on j.id = p.jugador
              where p.liga = p_liga and p.venta is not null loop
    val := round(vend.valor * (1 - m_cfg('liga_oferta') + random()::numeric * 2 * m_cfg('liga_oferta')), 1);
    insert into m_ofertas (liga, de, para, jugador, cantidad) values (p_liga, null, vend.user_id, vend.jugador, greatest(val, 0.5));
    perform m_push(array[vend.user_id], '🏷️ Oferta de la liga', 'La liga te ofrece ' || m_fmt(greatest(val, 0.5)) || ' por ' || m_jn(vend.jugador) || ' en «' || l.nombre || '». Tienes hasta mañana para aceptarla.');
  end loop;
  -- Pujas perdidas: un aviso por mánager con todos los jugadores
  for r in select pu.user_id, string_agg(m_jn(pu.jugador), ', ') as js from m_pujas pu
           where pu.liga = p_liga and not ((pu.user_id::text || ':' || pu.jugador) = any(ganadas)) group by pu.user_id loop
    perform m_push(array[r.user_id], '😬 Puja perdida', 'No te has llevado a ' || r.js || ' en «' || l.nombre || '».');
  end loop;
  delete from m_pujas where liga = p_liga;
  perform m_nuevo_mercado(p_liga);
  -- ⭐ A quien sigue a alguno de los que salen hoy al mercado
  for r in select s.user_id, string_agg(m_jn(s.jugador), ', ') as js from m_seguidos s join m_ligas lg on lg.id = s.liga
           where s.liga = p_liga and s.jugador = any(lg.mercado) group by s.user_id loop
    perform m_push(array[r.user_id], '⭐ En el mercado: ' || r.js, 'Sale hoy al mercado de «' || l.nombre || '». ¡Puja antes del cierre!');
  end loop;
  -- Siguiente cierre: mañana a la misma hora (si se saltó algún día, el próximo futuro)
  update m_ligas set cierre = cierre + make_interval(days => greatest(1, ceil(extract(epoch from now() - cierre) / 86400)::int))
    where id = p_liga;
  update m_ligas set cierre = cierre + interval '1 day' where id = p_liga and cierre <= now();
  perform m_log(p_liga, 'mercado', null, null, null, null);
  -- Quien se ha quedado en negativo
  for r in select user_id, caja from m_miembros where liga = p_liga and caja < 0 loop
    perform m_push(array[r.user_id], '⚠️ Estás en negativo', 'Tienes ' || m_fmt(r.caja) || ' en «' || l.nombre || '». Vende antes del torneo o no puntuarás.');
  end loop;
end $$;

-- --- Crear, ver y unirse a ligas -------------------------------------------------------
create or replace function public.m_crear_liga(p_nombre text, p_genero char, p_clausulas boolean)
returns uuid language plpgsql security definer set search_path = public as $$
declare cod text; id_ uuid; ahora timestamptz := date_trunc('minute', now());
begin
  if auth.uid() is null or not exists (select 1 from perfiles where id = auth.uid()) then
    raise exception 'Elige antes tu nombre de mánager.';
  end if;
  if p_genero not in ('M', 'F', 'X') then raise exception 'Elige a quién se puede fichar.'; end if;
  if (select count(*) from m_ligas where creador = auth.uid() and creada > now() - interval '1 day') >= 5 then
    raise exception 'Has creado muchas ligas hoy. Prueba mañana.';
  end if;
  loop
    cod := (select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '')
            from generate_series(1, 6));
    exit when not exists (select 1 from m_ligas where codigo = cod);
  end loop;
  -- en modo Finals todas las ligas nuevas son del Finals (mixtas, 1 chico + 1 chica)
  insert into m_ligas (nombre, codigo, genero, clausulas, hora, cierre, creador, formato, desde)
    values (upper(trim(p_nombre)), cod, case when m_modo() = 'finals' then 'X' else p_genero end, coalesce(p_clausulas, true),
            (ahora at time zone 'Europe/Madrid')::time, ahora + interval '1 day', auth.uid(),
            m_modo(), case when m_modo() = 'finals' then now() end)
    returning id into id_;
  insert into m_miembros (liga, user_id, caja) values (id_, auth.uid(), 0);
  perform m_dar_sobre(id_, auth.uid());
  perform m_nuevo_mercado(id_);
  perform m_log(id_, 'crea', auth.uid(), null, null, null);
  return id_;
end $$;

drop function if exists public.m_ver_liga(text);
create or replace function public.m_ver_liga(p_codigo text)
returns table (nombre text, genero char, clausulas boolean, miembros bigint, lleno boolean, tope int, formato text, desborda boolean)
language sql stable security definer set search_path = public as $$
  select l.nombre, l.genero, l.clausulas, count(m.user_id), false,
         m_tope(l.id, 'miembros')::int, l.formato, count(m.user_id) >= m_tope(l.id, 'miembros')
  from m_ligas l left join m_miembros m on m.liga = l.id
  where l.codigo = upper(trim(p_codigo)) group by l.id
$$;

-- Ligas divididas antes de existir «madre»: se reconocen por el nombre («NOMBRE 2», «NOMBRE 3»…)
update m_ligas c set madre = p.id from m_ligas p
  where c.formato = 'finals' and p.formato = 'finals' and c.madre is null and p.madre is null and not c.publica and not p.publica
    and c.id <> p.id and c.nombre ~ ' \d+$' and c.nombre = left(p.nombre, 27) || ' ' || substring(c.nombre from ' (\d+)$')
    and p.creada < c.creada;

-- Finals: la liga del grupo (la original y las que salieron de ella) donde entra alguien nuevo. Si ya está en
-- una del grupo, esa; si no, la primera con hueco; si están todas llenas, se crea otra («NOMBRE 5», «NOMBRE 6»…)
-- con los mismos ajustes, su mercado y quien entra como creador.
create or replace function public.m_fin_hueco(p_liga uuid) returns m_ligas
language plpgsql security definer set search_path = public as $$
declare raiz m_ligas; l m_ligas; k int; cod text; nombre_ text;
begin
  select * into raiz from m_ligas where id = (select coalesce(madre, id) from m_ligas where id = p_liga);
  perform pg_advisory_xact_lock(hashtext('vibora-grupo-' || raiz.id));   -- que dos a la vez no creen dos ligas
  select g.* into l from m_ligas g join m_miembros m on m.liga = g.id
    where (g.id = raiz.id or g.madre = raiz.id) and m.user_id = auth.uid() limit 1;
  if l.id is not null then return l; end if;
  select g.* into l from m_ligas g where g.id = p_liga and (select count(*) from m_miembros m where m.liga = g.id) < m_tope(g.id, 'miembros');
  if l.id is not null then return l; end if;
  select g.* into l from m_ligas g
    where (g.id = raiz.id or g.madre = raiz.id) and (select count(*) from m_miembros m where m.liga = g.id) < m_tope(g.id, 'miembros')
    order by g.creada limit 1;
  if l.id is not null then return l; end if;
  select count(*) + 1 into k from m_ligas where id = raiz.id or madre = raiz.id;
  loop
    nombre_ := left(raiz.nombre, 27) || ' ' || k;
    exit when not exists (select 1 from m_ligas where nombre = nombre_ and (id = raiz.id or madre = raiz.id));
    k := k + 1;
  end loop;
  loop
    cod := (select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '') from generate_series(1, 6));
    exit when not exists (select 1 from m_ligas where codigo = cod);
  end loop;
  insert into m_ligas (nombre, codigo, genero, clausulas, hora, cierre, creador, publica, formato, desde, madre)
    values (nombre_, cod, raiz.genero, raiz.clausulas, raiz.hora, raiz.cierre, auth.uid(), false, raiz.formato, raiz.desde, raiz.id)
    returning * into l;
  perform m_nuevo_mercado(l.id);
  return l;
end $$;

create or replace function public.m_unirse(p_codigo text)
returns uuid language plpgsql security definer set search_path = public as $$
declare l m_ligas;
begin
  if auth.uid() is null or not exists (select 1 from perfiles where id = auth.uid()) then
    raise exception 'Elige antes tu nombre de mánager.';
  end if;
  select * into l from m_ligas where codigo = upper(trim(p_codigo)) for update;
  if l.id is null then raise exception 'No hay ninguna liga con ese código.'; end if;
  if exists (select 1 from m_miembros where liga = l.id and user_id = auth.uid()) then return l.id; end if;
  -- El mismo enlace sirve siempre: si está llena, a otra liga de su grupo con hueco; si no hay, se crea la siguiente
  if not l.publica then
    l := m_fin_hueco(l.id);
    if exists (select 1 from m_miembros where liga = l.id and user_id = auth.uid()) then return l.id; end if;
  end if;
  if (select count(*) from m_miembros where liga = l.id) >= m_tope(l.id, 'miembros') then
    raise exception 'Esta liga ya está llena (% mánagers).', m_tope(l.id, 'miembros');
  end if;
  insert into m_miembros (liga, user_id, caja) values (l.id, auth.uid(), 0);
  perform m_dar_sobre(l.id, auth.uid());
  perform m_log(l.id, 'entra', auth.uid(), null, null, null);
  return l.id;
end $$;

-- Liga pública: entra en la que tenga sitio (se llenan por orden); si están todas llenas, se crea otra
create or replace function public.m_unirse_publica()
returns uuid language plpgsql security definer set search_path = public as $$
declare id_ uuid; cod text; n int; ahora timestamptz := date_trunc('minute', now());
begin
  if auth.uid() is null or not exists (select 1 from perfiles where id = auth.uid()) then
    raise exception 'Elige antes tu nombre de mánager.';
  end if;
  -- si ya está en una pública, a esa
  select l.id into id_ from m_ligas l join m_miembros m on m.liga = l.id where l.publica and m.user_id = auth.uid() limit 1;
  if id_ is not null then return id_; end if;
  perform pg_advisory_xact_lock(hashtext('vibora-liga-publica'));   -- que dos a la vez no creen dos ligas
  select l.id into id_ from m_ligas l
    where l.publica and (select count(*) from m_miembros m where m.liga = l.id) < m_tope(l.id, 'miembros')
    order by l.creada limit 1;
  if id_ is null then
    select count(*) + 1 into n from m_ligas where publica;
    loop
      cod := (select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '')
              from generate_series(1, 6));
      exit when not exists (select 1 from m_ligas where codigo = cod);
    end loop;
    insert into m_ligas (nombre, codigo, genero, clausulas, hora, cierre, creador, publica, formato, desde)
      values ('LIGA VÍBORA ' || n, cod, 'X', true, (ahora at time zone 'Europe/Madrid')::time, ahora + interval '1 day', null, true,
              m_modo(), case when m_modo() = 'finals' then now() end)
      returning id into id_;
    perform m_nuevo_mercado(id_);
  end if;
  insert into m_miembros (liga, user_id, caja, visto) values (id_, auth.uid(), 0, now());
  perform m_dar_sobre(id_, auth.uid());
  perform m_log(id_, 'entra', auth.uid(), null, null, null);
  return id_;
end $$;

create or replace function public.m_salir(p_liga uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform m_soy(p_liga);
  delete from m_pujas where liga = p_liga and user_id = auth.uid();
  delete from m_miembros where liga = p_liga and user_id = auth.uid();
  if not exists (select 1 from m_miembros where liga = p_liga) then delete from m_ligas where id = p_liga; return; end if;
  if m_fin(p_liga) then perform m_nuevo_mercado(p_liga); end if;   -- Finals: sus jugadores vuelven al mercado al momento
  update m_ligas set creador = (select user_id from m_miembros where liga = p_liga order by unido limit 1)
    where id = p_liga and creador = auth.uid() and not publica;
  perform m_log(p_liga, 'sale', auth.uid(), null, null, null);
end $$;

-- Borrar mi cuenta (lo exigen App Store y Google Play): sale de sus ligas, pasa la creación de sus ligas privadas
-- al mánager más antiguo, borra las ligas que se quedan vacías y elimina el usuario con todos sus datos.
-- La foto de perfil la borra la app antes (Storage no deja borrarla desde SQL).
create or replace function public.m_borrar_cuenta() returns void
language plpgsql security definer set search_path = public as $$
declare yo uuid := auth.uid(); l uuid;
begin
  if yo is null then raise exception 'No has iniciado sesión.'; end if;
  delete from m_ofertas where de = yo or para = yo;
  for l in select liga from m_miembros where user_id = yo loop
    delete from m_pujas where liga = l and user_id = yo;
    delete from m_miembros where liga = l and user_id = yo;
    if not exists (select 1 from m_miembros where liga = l) then delete from m_ligas where id = l;
    else update m_ligas set creador = (select user_id from m_miembros where liga = l order by unido limit 1)
      where id = l and creador = yo and not publica;
    end if;
  end loop;
  update m_actividad set quien = null where quien = yo;
  update m_actividad set otro = null where otro = yo;
  delete from perfiles where id = yo;
  delete from auth.users where id = yo;
end $$;

-- El creador de la liga puede echar a un mánager (sus jugadores vuelven a quedar libres)
create or replace function public.m_echar(p_liga uuid, p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform m_soy(p_liga);
  if (select creador from m_ligas where id = p_liga) is distinct from auth.uid() then
    raise exception 'Solo quien creó la liga puede echar a alguien.';
  end if;
  if p_user = auth.uid() then raise exception 'No te puedes echar a ti mismo.'; end if;
  if not exists (select 1 from m_miembros where liga = p_liga and user_id = p_user) then raise exception 'Ese mánager ya no está en la liga.'; end if;
  perform m_log(p_liga, 'echa', auth.uid(), p_user, null, null);
  perform m_push(array[p_user], '🚪 Fuera de la liga', 'Ya no estás en «' || (select nombre from m_ligas where id = p_liga) || '».');
  delete from m_pujas where liga = p_liga and user_id = p_user;
  delete from m_miembros where liga = p_liga and user_id = p_user;
  if m_fin(p_liga) then perform m_nuevo_mercado(p_liga); end if;   -- Finals: sus jugadores vuelven al mercado al momento
end $$;

-- Seguir (o dejar de seguir) a un jugador en una liga
create or replace function public.m_seguir(p_liga uuid, p_jugador int, p_si boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform m_soy(p_liga);
  if p_si then
    if not exists (select 1 from m_jugadores where id = p_jugador) then raise exception 'Ese jugador no está en el fantasy.'; end if;
    if (select count(*) from m_seguidos where liga = p_liga and user_id = auth.uid()) >= 30 then raise exception 'Como mucho puedes seguir a 30 jugadores por liga.'; end if;
    insert into m_seguidos (liga, user_id, jugador) values (p_liga, auth.uid(), p_jugador) on conflict do nothing;
  else
    delete from m_seguidos where liga = p_liga and user_id = auth.uid() and jugador = p_jugador;
  end if;
end $$;

-- Foto de perfil: la app la sube a Storage (avatares/<id>.jpg) y aquí apunta su versión (null = sin foto)
create or replace function public.m_foto_perfil(p_v bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Entra en el fantasy primero.'; end if;
  update perfiles set foto_v = p_v where id = auth.uid();
end $$;

create or replace function public.m_denunciar_foto(p_user uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Entra en el fantasy primero.'; end if;
  if p_user = auth.uid() then raise exception 'No puedes denunciar tu propia foto.'; end if;
  insert into m_foto_denuncias (user_id, quien) values (p_user, auth.uid()) on conflict do nothing;
end $$;

-- Almacén de fotos de perfil (Supabase Storage): público para ver, y cada uno solo sube, cambia o borra la suya
do $$ begin
  if to_regclass('storage.buckets') is not null then
    insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
      values ('avatares', 'avatares', true, 400000, array['image/jpeg'])
      on conflict (id) do update set public = true, file_size_limit = 400000, allowed_mime_types = array['image/jpeg'];
    execute 'drop policy if exists "avatares: subir la propia" on storage.objects';
    execute 'drop policy if exists "avatares: cambiar la propia" on storage.objects';
    execute 'drop policy if exists "avatares: borrar la propia" on storage.objects';
    execute 'drop policy if exists "avatares: ver" on storage.objects';
    execute $p$create policy "avatares: subir la propia" on storage.objects for insert to authenticated with check (bucket_id = 'avatares' and name = auth.uid()::text || '.jpg')$p$;
    execute $p$create policy "avatares: cambiar la propia" on storage.objects for update to authenticated using (bucket_id = 'avatares' and name = auth.uid()::text || '.jpg')$p$;
    execute $p$create policy "avatares: borrar la propia" on storage.objects for delete to authenticated using (bucket_id = 'avatares' and name = auth.uid()::text || '.jpg')$p$;
    execute $p$create policy "avatares: ver" on storage.objects for select using (bucket_id = 'avatares')$p$;
  end if;
end $$;

-- --- Chat ------------------------------------------------------------------------------
-- Escribir: p_para null = chat de la liga; si no, privado a ese mánager
create or replace function public.m_chat_enviar(p_liga uuid, p_para uuid, p_texto text) returns bigint
language plpgsql security definer set search_path = public as $$
declare t text := btrim(regexp_replace(coalesce(p_texto, ''), '[[:cntrl:]]+', ' ', 'g')); id_ bigint; c m_chat_leido; l text;
begin
  perform m_soy(p_liga);
  if t = '' then raise exception 'Escribe algo.'; end if;
  if char_length(t) > 500 then raise exception 'Como mucho 500 caracteres.'; end if;
  if (select count(*) from m_mensajes where de = auth.uid() and creado > now() - interval '1 minute') >= 10 then
    raise exception 'Vas muy rápido: espera un poco antes de escribir más.';
  end if;
  if p_para is not null then
    if p_para = auth.uid() then raise exception 'No puedes escribirte a ti mismo.'; end if;
    if not exists (select 1 from m_miembros where liga = p_liga and user_id = p_para) then raise exception 'Ese mánager ya no está en la liga.'; end if;
    if exists (select 1 from m_chat_bloqueos where user_id = p_para and bloqueado = auth.uid()) then
      raise exception 'Este mánager no acepta tus mensajes.';
    end if;
  end if;
  insert into m_mensajes (liga, de, para, texto) values (p_liga, auth.uid(), p_para, t) returning id into id_;
  -- lo propio cuenta como leído
  insert into m_chat_leido (liga, user_id, canal, ultimo) values (p_liga, auth.uid(), coalesce(p_para::text, 'liga'), id_)
    on conflict (liga, user_id, canal) do update set ultimo = excluded.ultimo;
  -- aviso al móvil del privado (como mucho uno cada 5 minutos por conversación)
  if p_para is not null then
    select * into c from m_chat_leido where liga = p_liga and user_id = p_para and canal = auth.uid()::text;
    if c.aviso is null or c.aviso < now() - interval '5 minutes' then
      insert into m_chat_leido (liga, user_id, canal, aviso) values (p_liga, p_para, auth.uid()::text, now())
        on conflict (liga, user_id, canal) do update set aviso = now();
      select nombre into l from m_ligas where id = p_liga;
      perform m_push(array[p_para], '💬 ' || m_un(auth.uid()) || ' · ' || l, left(t, 120));
    end if;
  end if;
  return id_;
end $$;

-- Mensajes de una conversación (los 60 últimos, o los anteriores a p_antes) y la marca como leída
create or replace function public.m_chat(p_liga uuid, p_con uuid, p_antes bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare yo uuid := auth.uid(); r jsonb; mx bigint;
begin
  perform m_soy(p_liga);
  select coalesce(jsonb_agg(x order by x.id), '[]'), max(x.id) into r, mx from (
    select m.id, m.de, m.para, case when m.borrado then null else m.texto end as texto, m.borrado, m.creado,
           (select nombre from perfiles where id = m.de) as nombre
    from m_mensajes m
    where m.liga = p_liga and (p_antes is null or m.id < p_antes)
      and (case when p_con is null then m.para is null
                else (m.de = yo and m.para = p_con) or (m.de = p_con and m.para = yo) end)
      and not exists (select 1 from m_chat_bloqueos b where b.user_id = yo and b.bloqueado = m.de)
    order by m.id desc limit 60) x;
  if mx is not null and p_antes is null then
    insert into m_chat_leido (liga, user_id, canal, ultimo) values (p_liga, yo, coalesce(p_con::text, 'liga'), mx)
      on conflict (liga, user_id, canal) do update set ultimo = greatest(m_chat_leido.ultimo, excluded.ultimo);
  end if;
  return jsonb_build_object('mensajes', r,
    'bloqueado', p_con is not null and exists (select 1 from m_chat_bloqueos where user_id = yo and bloqueado = p_con),
    'me_bloquea', p_con is not null and exists (select 1 from m_chat_bloqueos where user_id = p_con and bloqueado = yo));
end $$;

-- Conversaciones de la liga: la de todos y los privados, con lo último y lo que no has leído
create or replace function public.m_chats(p_liga uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare yo uuid := auth.uid();
begin
  perform m_soy(p_liga);
  return jsonb_build_object(
    'liga', (select jsonb_build_object(
        'sin_leer', (select count(*) from m_mensajes m where m.liga = p_liga and m.para is null and m.de <> yo and not m.borrado
                      and m.id > coalesce((select ultimo from m_chat_leido where liga = p_liga and user_id = yo and canal = 'liga'), 0)
                      and not exists (select 1 from m_chat_bloqueos b where b.user_id = yo and b.bloqueado = m.de)),
        'ultimo', (select jsonb_build_object('nombre', (select nombre from perfiles where id = m.de), 'texto', case when m.borrado then null else m.texto end, 'creado', m.creado)
                   from m_mensajes m where m.liga = p_liga and m.para is null
                     and not exists (select 1 from m_chat_bloqueos b where b.user_id = yo and b.bloqueado = m.de)
                   order by m.id desc limit 1))),
    'privados', (select coalesce(jsonb_agg(c order by c->>'creado' desc), '[]') from (
        select jsonb_build_object('con', o.otro, 'nombre', (select nombre from perfiles where id = o.otro),
                 'texto', case when u.borrado then null else u.texto end, 'mio', u.de = yo, 'creado', u.creado,
                 'sin_leer', (select count(*) from m_mensajes m where m.liga = p_liga and m.de = o.otro and m.para = yo and not m.borrado
                               and m.id > coalesce((select ultimo from m_chat_leido where liga = p_liga and user_id = yo and canal = o.otro::text), 0))) as c
        from (select distinct case when de = yo then para else de end as otro from m_mensajes
              where liga = p_liga and para is not null and (de = yo or para = yo)) o
        cross join lateral (select * from m_mensajes m where m.liga = p_liga and ((m.de = yo and m.para = o.otro) or (m.de = o.otro and m.para = yo))
                            order by m.id desc limit 1) u
        where not exists (select 1 from m_chat_bloqueos b where b.user_id = yo and b.bloqueado = o.otro)) z));
end $$;

-- Mensajes sin leer en toda la liga (para el globo de la pestaña)
create or replace function public.m_chat_sin_leer(p_liga uuid, p_yo uuid) returns int
language sql stable security definer set search_path = public as $$
  select count(*)::int from m_mensajes m
  where m.liga = p_liga and m.de <> p_yo and not m.borrado and (m.para is null or m.para = p_yo)
    and not exists (select 1 from m_chat_bloqueos b where b.user_id = p_yo and b.bloqueado = m.de)
    and m.id > coalesce((select ultimo from m_chat_leido where liga = p_liga and user_id = p_yo
                         and canal = case when m.para is null then 'liga' else m.de::text end), 0)
$$;

create or replace function public.m_chat_borrar(p_mensaje bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  update m_mensajes set borrado = true where id = p_mensaje and de = auth.uid();
  if not found then raise exception 'Solo puedes borrar tus mensajes.'; end if;
end $$;

create or replace function public.m_chat_bloquear(p_user uuid, p_si boolean) returns void
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'Entra en el fantasy primero.'; end if;
  if p_user = auth.uid() then raise exception 'No te puedes bloquear a ti mismo.'; end if;
  if p_si then insert into m_chat_bloqueos (user_id, bloqueado) values (auth.uid(), p_user) on conflict do nothing;
  else delete from m_chat_bloqueos where user_id = auth.uid() and bloqueado = p_user; end if;
end $$;

create or replace function public.m_chat_denunciar(p_mensaje bigint) returns void
language plpgsql security definer set search_path = public as $$
declare l uuid;
begin
  select liga into l from m_mensajes where id = p_mensaje;
  if l is null then raise exception 'Ese mensaje ya no existe.'; end if;
  perform m_soy(l);
  insert into m_chat_denuncias (mensaje, quien) values (p_mensaje, auth.uid()) on conflict do nothing;
end $$;

-- Puntos de un mánager en un torneo (Pala de Oro doble; en negativo, 0)
create or replace function public.m_pts_foto(f public.m_fotos) returns numeric
language sql stable security definer set search_path = public as $$
  select case when f.negativo then 0 else coalesce((
    select sum(p.puntos * case when p.jugador = f.capitan then 2 else 1 end)
    from m_puntos p where p.torneo = f.torneo and p.jugador = any(f.jugadores)), 0) end
$$;

drop function if exists public.m_mis_ligas();
alter table public.m_miembros add column if not exists giro_ult timestamptz;   -- (Giro diario; ver más abajo)
alter table public.m_miembros add column if not exists giro_racha int not null default 0;
alter table public.m_miembros add column if not exists giro_avisado boolean not null default false;
drop function if exists public.m_mis_ligas();
create or replace function public.m_mis_ligas()
returns table (id uuid, nombre text, genero char, clausulas boolean, miembros bigint, puesto bigint, total numeric, sobre_visto boolean, publica boolean, formato text, tope int, giro boolean)
language sql stable security definer set search_path = public as $$
  with mias as (select liga, sobre_visto, giro_ult from m_miembros where user_id = auth.uid()),
  tot as (
    select m.liga, m.user_id, coalesce((select sum(m_pts_foto(f)) from m_fotos f join m_torneos t on t.id = f.torneo join m_ligas lg on lg.id = f.liga
                                        where f.liga = m.liga and f.user_id = m.user_id and (lg.desde is null or t.inicio >= lg.desde)), 0) as total
    from m_miembros m where m.liga in (select liga from mias)),
  pos as (select liga, user_id, total, rank() over (partition by liga order by total desc) as puesto, count(*) over (partition by liga) as n from tot)
  select l.id, l.nombre, l.genero, l.clausulas, p.n, p.puesto, p.total, mi.sobre_visto, l.publica, l.formato, m_tope(l.id, 'miembros')::int,
         mi.giro_ult is null or mi.giro_ult <= now() - interval '24 hours'
  from mias mi join m_ligas l on l.id = mi.liga join pos p on p.liga = l.id and p.user_id = auth.uid()
  order by l.creada
$$;

-- Todo lo que necesita la app para pintar una liga
create or replace function public.m_liga(p_liga uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare yo uuid := auth.uid(); bloq boolean := m_bloqueado(); r jsonb; desde_ timestamptz;
begin
  perform m_soy(p_liga);
  select desde into desde_ from m_ligas where id = p_liga;
  update m_miembros set visto = now() where liga = p_liga and user_id = yo and (visto is null or visto < now() - interval '1 hour');
  perform m_procesar(p_liga);
  select jsonb_build_object(
    'liga', (select jsonb_build_object('id', l.id, 'nombre', l.nombre, 'codigo', l.codigo, 'genero', l.genero,
              'clausulas', l.clausulas, 'cierre', l.cierre, 'mercado', l.mercado, 'creador', l.creador, 'publica', l.publica,
              'formato', l.formato, 'tope', m_tope(l.id, 'miembros'), 'patrimonio', m_cfg('fin_patrimonio')) from m_ligas l where l.id = p_liga),
    'ofertas', (select coalesce(jsonb_agg(jsonb_build_object('id', o.id, 'de', o.de, 'para', o.para,
                 'de_nombre', (select nombre from perfiles where id = o.de), 'para_nombre', (select nombre from perfiles where id = o.para), 'jugador', o.jugador, 'cantidad', o.cantidad,
                 'estado', case when o.estado = 'pendiente' and o.creada < now() - make_interval(hours => m_cfg('oferta_h')::int) then 'caducada' else o.estado end,
                 'creada', o.creada) order by o.creada desc), '[]')
                from m_ofertas o where o.liga = p_liga and (o.de = yo or o.para = yo) and o.creada > now() - interval '7 days'),
    'estado', (select to_jsonb(e) || (case when m_bloqueado() and greatest(x.hasta, xl.hasta) > now()
                 then jsonb_build_object('bloqueado', false, 'abierto_hasta', greatest(x.hasta, xl.hasta), 'solo_alinear', true)
                 else jsonb_build_object('bloqueado', m_bloqueado()) end)
               from m_estado e left join m_excepciones x on x.user_id = yo left join m_excepciones_liga xl on xl.liga = p_liga where e.id = 1),
    'chat_sin_leer', m_chat_sin_leer(p_liga, yo),
    'seguidos', (select coalesce(jsonb_agg(jugador), '[]') from m_seguidos where liga = p_liga and user_id = yo),
    'yo', (select jsonb_build_object('id', yo, 'avisos', coalesce((select activo from m_avisos where user_id = yo), false), 'caja', caja, 'sobre', sobre, 'sobre_visto', sobre_visto,
              'clausulazo_hoy', clausulazo = (now() at time zone 'Europe/Madrid')::date, 'giro_ult', giro_ult, 'giro_racha', giro_racha, 'giros_extra', (select giros_extra from perfiles where id = yo))
           from m_miembros where liga = p_liga and user_id = yo),
    'alineacion', (select jsonb_build_object('jugadores', jugadores, 'capitan', capitan) from m_alineacion where liga = p_liga and user_id = yo),
    'miembros', (select jsonb_agg(jsonb_build_object('id', m.user_id, 'nombre', pf.nombre, 'foto', pf.foto_v,
                   'valor', m_valor_plantilla(p_liga, m.user_id),
                   'jugadores', (select coalesce(jsonb_agg(jsonb_build_object('id', p.jugador, 'clausula', p.clausula,
                                   'protegido', p.protegido, 'venta', p.venta, 'precio', case when m.user_id = yo then p.precio end) order by j.valor desc), '[]')
                                 from m_plantilla p join m_jugadores j on j.id = p.jugador where p.liga = p_liga and p.user_id = m.user_id))
                 order by m.unido)
                 from m_miembros m join perfiles pf on pf.id = m.user_id where m.liga = p_liga),
    'pujas', (select coalesce(jsonb_agg(jsonb_build_object('jugador', jugador, 'cantidad', cantidad)), '[]') from m_pujas where liga = p_liga and user_id = yo),
    -- cuántas pujas tiene cada jugador (de todos los mánagers); las cantidades siguen siendo secretas
    'npujas', (select coalesce(jsonb_object_agg(jugador, n), '{}') from (select jugador, count(*) n from m_pujas where liga = p_liga group by jugador) x),
    'fotos', (select coalesce(jsonb_agg(jsonb_build_object('user', f.user_id, 'torneo', f.torneo, 'jugadores', f.jugadores,
                 'capitan', f.capitan, 'negativo', f.negativo, 'puntos', m_pts_foto(f))), '[]') from m_fotos f
                 where f.liga = p_liga and f.torneo in (select t.id from m_torneos t where desde_ is null or t.inicio >= desde_)),
    'torneos', (select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'nombre', t.nombre, 'inicio', t.inicio) order by t.inicio), '[]')
                from m_torneos t where exists (select 1 from m_fotos f where f.liga = p_liga and f.torneo = t.id) and (desde_ is null or t.inicio >= desde_)),
    'venganza', (select coalesce(jsonb_agg(distinct a.jugador), '[]') from m_actividad a
                 where a.liga = p_liga and a.tipo = 'clausula' and a.otro = yo and a.cuando > now() - make_interval(days => m_cfg('venganza')::int)
                   and a.cuando > coalesce(desde_, '-infinity')),
    'actividad', (select coalesce(jsonb_agg(x order by x.cuando desc), '[]') from (
                   select a.cuando, a.tipo, a.jugador, a.cantidad, q.nombre as quien, o.nombre as otro, a.quien as quien_id, a.otro as otro_id
                   from m_actividad a left join perfiles q on q.id = a.quien left join perfiles o on o.id = a.otro
                   where a.liga = p_liga and a.tipo <> 'mercado' order by a.cuando desc limit 40) x)
  ) into r;
  return r;
end $$;

create or replace function public.m_sobre_visto(p_liga uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  update m_miembros set sobre_visto = true where liga = p_liga and user_id = auth.uid();
  perform m_invita_premio(auth.uid());
end $$;   -- Invita y gana: el primer sobre abierto da el premio

-- --- Acciones del mánager --------------------------------------------------------------
create or replace function public.m_alinear(p_liga uuid, p_jugadores int[], p_capitan int)
returns void language plpgsql security definer set search_path = public as $$
declare g char; n int; r int; d int; hm int; mu int;
begin
  perform m_soy(p_liga);
  if m_bloqueado() and not exists (select 1 from m_excepciones where user_id = auth.uid() and hasta > now())
     and not exists (select 1 from m_excepciones_liga where liga = p_liga and hasta > now()) then
    raise exception 'Se está jugando un torneo: las alineaciones están bloqueadas.';
  end if;
  -- Finals: juegan siempre los dos; solo se elige la Pala de Oro
  if m_fin(p_liga) then
    if p_capitan is null or not exists (select 1 from m_plantilla where liga = p_liga and user_id = auth.uid() and jugador = p_capitan) then
      raise exception 'Elige tu Pala de Oro entre tus jugadores.';
    end if;
    perform m_fin_alinear(p_liga, auth.uid());
    update m_alineacion set capitan = p_capitan where liga = p_liga and user_id = auth.uid();
    return;
  end if;
  select genero into g from m_ligas where id = p_liga;
  n := coalesce(array_length(p_jugadores, 1), 0);
  -- se puede guardar incompleta (1 a 3 jugadores): el hueco vacío suma 0
  if n < 1 or n > 4 or (select count(distinct x) from unnest(p_jugadores) x) <> n then raise exception 'La alineación tiene que tener entre 1 y 4 jugadores distintos.'; end if;
  if (select count(*) from m_plantilla where liga = p_liga and user_id = auth.uid() and jugador = any(p_jugadores)) <> n then
    raise exception 'Solo puedes alinear jugadores de tu plantilla.';
  end if;
  select count(*) filter (where lado = 'R'), count(*) filter (where lado = 'D'),
         count(*) filter (where genero = 'M'), count(*) filter (where genero = 'F')
    into r, d, hm, mu from m_jugadores where id = any(p_jugadores);
  if r > 2 or d > 2 then raise exception 'Como mucho 2 jugadores de revés y 2 de drive.'; end if;
  if g = 'X' and (hm > 2 or mu > 2) then raise exception 'En esta liga, como mucho 2 chicos y 2 chicas.'; end if;
  if p_capitan is null or not (p_capitan = any(p_jugadores)) then raise exception 'Elige tu Pala de Oro entre los titulares.'; end if;
  insert into m_alineacion (liga, user_id, jugadores, capitan) values (p_liga, auth.uid(), p_jugadores, p_capitan)
    on conflict (liga, user_id) do update set jugadores = excluded.jugadores, capitan = excluded.capitan;
end $$;

create or replace function public.m_pujar(p_liga uuid, p_jugador int, p_cantidad numeric)
returns void language plpgsql security definer set search_path = public as $$
declare l m_ligas; v numeric; caja_ numeric; cnt int; venta_ record; tope numeric;
begin
  perform m_soy(p_liga);
  perform m_procesar(p_liga);
  select * into l from m_ligas where id = p_liga;
  select valor into v from m_jugadores where id = p_jugador;
  select * into venta_ from m_plantilla where liga = p_liga and jugador = p_jugador;
  if venta_.jugador is not null then
    if venta_.venta is null then raise exception 'Ese jugador ya tiene dueño.'; end if;
    if venta_.user_id = auth.uid() then raise exception 'Es tuyo.'; end if;
    v := greatest(v, venta_.venta);
  elsif not (p_jugador = any(l.mercado)) then
    raise exception 'Ese jugador no está hoy en el mercado.';
  end if;
  select count(*) into cnt from m_plantilla where liga = p_liga and user_id = auth.uid();
  -- en el Finals no hace falta hueco: si la ganas, el tuyo del mismo sexo se vende a la liga
  if not m_fin(p_liga) and cnt >= m_cfg('plantilla') then raise exception 'Tienes la plantilla llena: vende antes a alguien para tener un hueco.'; end if;
  p_cantidad := round(p_cantidad, 1);
  if p_cantidad < v then raise exception 'La puja mínima es %', to_char(v, 'FM990.0') || ' M.'; end if;
  select caja into caja_ from m_miembros where liga = p_liga and user_id = auth.uid();
  tope := caja_ + m_cfg('credito') * m_valor_plantilla(p_liga, auth.uid())
          + case when m_fin(p_liga) then m_fin_valor_sale(p_liga, auth.uid(), (select genero from m_jugadores where id = p_jugador), p_jugador) else 0 end;
  if p_cantidad > tope then raise exception 'Como mucho puedes pujar %', to_char(tope, 'FM990.0') || ' M.'; end if;
  insert into m_pujas (liga, user_id, jugador, cantidad) values (p_liga, auth.uid(), p_jugador, p_cantidad)
    on conflict (liga, user_id, jugador) do update set cantidad = excluded.cantidad, creada = now();
end $$;

create or replace function public.m_retirar_puja(p_liga uuid, p_jugador int) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform m_soy(p_liga);
  delete from m_pujas where liga = p_liga and user_id = auth.uid() and jugador = p_jugador;
end $$;

create or replace function public.m_vender_ya(p_liga uuid, p_jugador int) returns numeric
language plpgsql security definer set search_path = public as $$
declare v numeric;
begin
  perform m_soy(p_liga);
  if not exists (select 1 from m_plantilla where liga = p_liga and jugador = p_jugador and user_id = auth.uid()) then
    raise exception 'Ese jugador no es tuyo.';
  end if;
  select valor into v from m_jugadores where id = p_jugador;
  perform m_quitar_de_alineacion(p_liga, auth.uid(), p_jugador);
  delete from m_plantilla where liga = p_liga and jugador = p_jugador;
  update m_miembros set caja = caja + v where liga = p_liga and user_id = auth.uid();
  if m_fin(p_liga) then   -- Finals: vuelve al mercado de hoy
    update m_ligas set mercado = array_append(array_remove(mercado, p_jugador), p_jugador) where id = p_liga;
    perform m_fin_alinear(p_liga, auth.uid());
  end if;
  perform m_log(p_liga, 'vende', auth.uid(), null, p_jugador, v);
  return v;
end $$;

create or replace function public.m_poner_venta(p_liga uuid, p_jugador int, p_minimo numeric) returns void
language plpgsql security definer set search_path = public as $$
declare v numeric; antes numeric;
begin
  perform m_soy(p_liga);
  select valor into v from m_jugadores where id = p_jugador;
  if p_minimo is not null and p_minimo < v then raise exception 'El precio mínimo no puede ser menor que su valor (%).', to_char(v, 'FM990.0') || ' M'; end if;
  select venta into antes from m_plantilla where liga = p_liga and jugador = p_jugador and user_id = auth.uid();
  update m_plantilla set venta = round(p_minimo, 1) where liga = p_liga and jugador = p_jugador and user_id = auth.uid();
  if not found then raise exception 'Ese jugador no es tuyo.'; end if;
  -- ⭐ A quien lo sigue, solo cuando pasa a estar en venta (no al cambiar el precio)
  if p_minimo is not null and antes is null then
    perform m_push((select array_agg(user_id) from m_seguidos where liga = p_liga and jugador = p_jugador and user_id <> auth.uid()),
      '⭐ ' || m_jn(p_jugador) || ' está en venta',
      m_un(auth.uid()) || ' lo vende en «' || (select nombre from m_ligas where id = p_liga) || '» (mínimo ' || m_fmt(round(p_minimo, 1)) || '). Puja en el mercado.');
  end if;
end $$;

create or replace function public.m_pagar_clausula(p_liga uuid, p_jugador int) returns numeric
language plpgsql security definer set search_path = public as $$
declare l m_ligas; pl m_plantilla; caja_ numeric; cnt int; hoy date := (now() at time zone 'Europe/Madrid')::date; v numeric;
  fin boolean := m_fin(p_liga); gj char := (select genero from m_jugadores where id = p_jugador);
begin
  perform m_soy(p_liga);
  select * into l from m_ligas where id = p_liga;
  if not l.clausulas then raise exception 'Esta liga no tiene clausulazos.'; end if;
  if m_bloqueado() then raise exception 'Durante el torneo no se pueden pagar cláusulas.'; end if;
  -- Finals: nada de clausulazos a última hora; el que se queda sin jugador tiene al menos un cierre de mercado para fichar otro
  if fin and now() >= (select proximo_bloqueo from m_estado where id = 1) - make_interval(hours => m_cfg('fin_margen_h')::int) then
    raise exception 'Los clausulazos cerraron % h antes del torneo, para que nadie se quede sin margen para fichar.', m_cfg('fin_margen_h')::int;
  end if;
  select * into pl from m_plantilla where liga = p_liga and jugador = p_jugador for update;
  if pl.jugador is null then raise exception 'Ese jugador no tiene dueño: búscalo en el mercado.'; end if;
  if pl.user_id = auth.uid() then raise exception 'Ese jugador ya es tuyo.'; end if;
  if pl.protegido > now() then raise exception 'Está protegido hasta el %.', to_char(pl.protegido at time zone 'Europe/Madrid', 'DD/MM HH24:MI'); end if;
  if exists (select 1 from m_actividad where liga = p_liga and tipo = 'clausula' and jugador = p_jugador and otro = auth.uid()
             and cuando > now() - make_interval(days => m_cfg('venganza')::int) and cuando > coalesce(l.desde, '-infinity')) then
    raise exception 'Te lo quitaron hace poco: hasta dentro de 7 días no puedes recuperarlo.';
  end if;
  select count(*) into cnt from m_plantilla where liga = p_liga and user_id = auth.uid();
  if not fin and cnt >= m_cfg('plantilla') then raise exception 'Tienes la plantilla llena: vende antes a alguien.'; end if;
  select caja into caja_ from m_miembros where liga = p_liga and user_id = auth.uid();
  -- Finals: cuenta lo que te da la liga por el tuyo del mismo sexo, que se vende al momento
  if fin then caja_ := caja_ + m_fin_valor_sale(p_liga, auth.uid(), gj, p_jugador); end if;
  if caja_ < pl.clausula then raise exception 'Te faltan %', to_char(pl.clausula - caja_, 'FM990.0') || ' M.'; end if;
  select valor into v from m_jugadores where id = p_jugador;
  update m_miembros set caja = caja + pl.clausula where liga = p_liga and user_id = pl.user_id;
  update m_miembros set caja = caja - pl.clausula, clausulazo = hoy where liga = p_liga and user_id = auth.uid();
  perform m_quitar_de_alineacion(p_liga, pl.user_id, p_jugador);
  update m_plantilla set user_id = auth.uid(), precio = pl.clausula, venta = null, desde = now(),
         clausula = round(greatest(pl.clausula, v) * m_cfg('clausula'), 1),
         protegido = now() + make_interval(days => m_tope(p_liga, 'proteccion')::int)
    where liga = p_liga and jugador = p_jugador;
  delete from m_pujas where liga = p_liga and jugador = p_jugador;
  if fin then
    perform m_fin_soltar(p_liga, auth.uid(), gj, p_jugador);
    perform m_fin_alinear(p_liga, auth.uid());
    perform m_fin_alinear(p_liga, pl.user_id);
  end if;
  perform m_log(p_liga, 'clausula', auth.uid(), pl.user_id, p_jugador, pl.clausula);
  perform m_push(array[pl.user_id], '💥 ¡Clausulazo!', m_un(auth.uid()) || ' ha pagado la cláusula de ' || m_jn(p_jugador) || ': recibes ' || m_fmt(pl.clausula) || '.');
  return pl.clausula;
end $$;

create or replace function public.m_blindar(p_liga uuid, p_jugador int, p_cantidad numeric) returns numeric
language plpgsql security definer set search_path = public as $$
declare pl m_plantilla; v numeric; tope numeric; caja_ numeric; nueva numeric;
begin
  perform m_soy(p_liga);
  if not (select clausulas from m_ligas where id = p_liga) then raise exception 'Esta liga no tiene clausulazos.'; end if;
  select * into pl from m_plantilla where liga = p_liga and jugador = p_jugador and user_id = auth.uid() for update;
  if pl.jugador is null then raise exception 'Ese jugador no es tuyo.'; end if;
  select valor into v from m_jugadores where id = p_jugador;
  tope := round(v * m_cfg('blindaje'), 1);
  if pl.clausula >= tope then raise exception 'Su cláusula ya está en el máximo (%).', to_char(tope, 'FM990.0') || ' M'; end if;
  p_cantidad := round(least(p_cantidad, (tope - pl.clausula) / 2), 1);
  if p_cantidad <= 0 then raise exception 'Pon una cantidad mayor que 0.'; end if;
  select caja into caja_ from m_miembros where liga = p_liga and user_id = auth.uid();
  if p_cantidad > caja_ then raise exception 'No tienes tanto dinero en caja.'; end if;
  nueva := least(tope, pl.clausula + 2 * p_cantidad);
  update m_plantilla set clausula = nueva where liga = p_liga and jugador = p_jugador;
  update m_miembros set caja = caja - p_cantidad where liga = p_liga and user_id = auth.uid();
  perform m_log(p_liga, 'blinda', auth.uid(), null, p_jugador, nueva);
  return nueva;
end $$;

-- --- Ofertas entre amigos (se pueden hacer aunque el jugador esté protegido) -------------------
create or replace function public.m_ofertar(p_liga uuid, p_jugador int, p_cantidad numeric) returns bigint
language plpgsql security definer set search_path = public as $$
declare pl m_plantilla; id_ bigint;
begin
  perform m_soy(p_liga);
  if m_bloqueado() then raise exception 'Durante el torneo no se pueden hacer ofertas.'; end if;
  select * into pl from m_plantilla where liga = p_liga and jugador = p_jugador;
  if pl.jugador is null then raise exception 'Ese jugador no tiene dueño: búscalo en el mercado.'; end if;
  if pl.user_id = auth.uid() then raise exception 'Ese jugador ya es tuyo.'; end if;
  p_cantidad := round(p_cantidad, 1);
  if p_cantidad is null or p_cantidad <= 0 then raise exception 'Escribe cuántos millones ofreces.'; end if;
  if p_cantidad > (select caja from m_miembros where liga = p_liga and user_id = auth.uid()) then
    raise exception 'No tienes tanto dinero en caja.';
  end if;
  update m_ofertas set estado = 'cancelada', resuelta = now()
    where liga = p_liga and de = auth.uid() and jugador = p_jugador and estado = 'pendiente';
  insert into m_ofertas (liga, de, para, jugador, cantidad) values (p_liga, auth.uid(), pl.user_id, p_jugador, p_cantidad)
    returning id into id_;
  perform m_push(array[pl.user_id], '📩 Te han hecho una oferta', m_un(auth.uid()) || ' te ofrece ' || m_fmt(p_cantidad) || ' por ' || m_jn(p_jugador) || '. Tienes 48 h para responder.');
  return id_;
end $$;

create or replace function public.m_responder_oferta(p_oferta bigint, p_aceptar boolean) returns void
language plpgsql security definer set search_path = public as $$
declare o m_ofertas; cnt int; caja_ numeric; v numeric; fin boolean; gj char;
begin
  select * into o from m_ofertas where id = p_oferta for update;
  fin := m_fin(o.liga); gj := (select genero from m_jugadores where id = o.jugador);
  if o.id is null or o.para is distinct from auth.uid() then raise exception 'Esa oferta no es para ti.'; end if;
  if o.estado <> 'pendiente' then raise exception 'Esa oferta ya no está pendiente.'; end if;
  if o.creada < now() - make_interval(hours => m_cfg('oferta_h')::int) then raise exception 'Esa oferta ha caducado.'; end if;
  if o.de is null then   -- oferta de la propia liga: se vende y el jugador vuelve a quedar libre
    if not p_aceptar then update m_ofertas set estado = 'rechazada', resuelta = now() where id = o.id; return; end if;
    if not exists (select 1 from m_plantilla where liga = o.liga and jugador = o.jugador and user_id = auth.uid()) then
      raise exception 'Ese jugador ya no es tuyo.';
    end if;
    update m_miembros set caja = caja + o.cantidad where liga = o.liga and user_id = auth.uid();
    perform m_quitar_de_alineacion(o.liga, auth.uid(), o.jugador);
    delete from m_plantilla where liga = o.liga and jugador = o.jugador;
    update m_ofertas set estado = 'aceptada', resuelta = now() where id = o.id;
    update m_ofertas set estado = 'cancelada', resuelta = now() where liga = o.liga and jugador = o.jugador and estado = 'pendiente';
    delete from m_pujas where liga = o.liga and jugador = o.jugador;
    if fin then   -- Finals: vuelve al mercado de hoy
      update m_ligas set mercado = array_append(array_remove(mercado, o.jugador), o.jugador) where id = o.liga;
      perform m_fin_alinear(o.liga, auth.uid());
    end if;
    perform m_log(o.liga, 'vende', auth.uid(), null, o.jugador, o.cantidad);
    return;
  end if;
  if not p_aceptar then
    update m_ofertas set estado = 'rechazada', resuelta = now() where id = o.id;
    perform m_push(array[o.de], '❌ Oferta rechazada', m_un(o.para) || ' no acepta tu oferta por ' || m_jn(o.jugador) || '.');
    return;
  end if;
  if m_bloqueado() then raise exception 'Durante el torneo no se pueden cerrar traspasos.'; end if;
  if not exists (select 1 from m_plantilla where liga = o.liga and jugador = o.jugador and user_id = auth.uid()) then
    raise exception 'Ese jugador ya no es tuyo.';
  end if;
  if not exists (select 1 from m_miembros where liga = o.liga and user_id = o.de) then raise exception 'Ese mánager ya no está en la liga.'; end if;
  select count(*) into cnt from m_plantilla where liga = o.liga and user_id = o.de;
  if not fin and cnt >= m_cfg('plantilla') then raise exception 'Quien te hace la oferta tiene la plantilla llena.'; end if;
  select caja into caja_ from m_miembros where liga = o.liga and user_id = o.de;
  if fin then caja_ := caja_ + m_fin_valor_sale(o.liga, o.de, gj, o.jugador); end if;
  if caja_ < o.cantidad then raise exception 'Quien te hace la oferta ya no tiene ese dinero.'; end if;
  select valor into v from m_jugadores where id = o.jugador;
  update m_miembros set caja = caja + o.cantidad where liga = o.liga and user_id = auth.uid();
  update m_miembros set caja = caja - o.cantidad where liga = o.liga and user_id = o.de;
  perform m_quitar_de_alineacion(o.liga, auth.uid(), o.jugador);
  update m_plantilla set user_id = o.de, precio = o.cantidad, venta = null, desde = now(),
         clausula = round(greatest(o.cantidad, v) * m_cfg('clausula'), 1),
         protegido = now() + make_interval(days => m_tope(o.liga, 'proteccion')::int)
    where liga = o.liga and jugador = o.jugador;
  if fin then
    perform m_fin_soltar(o.liga, o.de, gj, o.jugador);
    perform m_fin_alinear(o.liga, o.de);
    perform m_fin_alinear(o.liga, auth.uid());
  end if;
  update m_ofertas set estado = 'aceptada', resuelta = now() where id = o.id;
  update m_ofertas set estado = 'cancelada', resuelta = now() where liga = o.liga and jugador = o.jugador and estado = 'pendiente';
  delete from m_pujas where liga = o.liga and jugador = o.jugador;
  perform m_log(o.liga, 'traspaso', auth.uid(), o.de, o.jugador, o.cantidad);
  perform m_push(array[o.de], '🤝 ¡Oferta aceptada!', m_jn(o.jugador) || ' es tuyo por ' || m_fmt(o.cantidad) || '.');
end $$;

create or replace function public.m_cancelar_oferta(p_oferta bigint) returns void
language plpgsql security definer set search_path = public as $$
begin
  update m_ofertas set estado = 'cancelada', resuelta = now() where id = p_oferta and de = auth.uid() and estado = 'pendiente';
  if not found then raise exception 'Esa oferta ya no está pendiente.'; end if;
end $$;

-- Cambia los jugadores que ya no están en el top 100 por otros del 41 al 100 (mismo lado y género), gratis (solo en ligas de hasta 16)
create or replace function public.m_reemplazar_fuera() returns int
language plpgsql security definer set search_path = public as $$
declare r record; nuevo int; n int := 0;
begin
  for r in select p.liga, p.user_id, p.jugador, j.genero, j.lado from m_plantilla p join m_jugadores j on j.id = p.jugador
           where coalesce(j.rank, 999) > m_cfg('top')
             -- en ligas de más de 16 mánagers se permiten jugadores fuera del top 100: no se tocan (ni en las del Finals)
             and (select count(*) from m_miembros m where m.liga = p.liga) <= 16 and not m_fin(p.liga) loop
    nuevo := m_escoger(r.liga, 41, 100, r.genero, r.lado, null);
    if nuevo is null then nuevo := m_escoger(r.liga, 1, 100, r.genero, r.lado, null); end if;
    continue when nuevo is null;
    delete from m_pujas where liga = r.liga and jugador = r.jugador;
    update m_plantilla set jugador = nuevo, precio = (select valor from m_jugadores where id = nuevo),
           clausula = round((select valor from m_jugadores where id = nuevo) * m_cfg('clausula'), 1),
           protegido = now() + make_interval(days => m_cfg('proteccion')::int), venta = null
      where liga = r.liga and jugador = r.jugador;
    update m_alineacion set jugadores = array_replace(jugadores, r.jugador, nuevo),
           capitan = case when capitan = r.jugador then nuevo else capitan end
      where liga = r.liga and user_id = r.user_id;
    update m_miembros set sobre = array_replace(sobre, r.jugador, nuevo) where liga = r.liga and user_id = r.user_id;
    perform m_log(r.liga, 'cambio', r.user_id, null, nuevo, null);
    n := n + 1;
  end loop;
  return n;
end $$;

-- --- Lo que hace GitHub (clave service_role) ------------------------------------------------
-- Foto de las alineaciones de todos para un torneo (con p_rehacer, sustituye la que hubiera)
create or replace function public.m_foto(p_torneo int, p_rehacer boolean) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if p_rehacer then delete from m_fotos where torneo = p_torneo; end if;
  insert into m_fotos (liga, user_id, torneo, jugadores, capitan, negativo)
    select a.liga, a.user_id, p_torneo,
           coalesce((select array_agg(x) from unnest(a.jugadores) x
                     where exists (select 1 from m_plantilla p where p.liga = a.liga and p.user_id = a.user_id and p.jugador = x)), '{}'),
           a.capitan, m.caja < 0
    from m_alineacion a join m_miembros m on m.liga = a.liga and m.user_id = a.user_id
  on conflict (liga, user_id, torneo) do nothing;
  get diagnostics n = row_count;
  return n;
end $$;

-- Excepción: con el torneo ya empezado, dejar alinear, ofertar y traspasar hasta p_hasta. Al llegar esa hora
-- (lo mira m_procesar_todas cada minuto) se rehace la foto de las alineaciones y vuelve el bloqueo.
-- Uso en el SQL Editor: select m_excepcion('2026-11-22 23:59 Europe/Madrid');
create or replace function public.m_excepcion(p_hasta timestamptz) returns text
language plpgsql security definer set search_path = public as $$
declare e m_estado;
begin
  select * into e from m_estado where id = 1;
  if not e.bloqueado then return 'No hay ningún torneo bloqueado: no hace falta excepción.'; end if;
  if p_hasta <= now() then raise exception 'La hora tiene que ser futura.'; end if;
  update m_estado set abierto_hasta = p_hasta where id = 1;
  perform m_push((select array_agg(distinct user_id) from m_miembros), '🔓 Alineaciones abiertas',
    'Excepción en el ' || coalesce(e.torneo_nombre, 'torneo') || ': puedes cambiar tu alineación y hacer ofertas hasta las '
    || to_char(p_hasta at time zone 'Europe/Madrid', 'HH24:MI') || ' (hora de España).');
  return 'Abierto hasta ' || to_char(p_hasta at time zone 'Europe/Madrid', 'DD/MM HH24:MI') || ' (hora de España)';
end $$;

-- Excepción para un solo mánager (por su nombre): puede cambiar su alineación durante p_horas horas.
-- Uso en el SQL Editor: select m_excepcion_usuario('Rubén González', 2);
create or replace function public.m_excepcion_usuario(p_nombre text, p_horas numeric) returns text
language plpgsql security definer set search_path = public as $$
declare u uuid; n int; h timestamptz := now() + make_interval(mins => round(p_horas * 60)::int);
begin
  select count(*) into n from perfiles where lower(nombre) = lower(btrim(p_nombre));
  if n = 1 then select id into u from perfiles where lower(nombre) = lower(btrim(p_nombre));
  else
    select count(*) into n from perfiles where translate(lower(nombre), 'áéíóúüñàèìòù', 'aeiouunaeiou') like '%' || translate(lower(btrim(p_nombre)), 'áéíóúüñàèìòù', 'aeiouunaeiou') || '%';
    if n <> 1 then
      raise exception 'Hay % mánagers con un nombre parecido a «%»: %', n, p_nombre,
        coalesce((select string_agg(nombre, ', ') from (select nombre from perfiles where translate(lower(nombre), 'áéíóúüñàèìòù', 'aeiouunaeiou') like '%' || translate(lower(btrim(p_nombre)), 'áéíóúüñàèìòù', 'aeiouunaeiou') || '%' order by nombre limit 15) z), 'ninguno');
    end if;
    select id into u from perfiles where translate(lower(nombre), 'áéíóúüñàèìòù', 'aeiouunaeiou') like '%' || translate(lower(btrim(p_nombre)), 'áéíóúüñàèìòù', 'aeiouunaeiou') || '%';
  end if;
  insert into m_excepciones (user_id, hasta) values (u, h) on conflict (user_id) do update set hasta = excluded.hasta;
  perform m_push(array[u], '🔓 Tu alineación está abierta',
    'Tienes hasta las ' || to_char(h at time zone 'Europe/Madrid', 'HH24:MI') || ' (hora de España) para cambiar tu alineación.');
  return m_un(u) || ' puede alinear hasta las ' || to_char(h at time zone 'Europe/Madrid', 'DD/MM HH24:MI') || ' (hora de España)';
end $$;

-- Excepción para una liga (por su nombre): sus mánagers pueden cambiar la alineación de esa liga hasta p_hasta.
-- Uso en el SQL Editor: select m_excepcion_liga('LIGA VÍBORA 1', '2026-11-23 21:30 Europe/Madrid');
create or replace function public.m_excepcion_liga(p_nombre text, p_hasta timestamptz) returns text
language plpgsql security definer set search_path = public as $$
declare l m_ligas; n int;
begin
  if p_hasta <= now() then raise exception 'La hora tiene que ser futura.'; end if;
  select count(*) into n from m_ligas where upper(nombre) = upper(btrim(p_nombre));
  if n <> 1 then
    raise exception 'Hay % ligas con ese nombre. Ligas parecidas: %', n,
      coalesce((select string_agg(nombre, ', ') from (select nombre from m_ligas
        where translate(lower(nombre), 'áéíóúüñ', 'aeiouun') like '%' || translate(lower(btrim(p_nombre)), 'áéíóúüñ', 'aeiouun') || '%' order by nombre limit 15) z), 'ninguna');
  end if;
  select * into l from m_ligas where upper(nombre) = upper(btrim(p_nombre));
  insert into m_excepciones_liga (liga, hasta) values (l.id, p_hasta) on conflict (liga) do update set hasta = excluded.hasta;
  perform m_push((select array_agg(user_id) from m_miembros where liga = l.id), '🔓 Alineaciones abiertas en «' || l.nombre || '»',
    'Excepción: puedes cambiar tu alineación hasta las ' || to_char(p_hasta at time zone 'Europe/Madrid', 'HH24:MI') || ' (hora de España).');
  return '«' || l.nombre || '»: ' || (select count(*) from m_miembros where liga = l.id) || ' mánagers pueden alinear hasta las '
         || to_char(p_hasta at time zone 'Europe/Madrid', 'DD/MM HH24:MI') || ' (hora de España)';
end $$;

-- Pasar todo lo de un mánager a otra cuenta (p. ej. su cuenta «sin email» a la de Google), por nombre.
-- Primero se simula (p_hacer = false) y dice qué movería; con p_hacer = true lo hace. La cuenta de destino se queda
-- con el nombre de la de origen. Si las dos están en la misma liga, no hace nada.
-- Uso: select m_mover_cuenta('alfredo2004', 'alfredo1903', false);
create or replace function public.m_mover_cuenta(p_de text, p_a text, p_hacer boolean) returns text
language plpgsql security definer set search_path = public as $$
declare a uuid; b uuid; nom text; ligas text; comun text;
begin
  select id, nombre into a, nom from perfiles where lower(nombre) = lower(btrim(p_de));
  select id into b from perfiles where lower(nombre) = lower(btrim(p_a));
  if a is null then raise exception 'No hay ningún mánager «%».', p_de; end if;
  if b is null then raise exception 'No hay ningún mánager «%».', p_a; end if;
  if a = b then raise exception 'Es el mismo mánager.'; end if;
  select string_agg(l.nombre, ', ') into comun from m_miembros x join m_miembros y on y.liga = x.liga join m_ligas l on l.id = x.liga
    where x.user_id = a and y.user_id = b;
  if comun is not null then raise exception 'Los dos están en la misma liga (%): habría que sacar antes a uno de ellos.', comun; end if;
  select coalesce(string_agg(l.nombre, ', '), 'ninguna') into ligas from m_miembros m join m_ligas l on l.id = m.liga where m.user_id = a;
  if not p_hacer then
    return 'SIMULACIÓN: se pasarían a la cuenta de «' || p_a || '» las ligas de «' || nom || '»: ' || ligas
      || '. Después «' || p_a || '» pasaría a llamarse «' || nom || '». Las ligas de «' || p_a || '»: '
      || coalesce((select string_agg(l.nombre, ', ') from m_miembros m join m_ligas l on l.id = m.liga where m.user_id = b), 'ninguna')
      || ', se quedan. Para hacerlo: select m_mover_cuenta(''' || p_de || ''', ''' || p_a || ''', true);';
  end if;
  -- la ficha de cada liga se copia primero a la cuenta nueva (equipo, pujas… dependen de ella) y la vieja se borra al final
  insert into m_miembros select * from jsonb_populate_recordset(null::m_miembros,
    (select jsonb_agg(to_jsonb(m) || jsonb_build_object('user_id', b)) from m_miembros m where m.user_id = a));
  update m_plantilla set user_id = b where user_id = a;
  update m_alineacion set user_id = b where user_id = a;
  update m_pujas set user_id = b where user_id = a;
  update m_fotos set user_id = b where user_id = a;
  update m_actividad set quien = b where quien = a;
  update m_actividad set otro = b where otro = a;
  update m_ofertas set de = b where de = a;
  update m_ofertas set para = b where para = a;
  update m_ligas set creador = b where creador = a;
  update m_mensajes set de = b where de = a;
  update m_mensajes set para = b where para = a;
  update m_chat_leido set canal = b::text where canal = a::text and not exists (select 1 from m_chat_leido z where z.liga = m_chat_leido.liga and z.user_id = m_chat_leido.user_id and z.canal = b::text);
  update m_chat_leido set user_id = b where user_id = a and not exists (select 1 from m_chat_leido z where z.liga = m_chat_leido.liga and z.user_id = b and z.canal = m_chat_leido.canal);
  update m_chat_bloqueos set user_id = b where user_id = a and not exists (select 1 from m_chat_bloqueos z where z.user_id = b and z.bloqueado = m_chat_bloqueos.bloqueado);
  update m_chat_bloqueos set bloqueado = b where bloqueado = a and not exists (select 1 from m_chat_bloqueos z where z.bloqueado = b and z.user_id = m_chat_bloqueos.user_id);
  update m_chat_denuncias set quien = b where quien = a and not exists (select 1 from m_chat_denuncias z where z.mensaje = m_chat_denuncias.mensaje and z.quien = b);
  update m_seguidos set user_id = b where user_id = a;
  delete from m_miembros where user_id = a;
  -- lo que quede de la cuenta vieja (avisos, recordatorios…) se borra con su perfil, y la nueva toma su nombre
  delete from perfiles where id = a;
  update perfiles set nombre = nom where id = b;
  return 'Hecho: la cuenta de «' || p_a || '» ahora se llama «' || nom || '» y tiene sus ligas (' || ligas || ').';
end $$;

-- Al acabar la excepción: nueva foto de las alineaciones y otra vez bloqueado
create or replace function public.m_cerrar_excepcion() returns void
language plpgsql security definer set search_path = public as $$
declare e m_estado; x record;
begin
  select * into e from m_estado where id = 1 for update;
  -- las de un solo mánager: su nueva foto para el torneo en juego
  for x in delete from m_excepciones where hasta <= now() returning user_id loop
    if e.bloqueado and e.torneo is not null then
      delete from m_fotos where torneo = e.torneo and user_id = x.user_id;
      insert into m_fotos (liga, user_id, torneo, jugadores, capitan, negativo)
        select a.liga, a.user_id, e.torneo,
               coalesce((select array_agg(j) from unnest(a.jugadores) j
                         where exists (select 1 from m_plantilla p where p.liga = a.liga and p.user_id = a.user_id and p.jugador = j)), '{}'),
               a.capitan, m.caja < 0
        from m_alineacion a join m_miembros m on m.liga = a.liga and m.user_id = a.user_id
        where a.user_id = x.user_id
      on conflict (liga, user_id, torneo) do nothing;
      perform m_push(array[x.user_id], '🔒 Alineación cerrada', 'Tu equipo para el ' || coalesce(e.torneo_nombre, 'torneo') || ' queda bloqueado. ¡Suerte!');
    end if;
  end loop;
  -- las de una liga: nueva foto de sus mánagers en esa liga
  for x in delete from m_excepciones_liga where hasta <= now() returning liga loop
    if e.bloqueado and e.torneo is not null then
      delete from m_fotos where torneo = e.torneo and liga = x.liga;
      insert into m_fotos (liga, user_id, torneo, jugadores, capitan, negativo)
        select a.liga, a.user_id, e.torneo,
               coalesce((select array_agg(j) from unnest(a.jugadores) j
                         where exists (select 1 from m_plantilla p where p.liga = a.liga and p.user_id = a.user_id and p.jugador = j)), '{}'),
               a.capitan, m.caja < 0
        from m_alineacion a join m_miembros m on m.liga = a.liga and m.user_id = a.user_id
        where a.liga = x.liga
      on conflict (liga, user_id, torneo) do nothing;
      perform m_push((select array_agg(user_id) from m_miembros where liga = x.liga), '🔒 Alineaciones cerradas',
                     'Tu equipo para el ' || coalesce(e.torneo_nombre, 'torneo') || ' queda bloqueado. ¡Suerte!');
    end if;
  end loop;
  if e.abierto_hasta is null or e.abierto_hasta > now() then return; end if;
  update m_estado set abierto_hasta = null where id = 1;
  if e.bloqueado and e.torneo is not null then
    perform m_foto(e.torneo, true);
    perform m_push((select array_agg(distinct user_id) from m_fotos where torneo = e.torneo),
                   '🔒 Alineaciones cerradas', 'Tu equipo para el ' || coalesce(e.torneo_nombre, 'torneo') || ' queda bloqueado. ¡Suerte!');
  end if;
end $$;

create or replace function public.m_bloquear(p_torneo int, p_nombre text) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  update m_estado set bloqueado = true, torneo = p_torneo, torneo_nombre = p_nombre, actualizado = now() where id = 1;
  insert into m_torneos (id, nombre) values (p_torneo, p_nombre) on conflict (id) do nothing;
  n := m_foto(p_torneo, false);
  perform m_push((select array_agg(distinct user_id) from m_fotos where torneo = p_torneo and not negativo),
                 '🔒 Empieza el ' || p_nombre, 'Tu equipo queda bloqueado. ¡Suerte!');
  perform m_push((select array_agg(distinct user_id) from m_fotos where torneo = p_torneo and negativo),
                 '⚠️ Empieza el ' || p_nombre, 'Empiezas en negativo: en este torneo no puntúas.');
  return n;
end $$;

create or replace function public.m_abrir() returns int
language plpgsql security definer set search_path = public as $$
declare t int; n int := 0;
begin
  select torneo into t from m_estado where id = 1;
  update m_estado set bloqueado = false, actualizado = now() where id = 1;
  if t is not null and exists (select 1 from m_torneos where id = t and not pagado) then
    update m_miembros m set caja = m.caja + round(m_cfg('por_punto') * m_pts_foto(f), 1)
      from m_fotos f where f.torneo = t and f.liga = m.liga and f.user_id = m.user_id and not f.negativo;
    get diagnostics n = row_count;
    update m_torneos set pagado = true where id = t;
    declare r record; nom text := (select nombre from m_torneos where id = t);
    begin
      for r in select f.user_id, string_agg('«' || l.nombre || '» ' || round(m_pts_foto(f))::text || ' pts', ' · ') as txt
               from m_fotos f join m_ligas l on l.id = f.liga where f.torneo = t group by f.user_id loop
        perform m_push(array[r.user_id], '🏁 Termina el ' || nom, r.txt || '. Cobras 0,2 M por punto.');
      end loop;
    end;
  end if;
  return n;
end $$;

create or replace function public.m_procesar_todas() returns int
language plpgsql security definer set search_path = public as $$
declare l uuid; n int := 0;
begin
  perform m_cerrar_excepcion();
  for l in select id from m_ligas where cierre <= now() loop
    perform m_procesar(l); n := n + 1;
  end loop;
  return n;
end $$;

-- El mánager activa o desactiva sus avisos del fantasy
create or replace function public.m_avisos_set(p_activo boolean) returns void
language sql security definer set search_path = public as $$
  insert into m_avisos (user_id, activo) values (auth.uid(), p_activo)
  on conflict (user_id) do update set activo = excluded.activo
$$;

-- Reloj: lo llama pg_cron cada minuto. Cierra los mercados a su hora y manda los avisos con hora.
create table if not exists public.m_avisos_prog (clave text primary key, enviado timestamptz not null default now());
alter table public.m_avisos_prog enable row level security;
create or replace function public.m_tick() returns void
language plpgsql security definer set search_path = public as $$
declare l record; e m_estado; r record;
begin
  perform m_procesar_todas();
  -- ===== Avisos programados (cada uno sale una sola vez: queda apuntado en m_avisos_prog) =====
  select * into e from m_estado where id = 1;
  -- Finals: «los clausulazos cierran a las …» (en las 8 h antes del cierre, que es 24 h antes del torneo)
  if m_modo() = 'finals' and e.proximo_bloqueo is not null
     and now() between e.proximo_bloqueo - interval '32 hours' and e.proximo_bloqueo - interval '24 hours'
     and not exists (select 1 from m_avisos_prog where clave = 'clausulas-' || e.proximo_bloqueo) then
    insert into m_avisos_prog (clave) values ('clausulas-' || e.proximo_bloqueo);
    perform m_push((select array_agg(distinct m.user_id) from m_miembros m join m_ligas lg on lg.id = m.liga where lg.formato = 'finals' and lg.clausulas),
      '🔒 Los clausulazos cierran a las ' || to_char((e.proximo_bloqueo - interval '24 hours') at time zone 'Europe/Madrid', 'HH24:MI'),
      'Últimas horas para robar jugadores con un clausulazo. Después, hasta el torneo, solo se ficha en el mercado.');
  end if;
  -- Sobre sin abrir 24 h después de entrar en la liga (una vez por liga)
  for r in select m.liga, m.user_id, lg.nombre from m_miembros m join m_ligas lg on lg.id = m.liga
           where not m.sobre_visto and m.unido < now() - interval '24 hours'
             and not exists (select 1 from m_avisos_prog x where x.clave = 'sobre-' || m.liga || '-' || m.user_id) limit 300 loop
    insert into m_avisos_prog (clave) values ('sobre-' || r.liga || '-' || r.user_id) on conflict do nothing;
    perform m_push(array[r.user_id], '🎁 Tu sobre sigue cerrado',
      'En «' || r.nombre || '» tienes un sobre sin abrir con tu primer jugador. ¡Ábrelo y empieza a fichar!');
  end loop;
  -- «Tu giro diario está listo»: un aviso por mánager (aunque esté en varias ligas), una vez por giro
  for r in select m.user_id, (array_agg(lg.nombre order by m.giro_ult))[1] as liga, count(*) as n
           from m_miembros m join m_ligas lg on lg.id = m.liga
           where m.giro_ult is not null and m.giro_ult <= now() - interval '24 hours' and not m.giro_avisado
           group by m.user_id limit 300 loop
    update m_miembros set giro_avisado = true where user_id = r.user_id and giro_ult <= now() - interval '24 hours';
    perform m_push(array[r.user_id], '🎡 Tu giro diario está listo',
                   case when r.n > 1 then 'Tienes ' || r.n || ' giros esperándote en tus ligas. ¡A por el premio!'
                        else 'Entra en «' || r.liga || '» y gira: puede tocarte hasta un jugador de 30 M.' end);
  end loop;
  -- «El mercado cierra en 10 minutos»
  for l in select * from m_ligas where cierre > now() and cierre <= now() + interval '10 minutes' and aviso10 is distinct from cierre loop
    update m_ligas set aviso10 = l.cierre where id = l.id;
    perform m_push((select array_agg(user_id) from m_miembros where liga = l.id), '⏰ El mercado cierra en 10 minutos',
                   'Últimos minutos para pujar en «' || l.nombre || '».');
  end loop;
  -- Ligas públicas: quien lleva 3 semanas sin abrirla sale (sus jugadores vuelven a quedar libres)
  for r in select m.liga, m.user_id, lg.nombre from m_miembros m join m_ligas lg on lg.id = m.liga
           where lg.publica and coalesce(m.visto, m.unido) < now() - make_interval(days => m_cfg('inactivo_dias')::int) limit 50 loop
    delete from m_pujas where liga = r.liga and user_id = r.user_id;
    delete from m_miembros where liga = r.liga and user_id = r.user_id;
    perform m_log(r.liga, 'sale', r.user_id, null, null, null);
    perform m_push(array[r.user_id], '👋 Has salido de «' || r.nombre || '»',
                   'Llevabas 3 semanas sin entrar y hemos dejado tu plaza a otro. Puedes volver a una liga pública cuando quieras.');
  end loop;
  -- Quien tiene nombre de mánager desde hace un día y no está en ninguna liga: un aviso (solo una vez)
  for r in select p.id from perfiles p
           where p.creado < now() - interval '1 day'
             and not exists (select 1 from m_miembros m where m.user_id = p.id)
             and not exists (select 1 from m_recordado x where x.user_id = p.id) limit 200 loop
    insert into m_recordado (user_id) values (r.id) on conflict do nothing;
    perform m_push(array[r.id], '🐍 Aún no tienes equipo',
                   'Entra en una liga pública con un toque, abre tu sobre y juega el próximo torneo.');
  end loop;
  -- Recordatorio unas horas antes de que se bloqueen las alineaciones
  select * into e from m_estado where id = 1;
  if e.proximo is not null and not e.bloqueado and e.aviso_bloqueo is distinct from e.proximo
     and now() between e.proximo_bloqueo - interval '7 hours' and e.proximo_bloqueo then
    update m_estado set aviso_bloqueo = e.proximo where id = 1;
    for r in select m.user_id,
                    bool_or(coalesce((select count(*) from unnest(a.jugadores) x
                                      where exists (select 1 from m_plantilla p where p.liga = m.liga and p.user_id = m.user_id and p.jugador = x)), 0)
                            < case when m_fin(m.liga) then 2 else 4 end) as incompleta,
                    bool_or(m.caja < 0) as negativo
             from m_miembros m left join m_alineacion a on a.liga = m.liga and a.user_id = m.user_id group by m.user_id loop
      perform m_push(array[r.user_id], '⏳ En unas horas empieza el ' || e.proximo_nombre,
        case when r.incompleta then 'Tu alineación está incompleta: complétala antes de que se bloquee.'
             when r.negativo then 'Estás en negativo: vende antes de que se bloquee o no puntuarás.'
             else 'Revisa tu alineación y tu Pala de Oro antes de que se bloquee.' end);
    end loop;
  end if;
end $$;

-- --- Modo Finals (se lanza a mano desde el SQL Editor) ---------------------------------------
create or replace function public.m_sinac(x text) returns text
language sql immutable as $$ select btrim(translate(lower(coalesce(x, '')), 'áéíóúüñàèìòùç', 'aeiouunaeiouc')) $$;

-- Marca a los jugadores del Finals por su nombre (separados por comas). GitHub los marca solo cuando
-- Padel API publica los inscritos; esto sirve si hay que hacerlo antes o corregir a alguien.
-- Uso: select m_finals_jugadores('Coello, Tapia, Galán, Chingotto, …');
create or replace function public.m_finals_jugadores(p_nombres text) returns text
language plpgsql security definer set search_path = public as $$
declare nom text; ids int[] := '{}'; n int; x int; malos text[] := '{}'; nm int; nf int;
begin
  foreach nom in array regexp_split_to_array(coalesce(p_nombres, ''), '\s*[,;\n]\s*') loop
    nom := btrim(nom);
    continue when nom = '';
    if nom ~ '^\d+$' then
      select count(*), min(id) into n, x from m_jugadores where id = nom::int;
    else
      -- nombre exacto (completo o corto); si no, que lo contenga. Entre varios, el único del top 100.
      select count(*), min(id) into n, x from m_jugadores where m_sinac(nombre) = m_sinac(nom) or m_sinac(corto) = m_sinac(nom);
      if n <> 1 then select count(*), min(id) into n, x from m_jugadores where m_sinac(nombre) like '%' || m_sinac(nom) || '%'; end if;
      if n > 1 then
        select count(*), min(id) into n, x from m_jugadores
          where (m_sinac(nombre) like '%' || m_sinac(nom) || '%' or m_sinac(corto) = m_sinac(nom)) and coalesce(rank, 999) <= 100;
      end if;
    end if;
    if n = 1 then ids := ids || x;
    else malos := malos || (nom || case when n = 0 then ' (no está)' else ' (hay ' || n || ')' end); end if;
  end loop;
  if cardinality(malos) > 0 then
    raise exception 'No sé quién es: %. Escribe el nombre completo, como sale en la app.', array_to_string(malos, ', ');
  end if;
  update m_jugadores set finals = (id = any(ids));
  select count(*) filter (where genero = 'M'), count(*) filter (where genero = 'F') into nm, nf from m_jugadores where finals;
  return nm || ' chicos y ' || nf || ' chicas en el Finals: '
    || (select string_agg(coalesce(corto, nombre), ', ' order by genero, valor desc) from m_jugadores where finals);
end $$;

-- Marca solos a los 16 primeros del ranking de cada sexo (el ranking que trae Padel API cada noche).
-- Primero enseña la lista (p_hacer = false) para compararla con la oficial; con p_hacer = true los marca.
-- Uso: select m_finals_ranking(false);   y luego   select m_finals_ranking(true);
create or replace function public.m_finals_ranking(p_hacer boolean) returns text
language plpgsql security definer set search_path = public as $$
declare n int := 16; ids int[]; txt text;
begin
  select array_agg(id) into ids from (
    select id, row_number() over (partition by genero order by rank, valor desc, id) as k
      from m_jugadores where rank is not null and genero in ('M', 'F')) z where k <= n;
  select string_agg(g || ': ' || l, E'\n') into txt from (
    select case genero when 'M' then 'Chicos' else 'Chicas' end g,
           string_agg(rank || '. ' || nombre, ', ' order by rank, valor desc, id) l
      from m_jugadores where id = any(ids) group by genero order by genero desc) z;
  if not p_hacer then
    return 'Se marcarían estos (los ' || n || ' primeros de cada ranking). Si cuadra con la lista oficial, '
      || 'repite con true:' || E'\n' || coalesce(txt, '(no hay ranking)');
  end if;
  if m_modo() = 'finals' then
    raise exception 'El Finals ya ha arrancado: para cambiar a alguien usa select m_finals_cambiar(''Sale'', ''Entra'');';
  end if;
  update m_jugadores set finals = (id = any(ids));
  return 'Marcados para el Finals:' || E'\n' || txt;
end $$;

-- Un jugador por su nombre (como en m_finals_jugadores); si no lo encuentra o hay varios, avisa.
create or replace function public.m_fin_uno(p_nom text) returns int
language plpgsql security definer set search_path = public as $$
declare n int; x int; nom text := btrim(coalesce(p_nom, ''));
begin
  if nom ~ '^\d+$' then select count(*), min(id) into n, x from m_jugadores where id = nom::int;
  else
    select count(*), min(id) into n, x from m_jugadores where m_sinac(nombre) = m_sinac(nom) or m_sinac(corto) = m_sinac(nom);
    if n <> 1 then select count(*), min(id) into n, x from m_jugadores where m_sinac(nombre) like '%' || m_sinac(nom) || '%'; end if;
    if n > 1 then
      select count(*), min(id) into n, x from m_jugadores
        where (m_sinac(nombre) like '%' || m_sinac(nom) || '%' or m_sinac(corto) = m_sinac(nom)) and coalesce(rank, 999) <= 100;
    end if;
  end if;
  if n <> 1 then raise exception 'No sé quién es «%»%. Escribe el nombre completo, como sale en la app.', nom, case when n = 0 then '' else ' (hay ' || n || ')' end; end if;
  return x;
end $$;

-- Un jugador del Finals se baja y entra su suplente (p. ej. select m_finals_cambiar('Galán', 'Leal');).
-- En todas las ligas del Finals el suplente ocupa su sitio: en el equipo de quien lo tenga (también como
-- Pala de Oro), en el mercado y en los sobres. Quien lo tenía recibe en caja la diferencia de valor, así
-- que no pierde nada; las pujas y ofertas por el que se baja se anulan. Antes de arrancar solo cambia la lista.
create or replace function public.m_finals_cambiar(p_sale text, p_entra text) returns text
language plpgsql security definer set search_path = public as $$
declare sale int := m_fin_uno(p_sale); entra int := m_fin_uno(p_entra); js m_jugadores; je m_jugadores;
  r record; dif numeric; nt int := 0; nm int := 0;
begin
  select * into js from m_jugadores where id = sale;
  select * into je from m_jugadores where id = entra;
  if not js.finals then raise exception '% no está en el Finals.', js.nombre; end if;
  if je.finals then raise exception '% ya está en el Finals.', je.nombre; end if;
  if js.genero <> je.genero then raise exception 'Tienen que ser del mismo sexo.'; end if;
  update m_jugadores set finals = (id = entra) where id in (sale, entra);
  dif := greatest(0, round(js.valor - je.valor, 1));
  for r in select p.liga, p.user_id from m_plantilla p join m_ligas l on l.id = p.liga
           where p.jugador = sale and l.formato = 'finals' loop
    update m_plantilla set jugador = entra, clausula = round(je.valor * m_cfg('clausula'), 1), venta = null
      where liga = r.liga and jugador = sale;
    update m_miembros set caja = caja + dif where liga = r.liga and user_id = r.user_id;
    perform m_push(array[r.user_id], '🔁 ' || coalesce(js.corto, js.nombre) || ' no juega el Finals',
      'Finalmente no participa: en tu equipo entra ' || coalesce(je.corto, je.nombre) || case when dif > 0 then ' y recibes ' || m_fmt(dif) || ' de compensación. ¡Aprovecha ese presupuesto extra en el mercado!' else '.' end);
    nt := nt + 1;
  end loop;
  update m_alineacion a set jugadores = array_replace(jugadores, sale, entra),
         capitan = case when capitan = sale then entra else capitan end
    from m_ligas l where l.id = a.liga and l.formato = 'finals' and (sale = any(a.jugadores) or a.capitan = sale);
  select count(*) into nm from m_ligas where formato = 'finals' and sale = any(mercado);
  update m_ligas set mercado = case when sale = any(mercado) then array_replace(mercado, sale, entra)
                                    when not exists (select 1 from m_plantilla p where p.liga = m_ligas.id and p.jugador = entra) then mercado || entra
                                    else mercado end
    where formato = 'finals';
  update m_miembros m set sobre = array_replace(sobre, sale, entra)
    from m_ligas l where l.id = m.liga and l.formato = 'finals' and sale = any(m.sobre);
  delete from m_pujas p using m_ligas l where l.id = p.liga and l.formato = 'finals' and p.jugador = sale;
  update m_ofertas o set estado = 'cancelada', resuelta = now()
    from m_ligas l where l.id = o.liga and l.formato = 'finals' and o.jugador = sale and o.estado = 'pendiente';
  update m_seguidos s set jugador = entra from m_ligas l
    where l.id = s.liga and l.formato = 'finals' and s.jugador = sale
      and not exists (select 1 from m_seguidos z where z.liga = s.liga and z.user_id = s.user_id and z.jugador = entra);
  delete from m_seguidos s using m_ligas l where l.id = s.liga and l.formato = 'finals' and s.jugador = sale;
  return js.nombre || ' sale y entra ' || je.nombre || '. '
    || case when m_modo() = 'finals' then 'Estaba en ' || nt || ' equipos (cada dueño recibe ' || m_fmt(dif) || ') y en el mercado de ' || nm || ' ligas.'
            else 'Aún no ha arrancado el Finals: solo cambia la lista.' end;
end $$;

-- Lista definitiva del Finals: deja en el Finals solo a estos jugadores (nombres separados por comas).
-- Quien tenga en su equipo a uno que se queda fuera lo pierde y recibe su valor exacto en la caja, con un aviso al móvil.
-- select m_finals_lista('Tapia, Coello, …', 'Josemaría, Bea González, …', false);  -- false = solo enseña qué haría
create or replace function public.m_finals_lista(p_m text, p_f text, p_hacer boolean default false) returns text
language plpgsql security definer set search_path = public as $$
declare ids int[] := '{}'; x text; j int; fuera int[]; dentro int[]; r record; nt int := 0; msg text; g char;
begin
  foreach x in array string_to_array(p_m, ',') loop j := m_fin_uno(x);
    if (select genero from m_jugadores where id = j) <> 'M' then raise exception '«%» no es un chico.', btrim(x); end if; ids := ids || j; end loop;
  foreach x in array string_to_array(p_f, ',') loop j := m_fin_uno(x);
    if (select genero from m_jugadores where id = j) <> 'F' then raise exception '«%» no es una chica.', btrim(x); end if; ids := ids || j; end loop;
  if (select count(distinct v) from unnest(ids) v) <> array_length(ids, 1) then raise exception 'Hay algún jugador repetido en la lista.'; end if;
  fuera := array(select id from m_jugadores where finals and not (id = any(ids)) order by genero, rank);
  dentro := array(select id from m_jugadores where not coalesce(finals, false) and id = any(ids) order by genero, rank);
  msg := 'Chicos: ' || (select count(*) from m_jugadores where id = any(ids) and genero = 'M') || ' · chicas: ' || (select count(*) from m_jugadores where id = any(ids) and genero = 'F')
    || E'\nLista: ' || (select string_agg(nombre, ', ' order by genero, rank) from m_jugadores where id = any(ids))
    || E'\nSalen: ' || coalesce((select string_agg(nombre, ', ') from m_jugadores where id = any(fuera)), 'nadie')
    || E'\nEntran: ' || coalesce((select string_agg(nombre, ', ') from m_jugadores where id = any(dentro)), 'nadie')
    || E'\nEquipos que pierden a alguien: ' || (select count(*) from m_plantilla p join m_ligas l on l.id = p.liga where l.formato = 'finals' and p.jugador = any(fuera));
  if not p_hacer then return msg || E'\n\nPara hacerlo: la misma consulta con true al final.'; end if;
  update m_jugadores set finals = (id = any(ids)) where finals or id = any(ids);
  -- quitar a los que salen de los equipos, con su valor a la caja y aviso
  for r in select p.liga, p.user_id, p.jugador, jj.valor, coalesce(jj.corto, jj.nombre) as nom, l.nombre as liga_nom
           from m_plantilla p join m_ligas l on l.id = p.liga join m_jugadores jj on jj.id = p.jugador
           where l.formato = 'finals' and p.jugador = any(fuera) loop
    perform m_quitar_de_alineacion(r.liga, r.user_id, r.jugador);
    delete from m_plantilla where liga = r.liga and jugador = r.jugador;
    update m_miembros set caja = caja + r.valor, sobre = array_remove(sobre, r.jugador) where liga = r.liga and user_id = r.user_id;
    perform m_push(array[r.user_id], '🔁 ' || r.nom || ' no juega el Finals',
      'Finalmente no participa, así que lo hemos quitado de tu equipo en «' || r.liga_nom || '» y te devolvemos su valor: ' || m_fmt(r.valor)
      || '. ¡Usa ese presupuesto para completar tu equipo en el mercado!');
    nt := nt + 1;
  end loop;
  delete from m_pujas p using m_ligas l where l.id = p.liga and l.formato = 'finals' and p.jugador = any(fuera);
  update m_ofertas o set estado = 'cancelada', resuelta = now()
    from m_ligas l where l.id = o.liga and l.formato = 'finals' and o.jugador = any(fuera) and o.estado = 'pendiente';
  delete from m_seguidos s using m_ligas l where l.id = s.liga and l.formato = 'finals' and s.jugador = any(fuera);
  -- mercado: fuera los que salen; los que entran, al mercado de cada liga del Finals
  update m_ligas l set mercado = array(select v from unnest(coalesce(l.mercado, '{}')) v where not (v = any(fuera)))
      || array(select d from unnest(dentro) d where not exists (select 1 from m_plantilla p where p.liga = l.id and p.jugador = d))
    where l.formato = 'finals';
  return msg || E'\n\nHecho: ' || nt || ' jugadores quitados de equipos y su valor devuelto.';
end $$;

-- Copia de los equipos de la temporada, guardada al arrancar el Finals (por si se quieren recuperar luego)
create table if not exists public.m_respaldo (
  guardado    timestamptz not null default now(),
  liga        uuid not null,
  liga_nombre text,
  user_id     uuid not null,
  caja        numeric(8,1),
  jugadores   jsonb,          -- [{jugador, precio, clausula}]
  alineacion  int[],
  capitan     int,
  primary key (guardado, liga, user_id)
);
alter table public.m_respaldo add column if not exists liga_genero char(1);
alter table public.m_respaldo enable row level security;

-- Pasa TODAS las ligas al formato del Finals: las de más de 15 se dividen a sorteo en ligas de 15 como mucho
-- (el creador se queda en la original, con el chat; las nuevas se llaman igual con «2», «3»…), se vacían los
-- equipos, se reparte a cada mánager un sobre de 1 jugador del Finals y la clasificación empieza de cero.
-- Primero se simula (p_hacer = false) y dice qué va a hacer; con p_hacer = true lo hace.
-- Uso: select m_finals_arrancar(false);   y luego   select m_finals_arrancar(true);
create or replace function public.m_finals_arrancar(p_hacer boolean) returns text
language plpgsql security definer set search_path = public as $$
declare nm int; nf int; l record; g int; k int; j int; i int; orden uuid[]; nombre_ text; nueva uuid; cod text; txt text := ''; u uuid;
  tope int := m_cfg('fin_miembros')::int; nligas int := 0; ndiv int := 0; nmov int := 0; nsob int := 0; ahora timestamptz := now();
begin
  select count(*) filter (where genero = 'M'), count(*) filter (where genero = 'F') into nm, nf from m_jugadores where finals;
  if nm < tope or nf < tope then
    raise exception 'Faltan los jugadores del Finals: hay % chicos y % chicas marcados y hacen falta 16 y 16. Márcalos con select m_finals_jugadores(''Nombre, Nombre, …'');', nm, nf;
  end if;
  for l in select lg.id, lg.nombre, (select count(*) from m_miembros m where m.liga = lg.id) as n from m_ligas lg order by lg.creada loop
    nligas := nligas + 1;
    if l.n > tope then
      g := ceil(l.n::numeric / tope)::int;
      txt := txt || '«' || l.nombre || '» (' || l.n || ' mánagers) se divide a sorteo en ' || g || ' ligas. ';
    end if;
  end loop;
  if not p_hacer then
    return 'SIMULACIÓN: ' || nligas || ' ligas pasan al Finals (' || nm || ' chicos y ' || nf || ' chicas). '
      || coalesce(nullif(txt, ''), 'Ninguna tiene más de ' || tope || ' mánagers. ')
      || 'Se vacían todos los equipos y cada mánager recibe un sobre de 1 jugador. Para hacerlo: select m_finals_arrancar(true);';
  end if;

  insert into m_config (clave, valor) values ('modo', 'finals') on conflict (clave) do update set valor = 'finals';
  -- 0) Copia de los equipos de la temporada (antes de nada: al cambiar de liga se borran)
  insert into m_respaldo (guardado, liga, liga_nombre, liga_genero, user_id, caja, jugadores, alineacion, capitan)
    select ahora, m.liga, lg.nombre, lg.genero, m.user_id, m.caja,
           (select coalesce(jsonb_agg(jsonb_build_object('jugador', p.jugador, 'precio', p.precio, 'clausula', p.clausula)), '[]')
              from m_plantilla p where p.liga = m.liga and p.user_id = m.user_id),
           a.jugadores, a.capitan
      from m_miembros m join m_ligas lg on lg.id = m.liga
      left join m_alineacion a on a.liga = m.liga and a.user_id = m.user_id
    on conflict do nothing;
  -- 1) Dividir a sorteo las ligas grandes (reparto por turnos: tamaños iguales o casi)
  for l in select lg.*, (select count(*) from m_miembros m where m.liga = lg.id) as n from m_ligas lg order by lg.creada loop
    continue when l.n <= tope;
    g := ceil(l.n::numeric / tope)::int;
    select array_agg(user_id order by (user_id = l.creador) desc, random()) into orden from m_miembros where liga = l.id;
    for k in 2..g loop
      loop
        cod := (select string_agg(substr('ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 1 + floor(random() * 32)::int, 1), '') from generate_series(1, 6));
        exit when not exists (select 1 from m_ligas where codigo = cod);
      end loop;
      -- nombre: «NOMBRE 2», «NOMBRE 3»… (el primer número libre del grupo)
      nombre_ := left(l.nombre, 27) || ' ' || k; j := k;
      while exists (select 1 from m_ligas x where x.nombre = nombre_ and (x.id = l.id or x.madre = l.id)) loop
        j := j + 1; nombre_ := left(l.nombre, 27) || ' ' || j;
      end loop;
      insert into m_ligas (nombre, codigo, genero, clausulas, hora, cierre, creador, publica, formato, desde, madre)
        values (nombre_, cod, 'X', l.clausulas, l.hora, l.cierre,
                case when l.publica then null else orden[k] end, l.publica, 'finals', ahora, l.id)
        returning id into nueva;
      i := k;
      while i <= cardinality(orden) loop
        u := orden[i];
        insert into m_miembros (liga, user_id, caja, unido, visto)
          select nueva, user_id, 0, unido, visto from m_miembros where liga = l.id and user_id = u;
        delete from m_miembros where liga = l.id and user_id = u;
        delete from m_seguidos where liga = l.id and user_id = u;
        delete from m_chat_leido where liga = l.id and user_id = u;
        perform m_log(nueva, 'entra', u, null, null, null);
        nmov := nmov + 1;
        i := i + g;
      end loop;
      perform m_push((select array_agg(user_id) from m_miembros where liga = nueva), '🏆 Tu liga para el Finals',
        'Ahora juegas en «' || nombre_ || '» (' || (select count(*) from m_miembros where liga = nueva) || ' mánagers). ¡Abre tu sobre!');
      ndiv := ndiv + 1;
    end loop;
  end loop;
  -- 2) Todas las ligas: mixtas, del Finals, equipos vacíos y clasificación desde cero
  update m_ligas set formato = 'finals', genero = 'X', desde = ahora, mercado = '{}';
  delete from m_pujas;
  delete from m_plantilla;
  delete from m_alineacion;
  update m_ofertas set estado = 'cancelada', resuelta = ahora where estado = 'pendiente';
  update m_miembros set sobre = '{}', sobre_visto = false, clausulazo = null, caja = 0;
  update m_torneos set pagado = true;   -- lo que quedara por cobrar de torneos anteriores ya no se paga
  -- 3) Un sobre a cada mánager (en orden al azar) y el mercado con todos los libres
  for l in select id from m_ligas loop
    for u in select user_id from m_miembros where liga = l.id order by random() loop
      perform m_dar_sobre_fin(l.id, u);
      nsob := nsob + 1;
    end loop;
    perform m_nuevo_mercado(l.id);
    perform m_log(l.id, 'finals', null, null, null, null);
  end loop;
  perform m_push((select array_agg(distinct user_id) from m_miembros), '🏆 ¡Llega el Finals!',
    'Tu liga empieza de cero: 1 chico + 1 chica. Abre tu sobre y pelea en el mercado por el otro.');
  return 'Hecho: ' || nligas || ' ligas en el Finals' || case when ndiv > 0 then ' (' || ndiv || ' nuevas al dividir, ' || nmov || ' mánagers movidos)' else '' end
    || ', ' || nsob || ' sobres repartidos.';
end $$;

-- Al acabar el Finals: cada mánager se queda en su liga (las ligas son siempre de 15) y recupera ahí el equipo,
-- la caja y la alineación que tenía al arrancar (m_respaldo). Quien entró durante el Finals recibe un sobre normal.
-- La clasificación empieza de cero. Primero se simula (p_hacer = false); con p_hacer = true se hace.
-- Uso: select m_finals_terminar(false);   y luego   select m_finals_terminar(true);
create or replace function public.m_finals_terminar(p_hacer boolean) returns text
language plpgsql security definer set search_path = public as $$
declare g timestamptz; r record; l record; u uuid; dest uuid; nvuelve int := 0; nnuevo int := 0; nborra int := 0; ahora timestamptz := now();
begin
  if m_modo() <> 'finals' then raise exception 'El Finals no está en marcha.'; end if;
  select max(guardado) into g from m_respaldo;
  if g is null then raise exception 'No hay copia de los equipos guardada.'; end if;
  if not p_hacer then
    select count(*) into nvuelve from m_respaldo rs
      where rs.guardado = g and exists (select 1 from m_miembros m join m_ligas x on x.id = m.liga
                                        where m.user_id = rs.user_id and (x.id = rs.liga or x.madre = rs.liga));
    return 'SIMULACIÓN: ' || nvuelve || ' mánagers recuperan su equipo de antes del Finals en la liga en la que están ahora. '
      || 'Quien entró durante el Finals recibe un sobre normal. Para hacerlo: select m_finals_terminar(true);';
  end if;

  update m_config set valor = 'normal' where clave = 'modo';
  update m_jugadores set finals = false where finals;
  delete from m_pujas;
  delete from m_plantilla;
  delete from m_alineacion;
  update m_ofertas set estado = 'cancelada', resuelta = ahora where estado = 'pendiente';
  -- 1) Ligas normales otra vez (de 15), cada una con el tipo que tenía la liga de la que salió, y clasificación desde cero
  update m_ligas lg set formato = 'normal', desde = ahora, mercado = '{}',
         genero = coalesce((select rs.liga_genero from m_respaldo rs where rs.guardado = g and rs.liga = coalesce(lg.madre, lg.id) limit 1), lg.genero);
  update m_miembros set sobre = '{}', sobre_visto = true, clausulazo = null, caja = 0;
  -- 2) Su equipo de antes, tal cual, en la liga en la que está ahora (la de siempre o la que le tocó al dividirla)
  for r in select * from m_respaldo rs where rs.guardado = g loop
    select m.liga into dest from m_miembros m join m_ligas x on x.id = m.liga
      where m.user_id = r.user_id and (x.id = r.liga or x.madre = r.liga) order by (x.id = r.liga) desc limit 1;
    continue when dest is null;   -- se fue de la liga durante el Finals
    insert into m_plantilla (liga, jugador, user_id, precio, clausula, protegido)
      select dest, (x->>'jugador')::int, r.user_id, (x->>'precio')::numeric, (x->>'clausula')::numeric, ahora
        from jsonb_array_elements(r.jugadores) x
        where exists (select 1 from m_jugadores j where j.id = (x->>'jugador')::int)
      on conflict do nothing;
    update m_miembros set caja = coalesce(r.caja, 0) where liga = dest and user_id = r.user_id;
    insert into m_alineacion (liga, user_id, jugadores, capitan)
      values (dest, r.user_id,
              coalesce((select array_agg(j order by k) from unnest(r.alineacion) with ordinality z(j, k) where exists (select 1 from m_plantilla p where p.liga = dest and p.user_id = r.user_id and p.jugador = j)), '{}'),
              case when exists (select 1 from m_plantilla p where p.liga = dest and p.user_id = r.user_id and p.jugador = r.capitan) then r.capitan end)
      on conflict (liga, user_id) do nothing;
    nvuelve := nvuelve + 1;
  end loop;
  -- 3) Quien no tiene equipo de antes (llegó durante el Finals): un sobre normal
  for l in select id from m_ligas loop
    for u in select m.user_id from m_miembros m where m.liga = l.id
               and not exists (select 1 from m_plantilla p where p.liga = l.id and p.user_id = m.user_id) loop
      perform m_dar_sobre(l.id, u);
      update m_miembros set sobre_visto = false where liga = l.id and user_id = u;
      nnuevo := nnuevo + 1;
    end loop;
  end loop;
  -- 4) Fuera las ligas vacías y mercado nuevo en las demás
  delete from m_ligas lg where not exists (select 1 from m_miembros m where m.liga = lg.id);
  get diagnostics nborra = row_count;
  for l in select id from m_ligas loop perform m_nuevo_mercado(l.id); end loop;
  perform m_push((select array_agg(distinct user_id) from m_miembros), '🏆 Se acabó el Finals',
    'Vuelves a tener tu equipo de antes, en tu liga. ¡Empieza la nueva temporada!');
  return 'Hecho: ' || nvuelve || ' equipos recuperados, ' || nnuevo || ' sobres nuevos para quien llegó en el Finals y '
    || nborra || ' ligas vacías borradas.';
end $$;

-- --- Permisos -------------------------------------------------------------------------------
alter table public.m_jugadores  enable row level security;
alter table public.m_estado     enable row level security;
alter table public.m_torneos    enable row level security;
alter table public.m_puntos     enable row level security;
alter table public.m_ligas      enable row level security;
alter table public.m_miembros   enable row level security;
alter table public.m_plantilla  enable row level security;
alter table public.m_alineacion enable row level security;
alter table public.m_pujas      enable row level security;
alter table public.m_fotos      enable row level security;
alter table public.m_actividad  enable row level security;
alter table public.m_ofertas    enable row level security;
alter table public.m_config     enable row level security;
alter table public.m_avisos     enable row level security;
alter table public.m_recordado  enable row level security;
alter table public.m_excepciones enable row level security;
alter table public.m_excepciones_liga enable row level security;
alter table public.m_mensajes       enable row level security;
alter table public.m_seguidos       enable row level security;
alter table public.m_foto_denuncias enable row level security;
alter table public.m_chat_leido     enable row level security;
alter table public.m_chat_bloqueos  enable row level security;
alter table public.m_chat_denuncias enable row level security;
-- Lectura libre de lo que es público; el resto, solo a través de las funciones
drop policy if exists leer on public.m_jugadores; create policy leer on public.m_jugadores for select using (true);
drop policy if exists leer on public.m_estado;    create policy leer on public.m_estado    for select using (true);
drop policy if exists leer on public.m_torneos;   create policy leer on public.m_torneos   for select using (true);
drop policy if exists leer on public.m_puntos;    create policy leer on public.m_puntos    for select using (true);

-- Las funciones internas y las de GitHub no las puede llamar nadie más
revoke execute on function public.m_soy(uuid), public.m_valor_plantilla(uuid, uuid), public.m_quitar_de_alineacion(uuid, uuid, int),
  public.m_log(uuid, text, uuid, uuid, int, numeric), public.m_libres(uuid), public.m_escoger(uuid, int, int, char, char, int[]),
  public.m_nuevo_mercado(uuid), public.m_dar_sobre(uuid, uuid), public.m_procesar(uuid), public.m_pts_foto(public.m_fotos),
  public.m_bloquear(int, text), public.m_foto(int, boolean), public.m_excepcion(timestamptz), public.m_excepcion_usuario(text, numeric), public.m_excepcion_liga(text, timestamptz), public.m_mover_cuenta(text, text, boolean), public.m_cerrar_excepcion(),
  public.m_abrir(), public.m_procesar_todas(), public.m_reemplazar_fuera(),
  public.m_push(uuid[], text, text), public.m_tick(), public.m_chat_sin_leer(uuid, uuid),
  public.m_fin(uuid), public.m_tope(uuid, text), public.m_fin_alinear(uuid, uuid), public.m_fin_soltar(uuid, uuid, char, int),
  public.m_fin_valor_sale(uuid, uuid, char, int), public.m_dar_sobre_fin(uuid, uuid),
  public.m_finals_jugadores(text), public.m_finals_arrancar(boolean) from public, anon, authenticated;
revoke execute on function public.m_finals_lista(text, text, boolean) from public, anon, authenticated;
grant execute on function public.m_finals_lista(text, text, boolean) to service_role;
revoke execute on function public.m_finals_ranking(boolean), public.m_finals_terminar(boolean), public.m_fin_uno(text), public.m_fin_hueco(uuid), public.m_finals_cambiar(text, text) from public, anon, authenticated;
grant execute on function public.m_finals_jugadores(text), public.m_finals_arrancar(boolean), public.m_finals_ranking(boolean), public.m_finals_cambiar(text, text), public.m_finals_terminar(boolean) to service_role;
grant execute on function public.m_modo() to anon, authenticated;
grant execute on function public.m_bloquear(int, text), public.m_foto(int, boolean), public.m_excepcion(timestamptz), public.m_excepcion_usuario(text, numeric), public.m_excepcion_liga(text, timestamptz), public.m_mover_cuenta(text, text, boolean), public.m_cerrar_excepcion(), public.m_abrir(), public.m_procesar_todas(), public.m_reemplazar_fuera(), public.m_tick() to service_role;
-- ===================== Invita y gana =====================
-- Cada mánager tiene su código de amigo. Quien entra nuevo puede escribir el código de quien le invitó
-- (al registrarse o desde su perfil, durante sus 7 primeros días). Cuando el invitado abre su primer sobre,
-- los dos ganan un giro extra. Quien invita gana como mucho 10 giros extra al mes por invitar.
alter table public.perfiles add column if not exists codigo text;
alter table public.perfiles add column if not exists giros_extra int not null default 0;
create unique index if not exists perfiles_codigo on public.perfiles (codigo);
create table if not exists public.m_invitados (
  invitado  uuid primary key references public.perfiles on delete cascade,
  padrino   uuid not null references public.perfiles on delete cascade,
  creado    timestamptz not null default now(),
  premiado  timestamptz
);
alter table public.m_invitados enable row level security;

-- Mi código (se crea la primera vez: letras del nombre + número)
create or replace function public.m_mi_codigo() returns text
language plpgsql security definer set search_path = public as $$
declare yo uuid := auth.uid(); c text; base text; i int := 0;
begin
  if yo is null then raise exception 'Entra en el fantasy primero.'; end if;
  select codigo into c from perfiles where id = yo;
  if c is not null then return c; end if;
  base := left(regexp_replace(upper(m_sinac((select nombre from perfiles where id = yo))), '[^A-Z0-9]', '', 'g'), 6);
  if length(base) < 3 then base := 'VIBORA'; end if;
  loop
    i := i + 1;
    c := base || (1 + floor(random() * case when i < 20 then 9 else 999 end))::int;
    exit when not exists (select 1 from perfiles where codigo = c);
  end loop;
  update perfiles set codigo = c where id = yo;
  return c;
end $$;

-- ¿De quién es este código? (para enseñar «✓ Marta7» al escribirlo)
create or replace function public.m_ver_codigo(p_codigo text) returns text
language sql stable security definer set search_path = public as $$
  select nombre from perfiles where codigo = upper(btrim(p_codigo)) and id <> auth.uid() $$;

-- Premio: cuando el invitado ha abierto su primer sobre
create or replace function public.m_invita_premio(p_invitado uuid) returns void
language plpgsql security definer set search_path = public as $$
declare iv m_invitados; n int;
begin
  select * into iv from m_invitados where invitado = p_invitado and premiado is null for update;
  if iv.invitado is null then return; end if;
  if not exists (select 1 from m_miembros where user_id = p_invitado and sobre_visto) then return; end if;
  update m_invitados set premiado = now() where invitado = p_invitado;
  update perfiles set giros_extra = giros_extra + 1 where id = p_invitado;
  select count(*) into n from m_invitados where padrino = iv.padrino and premiado > now() - interval '30 days' and invitado <> p_invitado;
  if n < 10 then
    update perfiles set giros_extra = giros_extra + 1 where id = iv.padrino;
    perform m_push(array[iv.padrino], '🎁 ¡' || m_un(p_invitado) || ' ya está dentro!',
      'Ha abierto su sobre gracias a tu invitación. Tienes un giro extra para usar en la liga que quieras.');
  end if;
end $$;

create or replace function public.m_poner_codigo(p_codigo text) returns text
language plpgsql security definer set search_path = public as $$
declare yo uuid := auth.uid(); pa uuid; nom text;
begin
  if yo is null then raise exception 'Entra en el fantasy primero.'; end if;
  if exists (select 1 from m_invitados where invitado = yo) then raise exception 'Ya pusiste el código de un amigo.'; end if;
  if (select creado from perfiles where id = yo) < now() - interval '7 days' then
    raise exception 'El código de amigo solo se puede poner en los 7 primeros días.'; end if;
  select id, nombre into pa, nom from perfiles where codigo = upper(btrim(p_codigo));
  if pa is null then raise exception 'Ese código no existe. Revísalo con tu amigo.'; end if;
  if pa = yo then raise exception 'No puedes usar tu propio código.'; end if;
  insert into m_invitados (invitado, padrino) values (yo, pa);
  perform m_invita_premio(yo);
  return nom;
end $$;

create or replace function public.m_invita_info() returns jsonb
language plpgsql security definer set search_path = public as $$
declare yo uuid := auth.uid();
begin
  if yo is null then raise exception 'Entra en el fantasy primero.'; end if;
  return jsonb_build_object('codigo', m_mi_codigo(),
    'giros_extra', (select giros_extra from perfiles where id = yo),
    'padrino', (select p.nombre from m_invitados i join perfiles p on p.id = i.padrino where i.invitado = yo),
    'puedo_poner', not exists (select 1 from m_invitados where invitado = yo) and (select creado from perfiles where id = yo) >= now() - interval '7 days',
    'mes', (select count(*) from m_invitados where padrino = yo and premiado > now() - interval '30 days'),
    'invitados', (select coalesce(jsonb_agg(jsonb_build_object('nombre', p.nombre, 'id', p.id, 'foto', p.foto_v, 'creado', i.creado, 'premiado', i.premiado) order by i.creado desc), '[]')
                  from m_invitados i join perfiles p on p.id = i.invitado where i.padrino = yo));
end $$;


-- ===================== Giro diario =====================
-- Cada mánager tiene un giro por liga cada 24 h exactas desde el último. El resultado lo decide el servidor.
--   Normal:    90 % 0,1 M · 8 % 0,5 M · 1,7 % 2 M · 0,3 % un jugador libre de 30 M o más
--   Racha (7.º día seguido): 50 % 0,5 M · 40,5 % 2 M · 8,5 % 5 M · 1 % jugador
-- Si no se puede dar el jugador (Finals, torneo en juego, plantilla llena o ninguno libre de 30 M), se dan 30 M.
alter table public.m_miembros add column if not exists giro_ult timestamptz;
alter table public.m_miembros add column if not exists giro_racha int not null default 0;
alter table public.m_miembros add column if not exists giro_avisado boolean not null default false;

drop function if exists public.m_giro(uuid);
create or replace function public.m_giro(p_liga uuid, p_extra boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare yo uuid := auth.uid(); m m_miembros; l m_ligas; r float8 := random(); racha int; mejor boolean;
        premio text := 'dinero'; cant numeric := 0; jug int; motivo text;
begin
  perform m_soy(p_liga);
  select * into m from m_miembros where liga = p_liga and user_id = yo for update;
  if p_extra then
    update perfiles set giros_extra = giros_extra - 1 where id = yo and giros_extra > 0;
    if not found then raise exception 'No te quedan giros extra.'; end if;
  elsif m.giro_ult is not null and now() < m.giro_ult + interval '24 hours' then
    raise exception 'Ya has hecho tu giro. El próximo estará listo en % h % min.',
      floor(extract(epoch from (m.giro_ult + interval '24 hours' - now())) / 3600)::int,
      floor(mod(extract(epoch from (m.giro_ult + interval '24 hours' - now()))::numeric, 3600) / 60)::int;
  end if;
  select * into l from m_ligas where id = p_liga;
  racha := case when m.giro_ult is not null and now() < m.giro_ult + interval '48 hours' then m.giro_racha + 1 else 1 end;
  if p_extra then racha := m.giro_racha; end if;   -- el giro extra no cuenta para la racha
  mejor := not p_extra and racha % 7 = 0;
  if not mejor then
    if r < 0.90 then cant := 0.1; elsif r < 0.98 then cant := 0.5; elsif r < 0.997 then cant := 2; else premio := 'jugador'; end if;
  else
    if r < 0.50 then cant := 0.5; elsif r < 0.905 then cant := 2; elsif r < 0.99 then cant := 5; else premio := 'jugador'; end if;
  end if;
  if premio = 'jugador' then
    if m_fin(p_liga) then motivo := 'En el Finals la plantilla es de 2: te llevas el dinero.';
    elsif m_bloqueado() then motivo := 'Con el torneo en juego no se puede fichar: te llevas el dinero.';
    elsif (select count(*) from m_plantilla where liga = p_liga and user_id = yo) >= m_cfg('plantilla') then motivo := 'Tienes la plantilla llena: te llevas el dinero.';
    else
      select j.id into jug from m_libres(p_liga) j
      where j.valor >= 30 and not (j.id = any(coalesce(l.mercado, '{}')))
        and not exists (select 1 from m_pujas pu where pu.liga = p_liga and pu.jugador = j.id)
      order by random() limit 1;
      if jug is null then motivo := 'No queda ningún jugador libre de 30 M o más: te llevas el dinero.'; end if;
    end if;
    if jug is null then premio := 'dinero'; cant := 30; end if;
  end if;
  if premio = 'jugador' then
    cant := (select valor from m_jugadores where id = jug);
    insert into m_plantilla (liga, jugador, user_id, precio, clausula, protegido)
      values (p_liga, jug, yo, 0, round(cant * m_cfg('clausula'), 1), now() + make_interval(days => m_tope(p_liga, 'proteccion')::int));
  else
    update m_miembros set caja = caja + cant where liga = p_liga and user_id = yo;
  end if;
  if not p_extra then
    update m_miembros set giro_ult = now(), giro_racha = racha, giro_avisado = false where liga = p_liga and user_id = yo;
  end if;
  if premio = 'jugador' or cant >= 2 then perform m_log(p_liga, 'giro', yo, null, jug, cant); end if;
  return jsonb_build_object('premio', premio, 'cantidad', cant, 'jugador', jug, 'racha', racha, 'mejorado', mejor,
                            'motivo', motivo, 'extra', p_extra, 'giros_extra', (select giros_extra from perfiles where id = yo));
end $$;

revoke execute on function public.m_giro(uuid, boolean), public.m_mi_codigo(), public.m_ver_codigo(text), public.m_poner_codigo(text), public.m_invita_info(), public.m_invita_premio(uuid) from public, anon;
revoke execute on function public.m_invita_premio(uuid) from authenticated;
grant execute on function public.m_giro(uuid, boolean), public.m_mi_codigo(), public.m_ver_codigo(text), public.m_poner_codigo(text), public.m_invita_info() to authenticated;

revoke execute on function public.m_crear_liga(text, char, boolean), public.m_ver_liga(text), public.m_unirse(text), public.m_unirse_publica(), public.m_salir(uuid),
  public.m_mis_ligas(), public.m_liga(uuid), public.m_sobre_visto(uuid), public.m_alinear(uuid, int[], int), public.m_pujar(uuid, int, numeric),
  public.m_retirar_puja(uuid, int), public.m_vender_ya(uuid, int), public.m_poner_venta(uuid, int, numeric),
  public.m_pagar_clausula(uuid, int), public.m_blindar(uuid, int, numeric),
  public.m_echar(uuid, uuid), public.m_ofertar(uuid, int, numeric), public.m_responder_oferta(bigint, boolean), public.m_cancelar_oferta(bigint), public.m_avisos_set(boolean), public.m_chat_enviar(uuid, uuid, text), public.m_chat(uuid, uuid, bigint), public.m_chats(uuid), public.m_chat_borrar(bigint), public.m_chat_bloquear(uuid, boolean), public.m_chat_denunciar(bigint), public.m_seguir(uuid, int, boolean), public.m_foto_perfil(bigint), public.m_denunciar_foto(uuid), public.m_borrar_cuenta() from public, anon;
grant execute on function public.m_crear_liga(text, char, boolean), public.m_ver_liga(text), public.m_unirse(text), public.m_unirse_publica(), public.m_salir(uuid),
  public.m_mis_ligas(), public.m_liga(uuid), public.m_sobre_visto(uuid), public.m_alinear(uuid, int[], int), public.m_pujar(uuid, int, numeric),
  public.m_retirar_puja(uuid, int), public.m_vender_ya(uuid, int), public.m_poner_venta(uuid, int, numeric),
  public.m_pagar_clausula(uuid, int), public.m_blindar(uuid, int, numeric),
  public.m_echar(uuid, uuid), public.m_ofertar(uuid, int, numeric), public.m_responder_oferta(bigint, boolean), public.m_cancelar_oferta(bigint), public.m_avisos_set(boolean), public.m_chat_enviar(uuid, uuid, text), public.m_chat(uuid, uuid, bigint), public.m_chats(uuid), public.m_chat_borrar(bigint), public.m_chat_bloquear(uuid, boolean), public.m_chat_denunciar(bigint), public.m_seguir(uuid, int, boolean), public.m_foto_perfil(bigint), public.m_denunciar_foto(uuid), public.m_borrar_cuenta() to authenticated;


-- Reloj de cada minuto (solo si la extensión pg_cron está activada: Database → Extensions)
do $$ begin
  if exists (select 1 from pg_extension where extname = 'pg_cron') then
    perform cron.schedule('vibora-fantasy', '* * * * *', 'select public.m_tick()');
  end if;
end $$;
