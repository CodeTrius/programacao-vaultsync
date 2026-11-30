begin;

create table if not exists public.vault_blobs (
  user_id uuid primary key references auth.users (id) on delete cascade,
  server_revision bigint not null default 1 check (server_revision > 0),
  client_revision bigint not null check (client_revision >= 0),
  encrypted_payload jsonb not null,
  last_device_id uuid not null,
  updated_at timestamptz not null default now()
);

alter table public.vault_blobs enable row level security;
alter table public.vault_blobs force row level security;

revoke all on table public.vault_blobs from anon;
revoke all on table public.vault_blobs from authenticated;
grant select on table public.vault_blobs to authenticated;

drop policy if exists "users_read_own_encrypted_vault" on public.vault_blobs;
create policy "users_read_own_encrypted_vault"
on public.vault_blobs
for select
to authenticated
using (auth.uid() is not null and auth.uid() = user_id);

create or replace function public.push_vault(
  p_expected_server_revision bigint,
  p_client_revision bigint,
  p_encrypted_payload jsonb,
  p_last_device_id uuid
)
returns public.vault_blobs
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_user_id uuid := auth.uid();
  v_result public.vault_blobs;
begin
  if v_user_id is null then
    raise exception using errcode = '42501', message = 'authentication_required';
  end if;

  if p_expected_server_revision < 0 or p_client_revision < 0 then
    raise exception using errcode = '22023', message = 'invalid_revision';
  end if;

  if p_encrypted_payload is null
     or jsonb_typeof(p_encrypted_payload) <> 'object'
     or octet_length(p_encrypted_payload::text) > 10485760 then
    raise exception using errcode = '22023', message = 'invalid_encrypted_payload';
  end if;

  if p_expected_server_revision = 0 then
    insert into public.vault_blobs (
      user_id,
      server_revision,
      client_revision,
      encrypted_payload,
      last_device_id
    )
    values (
      v_user_id,
      1,
      p_client_revision,
      p_encrypted_payload,
      p_last_device_id
    )
    on conflict (user_id) do nothing
    returning * into v_result;
  else
    update public.vault_blobs
    set server_revision = server_revision + 1,
        client_revision = p_client_revision,
        encrypted_payload = p_encrypted_payload,
        last_device_id = p_last_device_id,
        updated_at = now()
    where user_id = v_user_id
      and server_revision = p_expected_server_revision
      and p_client_revision > client_revision
    returning * into v_result;
  end if;

  if v_result.user_id is null then
    raise exception using errcode = '40001', message = 'vault_sync_conflict';
  end if;

  return v_result;
end;
$$;

revoke all on function public.push_vault(bigint, bigint, jsonb, uuid)
  from public, anon;
grant execute on function public.push_vault(bigint, bigint, jsonb, uuid)
  to authenticated;

commit;
