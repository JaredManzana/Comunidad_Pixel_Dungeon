-- SHATTERED KNIGHT en el ranking de la comunidad
-- Pegar TODO en Supabase -> SQL Editor -> Run. Se puede ejecutar más de una vez.
-- Requiere haber ejecutado antes supabase.sql y supabase-juegos.sql.

-- 1. aceptar el juego nuevo en la tabla de partidas
alter table public.partidas drop constraint if exists partidas_juego_check;
alter table public.partidas add constraint partidas_juego_check
  check (juego in ('pueblos','batalla-naval','shattered-ancient','coronas-de-niebla','siesta-de-cangrejos','tesoro-rey-rata','duenos-de-la-mazmorra','shattered-knight'));

-- 2. límites para que nadie suba récords imposibles
--    Fácil a Calvario: tiempo de victoria en segundos (de 45 s a 10 h) · Imposible y Avalancha: pisos o jefes (hasta 500)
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

select 'LISTO' as resultado;
