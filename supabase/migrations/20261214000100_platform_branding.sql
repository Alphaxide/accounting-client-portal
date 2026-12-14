create table platform_access.branding (
  singleton boolean primary key default true check (singleton),
  name text not null default 'Ledgerly' check (char_length(name) between 1 and 80 and name !~ '[[:cntrl:]]'),
  logo text,
  support_email text check (
    char_length(support_email) <= 254 and support_email ~ '^[A-Za-z0-9.!#$%&''*+/=?^_`{|}~-]+@[A-Za-z0-9.-]+[.][A-Za-z0-9-]+$'
  ),
  support_phone text check (
    char_length(support_phone) <= 40 and support_phone ~ '^[+]?[0-9(][0-9 ().-]*[0-9)]$'
    and char_length(regexp_replace(support_phone, '[^0-9]', '', 'g')) between 3 and 20
  ),
  revision integer not null default 0
);

insert into platform_access.branding default values;
alter table platform_access.branding enable row level security;
revoke all on platform_access.branding from public, anon, authenticated, service_role;

create function public.read_platform_branding()
returns jsonb language sql stable security definer set search_path = '' as $$
  select to_jsonb(b) - 'singleton' from platform_access.branding b where b.singleton;
$$;

create function public.save_platform_branding(settings jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare
  previous platform_access.branding;
  saved platform_access.branding;
  logo_data text := settings ->> 'logo';
  image_bytes bytea;
  image_type text;
begin
  if not platform_access.is_admin() then
    raise sqlstate 'PT403' using message = 'Platform administration is unavailable';
  end if;

  if logo_data is not null then
    if char_length(logo_data) > 174787
      or logo_data !~ '^data:image/(png|jpeg|webp);base64,[A-Za-z0-9+/]+={0,2}$'
    then
      raise sqlstate 'PT400' using message = 'Invalid platform logo';
    end if;
    image_type := split_part(logo_data, ';', 1);
    begin
      image_bytes := decode(split_part(logo_data, ',', 2), 'base64');
    exception when invalid_parameter_value then
      raise sqlstate 'PT400' using message = 'Invalid platform logo';
    end;
    if octet_length(image_bytes) > 131072 or not (
      (image_type = 'data:image/png' and substring(image_bytes, 1, 8) = decode('89504e470d0a1a0a', 'hex'))
      or (image_type = 'data:image/jpeg' and substring(image_bytes, 1, 3) = decode('ffd8ff', 'hex'))
      or (image_type = 'data:image/webp' and substring(image_bytes, 1, 4) = decode('52494646', 'hex')
        and substring(image_bytes, 9, 4) = decode('57454250', 'hex'))
    ) then
      raise sqlstate 'PT400' using message = 'Invalid platform logo';
    end if;
  end if;

  begin
    select * into strict previous from platform_access.branding where singleton for update;
    if (settings ->> 'revision')::integer is distinct from previous.revision then
      raise sqlstate 'PT409' using message = 'Platform branding changed';
    end if;

    update platform_access.branding set
      name = regexp_replace(settings ->> 'name', '^[[:space:]]+|[[:space:]]+$', '', 'g'),
      logo = logo_data,
      support_email = nullif(btrim(settings ->> 'support_email'), ''),
      support_phone = nullif(btrim(settings ->> 'support_phone'), ''),
      revision = previous.revision + 1
    where singleton returning * into saved;
  exception when check_violation or not_null_violation or invalid_text_representation or numeric_value_out_of_range then
    raise sqlstate 'PT400' using message = 'Invalid platform branding';
  end;

  insert into cms_audit.audit_logs (actor_user_id, actor_database_role, table_name, operation, before_state, after_state)
  values (auth.uid(), 'authenticated', 'platform_access.branding', 'UPDATE',
    to_jsonb(previous) - array['singleton', 'logo'] || jsonb_build_object('has_logo', previous.logo is not null),
    to_jsonb(saved) - array['singleton', 'logo'] || jsonb_build_object(
      'has_logo', saved.logo is not null, 'logo_changed', saved.logo is distinct from previous.logo
    ));
  return to_jsonb(saved) - 'singleton';
end;
$$;

revoke all on function public.read_platform_branding(), public.save_platform_branding(jsonb)
  from public, anon, authenticated, service_role;
grant execute on function public.read_platform_branding() to anon, authenticated;
grant execute on function public.save_platform_branding(jsonb) to authenticated;
