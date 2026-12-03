-- Kør hele filen i Supabase: SQL Editor -> New query -> Run
-- VIGTIGT: ret værtskoden her, før du kører (mindst 12 tegn)
create table hemmelig (kode text not null);
insert into hemmelig values ('RET-MIG-til-din-egen-kode');

create table svar (
  id bigint generated always as identity primary key,
  q int not null check (q between 0 and 4),
  parent bigint references svar(id) on delete cascade,
  tekst text not null check (char_length(tekst) between 1 and 280),
  skjult boolean not null default false
);
create table stemmer (
  svar_id bigint references svar(id) on delete cascade,
  enhed text check (char_length(enhed) <= 64),
  primary key (svar_id, enhed)
);

-- Ingen direkte adgang til tabellerne; alt går gennem funktionerne herunder
alter table hemmelig enable row level security;
alter table svar enable row level security;
alter table stemmer enable row level security;

create function er_vaert(k text) returns boolean language sql security definer set search_path = public as
$$ select exists(select 1 from hemmelig where kode = k and kode not like 'RET-MIG%' and char_length(kode) >= 12) $$;

create function hent(enhed_id text, vaertskode text default '') returns json language sql security definer set search_path = public as
$$ select json_build_object('vaert', er_vaert(vaertskode), 'svar', coalesce((
     select json_agg(json_build_object('id', s.id, 'q', s.q, 'parent', s.parent, 'tekst', s.tekst, 'skjult', s.skjult,
       'stemmer', (select count(*) from stemmer t where t.svar_id = s.id),
       'stemt', exists(select 1 from stemmer t where t.svar_id = s.id and t.enhed = enhed_id)) order by s.id)
     from svar s left join svar p on p.id = s.parent
     where er_vaert(vaertskode) or (not s.skjult and not coalesce(p.skjult, false))), '[]'::json)) $$;

create function send_svar(spm int, indhold text, til bigint default null) returns void language plpgsql security definer set search_path = public as
$$ begin
  if (select count(*) from svar) >= 1000 then raise exception 'fuld'; end if;
  if til is not null and not exists(select 1 from svar where id = til and q = spm and parent is null and not skjult) then
    raise exception 'ukendt svar'; end if;
  if spm = 0 and (til is not null or indhold !~ '^[1-5]$') then raise exception 'ugyldig'; end if;
  insert into svar(q, parent, tekst) values (spm, til, btrim(indhold));
end $$;

create function stem(svar_nr bigint, enhed_id text) returns void language plpgsql security definer set search_path = public as
$$ begin
  delete from stemmer where svar_id = svar_nr and enhed = enhed_id;
  if not found then
    insert into stemmer select id, enhed_id from svar where id = svar_nr and not skjult;
  end if;
end $$;

create function styr(vaertskode text, handling text, svar_nr bigint default null) returns void language plpgsql security definer set search_path = public as
$$ begin
  if not er_vaert(vaertskode) then raise exception 'forkert kode'; end if;
  if handling = 'skjul' then update svar set skjult = not skjult where id = svar_nr;
  elsif handling = 'nulstil' then delete from svar where true;
  end if;
end $$;

revoke execute on function er_vaert(text) from public, anon, authenticated;
grant execute on function hent(text, text), send_svar(int, text, bigint), stem(bigint, text), styr(text, text, bigint) to anon;
