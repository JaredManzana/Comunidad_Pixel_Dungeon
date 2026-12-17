-- JUEGOS + CUENTAS (récords, partidas, conectados e invitaciones)
-- Pegar TODO esto en Supabase → SQL Editor → Run. Se puede ejecutar más de una vez.
-- Requiere haber ejecutado antes supabase.sql (usa las funciones activo() y es_admin()).

-- 1. PARTIDAS: una fila por partida terminada o por récord
create table if not exists public.partidas (
  id bigint generated always as identity primary key,
  usuario uuid not null default auth.uid() references auth.users on delete cascade,
  juego text not null check (juego in ('pueblos','batalla-naval','shattered-ancient','coronas-de-niebla','siesta-de-cangrejos','tesoro-rey-rata','duenos-de-la-mazmorra','shattered-knight')),
  resultado text not null check (resultado in ('victoria','derrota','record')),
  puntaje numeric not null default 0 check (puntaje >= 0 and puntaje <= 1000000),
  detalle jsonb not null default '{}' check (octet_length(detalle::text) < 1500),
  creado timestamptz not null default now()
);
create index if not exists partidas_ranking on public.partidas (juego, resultado, puntaje);
create index if not exists partidas_usuario on public.partidas (usuario, creado desc);

-- protección básica: límites razonables y no más de una partida cada 3 segundos
create or replace function public.cuidar_partida() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.usuario is distinct from auth.uid() then raise exception 'solo tu propia cuenta'; end if;
  if not activo() then raise exception 'cuenta bloqueada o sin perfil'; end if;
  if new.resultado = 'record' then
    if new.juego = 'siesta-de-cangrejos' and (new.puntaje < 3 or new.puntaje > 36000) then raise exception 'tiempo imposible'; end if;
    if new.juego = 'tesoro-rey-rata' and new.puntaje > 20000 then raise exception 'puntaje imposible'; end if;
    if new.juego = 'shattered-knight' then
      if new.detalle->>'modo' in ('imposible','avalancha') then
        if new.puntaje > 500 then raise exception 'puntaje imposible'; end if;
      elsif new.puntaje < 45 or new.puntaje > 36000 then raise exception 'tiempo imposible'; end if;
    end if;
  end if;
  if exists (select 1 from partidas where usuario = new.usuario and juego = new.juego and creado > now() - interval '3 seconds') then
    raise exception 'demasiado rápido';
  end if;
  return new;
end $$;
drop trigger if exists cuidar_partida on public.partidas;
create trigger cuidar_partida before insert on public.partidas for each row execute function public.cuidar_partida();

-- resumen por jugador, juego y modo (para el ranking)
create or replace view public.resumen_jugadores as
select usuario, juego, coalesce(detalle->>'modo', '') as modo,
  count(*) filter (where resultado in ('victoria','derrota')) as jugadas,
  count(*) filter (where resultado = 'victoria') as victorias,
  max(puntaje) filter (where resultado = 'record') as mejor_max,
  min(puntaje) filter (where resultado = 'record') as mejor_min
from public.partidas group by usuario, juego, coalesce(detalle->>'modo', '');

-- 2. CONECTADOS: quién está en línea y en qué sala (se llena con latido())
create table if not exists public.conectados (
  usuario uuid primary key references auth.users on delete cascade,
  visto timestamptz not null default now(),
  juego text check (juego is null or juego ~ '^[a-z-]{1,40}$'),
  sala text check (sala is null or sala ~ '^[A-Za-z0-9_-]{1,40}$')
);
create or replace function public.latido(p_juego text, p_sala text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not activo() then return; end if;
  insert into conectados (usuario, visto, juego, sala) values (auth.uid(), now(), nullif(p_juego, ''), nullif(p_sala, ''))
  on conflict (usuario) do update set visto = now(), juego = nullif(p_juego, ''), sala = nullif(p_sala, '');
end $$;

-- 3. INVITACIONES a una sala de un juego
create table if not exists public.invitaciones (
  id bigint generated always as identity primary key,
  de uuid not null default auth.uid() references auth.users on delete cascade,
  para uuid not null references auth.users on delete cascade,
  juego text not null check (juego ~ '^[a-z-]{1,40}$'),
  sala text not null check (sala ~ '^[A-Za-z0-9_-]{1,40}$'),
  creado timestamptz not null default now()
);
create index if not exists invitaciones_para on public.invitaciones (para, creado desc);
create or replace function public.cuidar_invitacion() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not activo() then raise exception 'cuenta bloqueada o sin perfil'; end if;
  if (select count(*) from invitaciones where de = new.de and creado > now() - interval '1 minute') >= 10 then
    raise exception 'demasiadas invitaciones';
  end if;
  return new;
end $$;
drop trigger if exists cuidar_invitacion on public.invitaciones;
create trigger cuidar_invitacion before insert on public.invitaciones for each row execute function public.cuidar_invitacion();

-- PERMISOS
alter table public.partidas enable row level security;
alter table public.conectados enable row level security;
alter table public.invitaciones enable row level security;
grant select on public.partidas, public.resumen_jugadores to anon, authenticated;
grant insert on public.partidas to authenticated;
grant select on public.conectados to authenticated;
grant select, insert, delete on public.invitaciones to authenticated;
grant execute on function public.latido(text, text) to authenticated;

drop policy if exists ver on public.partidas;
create policy ver on public.partidas for select using (true);
drop policy if exists crear on public.partidas;
create policy crear on public.partidas for insert to authenticated with check (usuario = auth.uid());
-- (borrar partidas solo lo hace un admin desde el panel de Supabase)

drop policy if exists ver on public.conectados;
create policy ver on public.conectados for select to authenticated using (public.activo());

drop policy if exists ver on public.invitaciones;
create policy ver on public.invitaciones for select to authenticated using (para = auth.uid() or de = auth.uid());
drop policy if exists crear on public.invitaciones;
create policy crear on public.invitaciones for insert to authenticated with check (de = auth.uid());
drop policy if exists borrar on public.invitaciones;
create policy borrar on public.invitaciones for delete to authenticated using (para = auth.uid() or de = auth.uid());

select 'LISTO' as resultado;
