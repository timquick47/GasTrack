create function public.gastrack_new_invite(invite text) returns void language plpgsql security definer set search_path = '' as $$
declare fid uuid := gastrack_private.current_family();
begin
 if auth.uid() is null or fid is null or invite is null or invite !~ '^[0-9a-f]{64}$' then raise exception 'Invalid request'; end if;
 update gastrack_private.families set invite_hash=pg_catalog.sha256(pg_catalog.convert_to(invite,'UTF8')) where id=fid;
end;
$$;
revoke all on function public.gastrack_new_invite(text) from public, anon, authenticated;
grant execute on function public.gastrack_new_invite(text) to authenticated;
create or replace function public.gastrack_join_family(invite text) returns uuid language plpgsql security definer set search_path = '' as $$
declare uid uuid := auth.uid(); fid uuid;
begin
 if uid is null or invite is null or invite !~ '^[0-9a-f]{64}$' then raise exception 'Invalid family link'; end if;
 if gastrack_private.current_family() is not null then raise exception 'Already connected to a family'; end if;
 select id into fid from gastrack_private.families where invite_hash=pg_catalog.sha256(pg_catalog.convert_to(invite,'UTF8')) for update;
 if fid is null then raise exception 'This invite has expired. Ask for a new link.'; end if;
 insert into gastrack_private.members values(uid,fid);
 update gastrack_private.families set invite_hash=pg_catalog.sha256(pg_catalog.convert_to(gen_random_uuid()::text||gen_random_uuid()::text,'UTF8')) where id=fid;
 return fid;
end;
$$;