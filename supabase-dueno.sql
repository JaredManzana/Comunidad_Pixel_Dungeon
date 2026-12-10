-- SOLO EL DUEÑO (JaredManzana) puede borrar cuentas y cambiar rangos.
-- Pegar TODO en Supabase → SQL Editor → Run.

alter table public.perfiles add column if not exists dueno boolean not null default false;

create or replace function public.es_dueno() returns boolean
language sql stable security definer set search_path = public as
$$ select exists (select 1 from perfiles where id = auth.uid() and dueno) $$;

create or replace function public.cuidar_perfil() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  -- desde la página (desde el SQL Editor se puede todo)
  if auth.uid() is not null then
    new.dueno := old.dueno;
    if not es_admin() then new.bloqueado := old.bloqueado; end if;
    if not es_dueno() then new.rol := old.rol; new.nombre := old.nombre; end if;
    if old.dueno then new.rol := 'admin'; new.bloqueado := false; end if;
  end if;
  return new;
end $$;

create or replace function public.borrar_cuenta(cuenta uuid) returns void
language plpgsql security definer set search_path = public as $$
begin
  if not es_dueno() then raise exception 'Solo el dueño puede borrar cuentas'; end if;
  if cuenta = auth.uid() then raise exception 'No puedes borrar tu propia cuenta'; end if;
  delete from auth.users where id = cuenta;
end $$;
revoke execute on function public.borrar_cuenta(uuid) from public, anon;
grant execute on function public.borrar_cuenta(uuid) to authenticated;

update public.perfiles set dueno = true, rol = 'admin', bloqueado = false where lower(nombre) = 'jaredmanzana';

select nombre as dueno_de_la_pagina from public.perfiles where dueno;
