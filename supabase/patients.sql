-- قاعدة بيانات متابعة المريضات — عيادة د. مجدي (schema بس، مفيش بيانات)
-- المريضة: بتبعت بياناتها بعد موافقتها عن طريق الدالة sync_patient (ومعاها سر عشوائي محفوظ على موبايلها بس)
-- الدكتور: بيدخل بإيميل وباسورد، والإيميل لازم يكون في جدول clinic_staff عشان يقرا
create extension if not exists pgcrypto with schema extensions;

create table if not exists public.patients(
  id uuid primary key,
  secret_hash text not null,
  name text, phone text, edd date,
  data jsonb not null default '{}'::jsonb,
  consent_at timestamptz not null default now(),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.patients enable row level security;
create index if not exists patients_updated_idx on public.patients(updated_at desc);

create table if not exists public.clinic_staff(email text primary key);
alter table public.clinic_staff enable row level security;   -- مفيش policies: محدش يقراه غير الدالة تحت

create or replace function public.is_staff() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(select 1 from public.clinic_staff s where s.email = lower(coalesce(auth.jwt()->>'email','')));
$$;

revoke all on public.patients from anon, authenticated;
grant select (id, name, phone, edd, data, consent_at, created_at, updated_at) on public.patients to authenticated;
drop policy if exists staff_read on public.patients;
create policy staff_read on public.patients for select to authenticated using ((select public.is_staff()));

create or replace function public.sync_patient(p_id uuid, p_secret text, p_name text, p_phone text, p_edd date, p_data jsonb)
returns void language plpgsql security definer set search_path = '' as $$
declare h text; nh text;
begin
  if p_id is null or length(coalesce(p_secret,'')) < 24 or p_data is null or pg_column_size(p_data) > 400000 then
    raise exception 'bad input';
  end if;
  nh := encode(extensions.digest(p_secret, 'sha256'), 'hex');
  select secret_hash into h from public.patients where id = p_id;
  if h is null then
    insert into public.patients(id, secret_hash, name, phone, edd, data)
    values (p_id, nh, left(p_name, 80), left(p_phone, 20), p_edd, p_data);
  elsif h = nh then
    update public.patients set name = left(p_name, 80), phone = left(p_phone, 20), edd = p_edd, data = p_data, updated_at = now()
    where id = p_id;
  else
    raise exception 'forbidden';
  end if;
end $$;

-- المريضة توقف المشاركة: بياناتها تتمسح من العيادة
create or replace function public.delete_patient(p_id uuid, p_secret text)
returns void language plpgsql security definer set search_path = '' as $$
begin
  delete from public.patients where id = p_id and secret_hash = encode(extensions.digest(p_secret, 'sha256'), 'hex');
end $$;

revoke all on function public.sync_patient(uuid, text, text, text, date, jsonb) from public;
revoke all on function public.delete_patient(uuid, text) from public;
revoke all on function public.is_staff() from public;
grant execute on function public.sync_patient(uuid, text, text, text, date, jsonb) to anon, authenticated;
grant execute on function public.delete_patient(uuid, text) to anon, authenticated;
grant execute on function public.is_staff() to authenticated;
