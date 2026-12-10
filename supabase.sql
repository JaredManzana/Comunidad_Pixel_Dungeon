-- COMUNIDAD DE PIXEL DUNGEON
-- Pegar TODO esto en Supabase → SQL Editor → Run. Se puede ejecutar más de una vez.

create table if not exists public.perfiles (
  id uuid primary key references auth.users on delete cascade,
  nombre text not null,
  rol text not null default 'user' check (rol in ('user','admin')),
  bloqueado boolean not null default false,
  datos jsonb not null default '{}' check (octet_length(datos::text) < 20000),
  creado timestamptz not null default now()
);
create unique index if not exists nombre_unico on public.perfiles (lower(nombre));

-- publicaciones, mods, guías, comentarios, historias... (el tipo dice qué es cada fila)
create table if not exists public.cosas (
  id text primary key check (id ~ '^[A-Za-z0-9_-]{1,40}$'),
  tipo text not null,
  dueno uuid default auth.uid() references auth.users on delete cascade,
  datos jsonb not null check (octet_length(datos::text) < 60000),
  creado timestamptz not null default now()
);
-- reacciones, votos, me gusta y reportes: una fila por persona
create table if not exists public.marcas (
  destino text not null check (destino ~ '^[A-Za-z0-9_-]{1,40}$'),
  clase text not null check (clase in ('react','vote','like','report')),
  usuario uuid not null default auth.uid() references auth.users on delete cascade,
  valor text not null check (length(valor) < 20),
  primary key (destino, clase, usuario)
);

create or replace function public.es_admin() returns boolean
language sql stable security definer set search_path = public as
$$ select exists (select 1 from perfiles where id = auth.uid() and rol = 'admin' and not bloqueado) $$;

create or replace function public.activo() returns boolean
language sql stable security definer set search_path = public as
$$ select exists (select 1 from perfiles where id = auth.uid() and not bloqueado) $$;

-- al crear una cuenta se crea su perfil
create or replace function public.nuevo_perfil() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  insert into perfiles (id, nombre, datos) values (
    new.id,
    left(coalesce(nullif(trim(new.raw_user_meta_data->>'nombre'), ''), split_part(new.email, '@', 1)), 20),
    jsonb_build_object('av', case when new.raw_user_meta_data->>'av' ~ '^[0-5]$' then (new.raw_user_meta_data->>'av')::int else 0 end)
  );
  return new;
end $$;
drop trigger if exists al_crear_cuenta on auth.users;
create trigger al_crear_cuenta after insert on auth.users for each row execute function public.nuevo_perfil();

-- nadie puede hacerse admin ni desbloquearse solo
create or replace function public.cuidar_perfil() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and not es_admin() then
    new.rol := old.rol; new.bloqueado := old.bloqueado; new.nombre := old.nombre;
  end if;
  return new;
end $$;
drop trigger if exists cuidar_perfil on public.perfiles;
create trigger cuidar_perfil before update on public.perfiles for each row execute function public.cuidar_perfil();

-- solo un admin puede fijar publicaciones
create or replace function public.cuidar_fijado() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and not es_admin() then
    new.datos := (new.datos - 'pinned') || case when old.datos ? 'pinned' then jsonb_build_object('pinned', old.datos->'pinned') else '{}'::jsonb end;
  end if;
  return new;
end $$;
drop trigger if exists cuidar_fijado on public.cosas;
create trigger cuidar_fijado before update on public.cosas for each row execute function public.cuidar_fijado();

-- al borrar algo se borran sus comentarios y reacciones
create or replace function public.limpiar() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  delete from marcas where destino = old.id;
  delete from cosas where tipo = 'comments' and (datos->>'target' = old.id or datos->>'parent' = old.id);
  return old;
end $$;
drop trigger if exists limpiar on public.cosas;
create trigger limpiar after delete on public.cosas for each row execute function public.limpiar();

-- contar descargas (también de invitados)
create or replace function public.sumar_descarga(mod_id text) returns void
language sql security definer set search_path = public as
$$ update cosas set datos = jsonb_set(datos, '{downloads}', to_jsonb(coalesce((datos->>'downloads')::int, 0) + 1)) where id = mod_id and tipo = 'mods' $$;

-- PERMISOS
alter table public.perfiles enable row level security;
alter table public.cosas enable row level security;
alter table public.marcas enable row level security;
grant usage on schema public to anon, authenticated;
grant select on public.perfiles, public.cosas, public.marcas to anon, authenticated;
grant insert, update, delete on public.cosas, public.marcas to authenticated;
grant update on public.perfiles to authenticated;
grant execute on function public.sumar_descarga(text), public.es_admin(), public.activo() to anon, authenticated;

drop policy if exists ver on public.perfiles;
create policy ver on public.perfiles for select using (true);
drop policy if exists editar on public.perfiles;
create policy editar on public.perfiles for update to authenticated using (id = auth.uid() or public.es_admin());

drop policy if exists ver on public.cosas;
create policy ver on public.cosas for select using (
  tipo <> 'photos' or datos->>'ok' = 'true' or dueno = auth.uid() or public.es_admin());
drop policy if exists crear on public.cosas;
create policy crear on public.cosas for insert to authenticated with check (
  public.es_admin() or (
    public.activo() and dueno = auth.uid()
    and tipo in ('opinions','stories','comments','requests','guides','photos')
    and coalesce(datos->>'pinned', 'false') = 'false'
    and (tipo <> 'photos' or datos->>'ok' = 'false')
    and (tipo <> 'requests' or datos->>'status' = 'Pendiente')));
drop policy if exists editar on public.cosas;
create policy editar on public.cosas for update to authenticated
  using (public.es_admin() or (public.activo() and dueno = auth.uid() and tipo in ('opinions','guides')))
  with check (public.es_admin() or (dueno = auth.uid() and tipo in ('opinions','guides')));
drop policy if exists borrar on public.cosas;
create policy borrar on public.cosas for delete to authenticated using (public.es_admin() or dueno = auth.uid());

drop policy if exists ver on public.marcas;
create policy ver on public.marcas for select using (clase <> 'report' or usuario = auth.uid() or public.es_admin());
drop policy if exists crear on public.marcas;
create policy crear on public.marcas for insert to authenticated with check (usuario = auth.uid() and public.activo());
drop policy if exists editar on public.marcas;
create policy editar on public.marcas for update to authenticated using (usuario = auth.uid()) with check (usuario = auth.uid() and public.activo());
drop policy if exists borrar on public.marcas;
create policy borrar on public.marcas for delete to authenticated using (usuario = auth.uid() or public.es_admin());

-- IMÁGENES (máximo 1 MB cada una)
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('imagenes', 'imagenes', true, 1048576, array['image/jpeg','image/png'])
on conflict (id) do nothing;
drop policy if exists subir_imagen on storage.objects;
create policy subir_imagen on storage.objects for insert to authenticated with check (
  bucket_id = 'imagenes' and (storage.foldername(name))[1] = auth.uid()::text and public.activo());
drop policy if exists borrar_imagen on storage.objects;
create policy borrar_imagen on storage.objects for delete to authenticated using (
  bucket_id = 'imagenes' and ((storage.foldername(name))[1] = auth.uid()::text or public.es_admin()));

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

-- CONTENIDO INICIAL
insert into public.cosas (id, tipo, dueno, datos) values ('p1', 'posts', null, $j${"title":"¡Bienvenidos a la comunidad!","text":"Este es nuestro rincón de la mazmorra. Aquí van las noticias y los anuncios.\n\nCrea tu cuenta para comentar, reaccionar, pedir mods, subir tus partidas y escribir guías.","cover":"sewers","video":"","pinned":true}$j$::jsonb) on conflict (id) do nothing;
insert into public.cosas (id, tipo, dueno, datos) values ('p2', 'posts', null, $j${"title":"¿Qué mod quieres que traduzcamos?","text":"Entra a «Pedidos», escribe el tuyo o vota por el que más te guste. El más votado va primero.","cover":"mage","video":"","pinned":false}$j$::jsonb) on conflict (id) do nothing;
insert into public.cosas (id, tipo, dueno, datos) values ('m1', 'mods', null, $j${"name":"Mod de ejemplo (Android)","version":"1.0","platforms":"android","lang":"Español","author":"Nombre del autor","cover":"warrior","desc":"Esta ficha es de muestra. Un admin puede editarla o borrarla.","changes":"Primera versión.","apk":"","jar":"","downloads":0}$j$::jsonb) on conflict (id) do nothing;
insert into public.cosas (id, tipo, dueno, datos) values ('m2', 'mods', null, $j${"name":"Mod de ejemplo (PC)","version":"0.5","platforms":"pc","lang":"Inglés","author":"Nombre del autor","cover":"caves","desc":"Otra ficha de muestra, esta vez para computadora.","changes":"Primera versión.","apk":"","jar":"","downloads":0}$j$::jsonb) on conflict (id) do nothing;
insert into public.cosas (id, tipo, dueno, datos) values ('e1', 'polls', null, $j${"q":"¿Cuál es tu héroe favorito?","options":["Guerrero","Mago","Pícaro","Cazadora","Duelista","Clérigo"],"open":true}$j$::jsonb) on conflict (id) do nothing;
insert into public.cosas (id, tipo, dueno, datos) values ('c1', 'channels', null, $j${"name":"Mi canal","desc":"Edita este canal desde el panel de admin.","link":"","video":"","av":0}$j$::jsonb) on conflict (id) do nothing;
insert into public.cosas (id, tipo, dueno, datos) values ('c2', 'channels', null, $j${"name":"Canal de un colega","desc":"Edita este canal desde el panel de admin.","link":"","video":"","av":3}$j$::jsonb) on conflict (id) do nothing;
insert into public.cosas (id, tipo, dueno, datos) values ('g1', 'guides', null, $j${"title":"Consejos para tus primeras partidas","cat":"Principiantes","text":"1. No bebas pociones desconocidas en medio de una pelea.\n2. Usa las puertas para pelear contra un enemigo a la vez.\n3. Guarda comida para los pisos de abajo.\n4. Mejora un arma y una armadura antes de repartir tus pergaminos."}$j$::jsonb) on conflict (id) do nothing;
insert into public.cosas (id, tipo, dueno, datos) values ('config', 'config', null, $j${"whatsapp":""}$j$::jsonb) on conflict (id) do nothing;

select 'LISTO' as resultado;
