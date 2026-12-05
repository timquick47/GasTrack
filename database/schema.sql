create schema gastrack_private;
revoke all on schema gastrack_private from public, anon, authenticated;
grant usage on schema gastrack_private to authenticated;
create table gastrack_private.families (
 id uuid primary key default gen_random_uuid(),
 invite_hash bytea not null unique,
 created_at timestamptz not null default now()
);
create table gastrack_private.members (
 user_id uuid primary key references auth.users(id) on delete cascade,
 family_id uuid not null references gastrack_private.families(id) on delete cascade
);
alter table gastrack_private.families enable row level security;
alter table gastrack_private.members enable row level security;
revoke all on all tables in schema gastrack_private from public, anon, authenticated;

create function gastrack_private.current_family() returns uuid language sql stable security definer set search_path = '' as $$
 select family_id from gastrack_private.members where user_id = (select auth.uid())
$$;
revoke all on function gastrack_private.current_family() from public, anon, authenticated;
grant execute on function gastrack_private.current_family() to authenticated;

create function public.gastrack_family_status() returns uuid language sql stable security invoker set search_path = '' as $$
 select gastrack_private.current_family()
$$;

create function public.gastrack_create_family(invite text) returns uuid language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid(); fid uuid;
begin
 if uid is null or invite is null or invite !~ '^[0-9a-f]{64}$' then raise exception 'Invalid request'; end if;
 if gastrack_private.current_family() is not null then raise exception 'Already connected to a family'; end if;
 insert into gastrack_private.families(invite_hash) values (pg_catalog.sha256(pg_catalog.convert_to(invite,'UTF8'))) returning id into fid;
 insert into gastrack_private.members values(uid,fid);
 return fid;
end;
$$;
create function public.gastrack_join_family(invite text) returns uuid language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid(); fid uuid;
begin
 if uid is null or invite is null or invite !~ '^[0-9a-f]{64}$' then raise exception 'Invalid family code'; end if;
 if gastrack_private.current_family() is not null then raise exception 'Already connected to a family'; end if;
 select id into fid from gastrack_private.families where invite_hash = pg_catalog.sha256(pg_catalog.convert_to(invite,'UTF8'));
 if fid is null then raise exception 'Invalid family code'; end if;
 insert into gastrack_private.members values(uid,fid);
 return fid;
end;
$$;
revoke all on function public.gastrack_family_status(), public.gastrack_create_family(text), public.gastrack_join_family(text) from public, anon, authenticated;
grant execute on function public.gastrack_family_status(), public.gastrack_create_family(text), public.gastrack_join_family(text) to authenticated;

create table public.gastrack_entries(
 id uuid primary key default gen_random_uuid(),
 family_id uuid not null default gastrack_private.current_family() references gastrack_private.families(id) on delete cascade,
 created_by uuid default auth.uid() references auth.users(id) on delete set null,
 kind text not null check(kind in ('trip','payment')),
 entry_date date not null,
 note text not null default '' check(char_length(note)<=100),
 km numeric(8,1),
 rate numeric(4,1),
 price numeric(4,2),
 payment_cents integer,
 cents integer generated always as (case when kind='trip' then round(km*rate*price)::integer else payment_cents end) stored,
 created_at timestamptz not null default now(),
 check ((kind='trip' and km is not null and km between 0.1 and 10000 and rate is not null and rate between 0.1 and 50 and price is not null and price between 0.01 and 10 and payment_cents is null) or (kind='payment' and payment_cents is not null and payment_cents between 1 and 10000000 and km is null and rate is null and price is null))
);
create index gastrack_entries_family_date on public.gastrack_entries(family_id,entry_date);
alter table public.gastrack_entries enable row level security;
revoke all on public.gastrack_entries from public, anon, authenticated;
grant select, insert, delete on public.gastrack_entries to authenticated;
create policy family_read on public.gastrack_entries for select to authenticated using (family_id=(select gastrack_private.current_family()));
create policy family_insert on public.gastrack_entries for insert to authenticated with check(family_id=(select gastrack_private.current_family()) and created_by=(select auth.uid()));
create policy family_delete on public.gastrack_entries for delete to authenticated using (family_id=(select gastrack_private.current_family()));