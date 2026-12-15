-- Bloqueio de 15 minutos após 10 códigos de acesso errados, código mínimo de 6
-- caracteres em novas salas e índices nas chaves estrangeiras.
-- Aplicada no Supabase (resenha2026) em 15/12/2026.
--
-- join_room agora responde {"error": "INVALID_ACCESS_CODE"} com código errado,
-- em vez de lançar exceção, para que a tentativa fique gravada.


create table if not exists public.access_code_attempts (
  id bigint generated always as identity primary key,
  room_id uuid not null references public.rooms(id) on delete cascade,
  attempted_at timestamptz not null default now()
);

create index if not exists access_code_attempts_room_time_idx
  on public.access_code_attempts (room_id, attempted_at);

alter table public.access_code_attempts enable row level security;
revoke all on public.access_code_attempts from anon, authenticated;

comment on table public.access_code_attempts is
  'Tentativas erradas de código de acesso. Sem acesso direto; usada só por join_room.';

create or replace function public.join_room(p_code text, p_nickname text, p_access_code text)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public', 'extensions'
as $function$
declare
  v_room public.rooms%rowtype;
  v_participant public.participants%rowtype;
  v_token text;
  v_nickname text;
  v_count integer;
  v_failures integer;
begin
  select * into v_room
  from public.rooms
  where code = upper(trim(coalesce(p_code, '')))
  for update;

  if not found then
    raise exception 'ROOM_NOT_FOUND';
  end if;
  if v_room.status = 'archived' then
    raise exception 'ROOM_ARCHIVED';
  end if;
  if v_room.status in ('closed', 'revealed') then
    raise exception 'ROOM_CLOSED';
  end if;
  if v_room.status = 'voting' and not v_room.allow_late_join then
    raise exception 'VOTING_CLOSED';
  end if;

  if v_room.visibility = 'code' then
    delete from public.access_code_attempts
    where room_id = v_room.id and attempted_at < now() - interval '1 day';

    select count(*)::int into v_failures
    from public.access_code_attempts
    where room_id = v_room.id
      and attempted_at > now() - interval '15 minutes';

    if v_failures >= 10 then
      raise exception 'TOO_MANY_ATTEMPTS';
    end if;

    if p_access_code is null or trim(p_access_code) = '' then
      raise exception 'ACCESS_CODE_REQUIRED';
    end if;

    if v_room.access_code_hash is distinct from
       encode(digest(upper(trim(p_access_code)), 'sha256'), 'hex') then
      insert into public.access_code_attempts (room_id) values (v_room.id);
      return jsonb_build_object('error', 'INVALID_ACCESS_CODE');
    end if;
  end if;

  v_nickname := regexp_replace(trim(coalesce(p_nickname, '')), '\s+', ' ', 'g');
  if char_length(v_nickname) < 2 or char_length(v_nickname) > 24
     or v_nickname !~ '^[A-Za-zÀ-ÿ0-9 ._-]+$' then
    raise exception 'INVALID_NICKNAME';
  end if;

  select count(*)::int into v_count
  from public.participants
  where room_id = v_room.id;

  if v_count >= 80 then
    raise exception 'INVALID_INPUT';
  end if;

  if exists (
    select 1 from public.participants
    where room_id = v_room.id and nickname_key = public.nickname_key(v_nickname)
  ) then
    raise exception 'NICKNAME_TAKEN';
  end if;

  v_token := encode(gen_random_bytes(32), 'hex');

  begin
    insert into public.participants (room_id, nickname, nickname_key, role, token_hash)
    values (
      v_room.id,
      v_nickname,
      public.nickname_key(v_nickname),
      'guest',
      encode(digest(v_token, 'sha256'), 'hex')
    )
    returning * into v_participant;
  exception when unique_violation then
    raise exception 'NICKNAME_TAKEN';
  end;

  return jsonb_build_object(
    'token', v_token,
    'session', public.build_session(v_room, v_participant)
  );
end;
$function$;

create or replace function public.create_room(p_name text, p_organizer_name text, p_group_type text, p_custom_group_type text, p_theme text, p_visibility text, p_access_code text, p_reveal_at timestamp with time zone, p_category_slugs text[], p_custom_categories jsonb, p_allow_late_join boolean, p_allow_vote_change boolean)
 returns jsonb
 language plpgsql
 security definer
 set search_path to 'public', 'extensions'
as $function$
declare
  v_room public.rooms%rowtype;
  v_participant public.participants%rowtype;
  v_code text;
  v_token text;
  v_name text;
  v_nickname text;
  v_access_hash text;
  i integer;
begin
  v_name := regexp_replace(trim(coalesce(p_name, '')), '\s+', ' ', 'g');
  v_nickname := regexp_replace(trim(coalesce(p_organizer_name, '')), '\s+', ' ', 'g');

  if char_length(v_name) < 3 or char_length(v_name) > 60 then
    raise exception 'INVALID_INPUT';
  end if;
  if char_length(v_nickname) < 2 or char_length(v_nickname) > 24
     or v_nickname !~ '^[A-Za-zÀ-ÿ0-9 ._-]+$' then
    raise exception 'INVALID_NICKNAME';
  end if;
  if p_group_type not in ('amigos', 'familia', 'trabalho', 'personalizado') then
    raise exception 'INVALID_INPUT';
  end if;
  if p_group_type = 'personalizado' then
    if p_custom_group_type is null
       or char_length(trim(p_custom_group_type)) < 3
       or char_length(trim(p_custom_group_type)) > 30 then
      raise exception 'INVALID_INPUT';
    end if;
  end if;
  if p_theme not in ('livre', 'natal', 'ano-novo', 'aniversario', 'confraternizacao') then
    raise exception 'INVALID_INPUT';
  end if;
  if p_visibility not in ('link', 'code') then
    raise exception 'INVALID_INPUT';
  end if;
  if p_visibility = 'code' then
    if p_access_code is null or trim(p_access_code) !~ '^[A-Za-z0-9]{6,16}$' then
      raise exception 'ACCESS_CODE_REQUIRED';
    end if;
    v_access_hash := encode(digest(upper(trim(p_access_code)), 'sha256'), 'hex');
  end if;

  loop
    v_code := '';
    for i in 1..6 loop
      v_code := v_code || substr(
        'ABCDEFGHJKLMNPQRSTUVWXYZ23456789',
        (get_byte(gen_random_bytes(1), 0) % 32) + 1,
        1
      );
    end loop;
    exit when not exists (select 1 from public.rooms where code = v_code);
  end loop;

  v_token := encode(gen_random_bytes(32), 'hex');

  insert into public.rooms (
    code, name, organizer_name, group_type, custom_group_type, theme,
    visibility, access_code_hash, reveal_at, allow_late_join, allow_vote_change
  )
  values (
    v_code, v_name, v_nickname, p_group_type,
    case when p_group_type = 'personalizado' then trim(p_custom_group_type) else null end,
    p_theme, p_visibility, v_access_hash, p_reveal_at,
    coalesce(p_allow_late_join, true), coalesce(p_allow_vote_change, false)
  )
  returning * into v_room;

  insert into public.participants (room_id, nickname, nickname_key, role, token_hash)
  values (
    v_room.id,
    v_nickname,
    public.nickname_key(v_nickname),
    'organizer',
    encode(digest(v_token, 'sha256'), 'hex')
  )
  returning * into v_participant;

  perform public.apply_room_categories(v_room.id, p_category_slugs, p_custom_categories);

  return jsonb_build_object(
    'token', v_token,
    'session', public.build_session(v_room, v_participant)
  );
end;
$function$;

create index if not exists votes_voter_id_idx on public.votes (voter_id);
create index if not exists votes_target_id_idx on public.votes (target_id);
create index if not exists room_categories_category_id_idx on public.room_categories (category_id);

