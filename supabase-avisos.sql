-- AVISOS DE VIDEOS NUEVOS
-- Pegar TODO en Supabase → SQL Editor → Run. Se puede ejecutar más de una vez.
-- Cada 30 minutos mira los canales de YouTube puestos en «Canales» y anota los videos nuevos.

create extension if not exists http with schema extensions;
create extension if not exists pg_cron;

create or replace function public.revisar_videos() returns integer
language plpgsql security definer set search_path = public, extensions as $$
declare
  canal record;
  video xml;
  canal_id text;
  lista text;
  vid text;
  publicado timestamptz;
  primera boolean;
  filas integer;
  total integer := 0;
  ns text[][] := array[array['a', 'http://www.w3.org/2005/Atom'], array['yt', 'http://www.youtube.com/xml/schemas/2015']];
begin
  for canal in
    select id, datos->>'name' as nombre, datos->>'link' as enlace from cosas
    where tipo = 'channels' and datos->>'link' ~* '^https://(www\.|m\.)?youtube\.com/'
  loop
    begin  -- si un canal falla, los demás se revisan igual
      canal_id := substring(canal.enlace from '/channel/(UC[A-Za-z0-9_-]{22})');
      if canal_id is null then  -- enlaces tipo youtube.com/@nombre
        canal_id := substring((http_get(canal.enlace)).content from 'channel_id=(UC[A-Za-z0-9_-]{22})');
      end if;
      continue when canal_id is null;

      lista := (http_get('https://www.youtube.com/feeds/videos.xml?channel_id=' || canal_id)).content;
      -- la primera vez se guardan con su fecha real, para no avisar de videos antiguos
      primera := not exists (select 1 from cosas where tipo = 'videos' and datos->>'canal' = canal.id);

      foreach video in array xpath('/a:feed/a:entry', lista::xml, ns) loop
        vid := (xpath('/a:entry/yt:videoId/text()', video, ns))[1]::text;
        publicado := (xpath('/a:entry/a:published/text()', video, ns))[1]::text::timestamptz;
        insert into cosas (id, tipo, dueno, datos, creado)
        values ('v_' || vid, 'videos', null, jsonb_build_object(
            -- al pasar a texto, el XML deja los símbolos como &amp; y aquí se devuelven
            'title', replace(replace(replace(replace(replace((xpath('/a:entry/a:title/text()', video, ns))[1]::text,
                     '&lt;', '<'), '&gt;', '>'), '&quot;', '"'), '&apos;', ''''), '&amp;', '&'),
            'link', 'https://www.youtube.com/watch?v=' || vid,
            'channel', canal.nombre,
            'canal', canal.id),
          case when primera then publicado else now() end)
        on conflict (id) do nothing;
        get diagnostics filas = row_count;
        total := total + filas;
      end loop;
    exception when others then
      raise warning 'No se pudo revisar el canal %: %', canal.nombre, sqlerrm;
    end;
  end loop;
  return total;
end $$;
revoke execute on function public.revisar_videos() from public, anon, authenticated;

select cron.schedule('revisar-videos', '*/30 * * * *', 'select public.revisar_videos()');

-- primera revisión ahora mismo
select public.revisar_videos() as videos_encontrados;
