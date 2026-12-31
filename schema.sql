-- منصة التسجيل في الورش: الجداول والصلاحيات
-- نفّذ الملف مرة واحدة في SQL Editor داخل مشروع Supabase تجريبي.

-- مخطط خاص لا تصل إليه واجهة البيانات
create schema if not exists private;

create table public.workshops (
  id bigint generated always as identity primary key,
  title text not null,
  city text not null,
  held_on date not null,
  seats int not null check (seats > 0),
  is_open boolean not null default true
);

create table public.registrations (
  id bigint generated always as identity primary key,
  workshop_id bigint not null references public.workshops(id),
  full_name text not null check (char_length(btrim(full_name)) between 3 and 80),
  email text not null check (char_length(email) <= 120 and email ~* '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
  consent boolean not null check (consent),          -- لا صف بلا موافقة
  consent_version text not null check (char_length(consent_version) <= 20), -- أي نص وافق عليه
  consent_at timestamptz not null default now(),
  status text not null default 'new' check (status in ('new','confirmed','cancelled')),
  created_at timestamptz not null default now()
);
-- يسرّع البحث عن البريد داخل الورشة (منع التكرار في الدالة drop_duplicate أدناه)
create index registrations_email on public.registrations (workshop_id, lower(email));

-- من هو المشرف؟ يُضاف يدوياً من لوحة Supabase، ولا تكتبه المنصة
create table private.admins (user_id uuid primary key references auth.users(id) on delete cascade);
alter table private.admins enable row level security;
revoke all on private.admins from public, anon, authenticated;

create function private.is_admin() returns boolean
language sql stable security definer set search_path = ''
as $$ select exists (select 1 from private.admins a where a.user_id = (select auth.uid())) $$;

-- المقاعد: يرفض التسجيل بعد امتلاء الورشة ولو وصل طلبان معاً
create function private.check_seats() returns trigger
language plpgsql security definer set search_path = ''
as $$
declare s int;
begin
  select seats into s from public.workshops
   where id = new.workshop_id and is_open and held_on >= current_date for update;
  if s is null then raise exception 'WORKSHOP_CLOSED'; end if;
  if (select count(*) from public.registrations r
       where r.workshop_id = new.workshop_id and r.status <> 'cancelled') >= s
  then raise exception 'WORKSHOP_FULL'; end if;
  return new;
end $$;
create trigger registrations_seats before insert on public.registrations
for each row execute function private.check_seats();

-- البريد الواحد يسجل مرة واحدة في الورشة. يُحذف التكرار بصمت ولا تظهر رسالة خطأ،
-- وإلا عرف أي غريب من الرد هل بريد شخص ما مسجل في الورشة.
create function private.drop_duplicate() returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  delete from public.registrations n where n.id = new.id and exists (
    select 1 from public.registrations r
     where r.workshop_id = new.workshop_id and lower(r.email) = lower(new.email)
       and r.id <> new.id and r.status <> 'cancelled');
  return null;
end $$;
create trigger registrations_once after insert on public.registrations
for each row execute function private.drop_duplicate();

-- الباب الأول: ما الذي يُسمح بطلبه أصلاً (GRANT)
revoke all on public.workshops, public.registrations from anon, authenticated;
grant select on public.workshops to anon, authenticated;
grant insert (workshop_id, full_name, email, consent, consent_version)
  on public.registrations to anon, authenticated;
grant select, delete on public.registrations to authenticated;
grant update (status) on public.registrations to authenticated;
revoke all on all functions in schema private from public;
grant usage on schema private to authenticated;
grant execute on function private.is_admin() to authenticated;

-- الباب الثاني: أي الصفوف (RLS)
alter table public.workshops enable row level security;
alter table public.registrations enable row level security;

create policy "الزائر يرى الورش المفتوحة" on public.workshops
  for select to anon, authenticated using (is_open and held_on >= current_date);
create policy "المشرف يرى كل الورش" on public.workshops
  for select to authenticated using ((select private.is_admin()));
create policy "الزائر يسجل بموافقته" on public.registrations
  for insert to anon, authenticated with check (consent and status = 'new');
create policy "المشرف يقرأ التسجيلات" on public.registrations
  for select to authenticated using ((select private.is_admin()));
create policy "المشرف يغير الحالة" on public.registrations
  for update to authenticated using ((select private.is_admin())) with check ((select private.is_admin()));
create policy "المشرف يحذف" on public.registrations
  for delete to authenticated using ((select private.is_admin()));

-- ورش خيالية للتجربة
insert into public.workshops (title, city, held_on, seats) values
  ('أساسيات إكسل','مسقط', current_date + 21, 24),
  ('كتابة التقارير','نزوى', current_date + 28, 20),
  ('السلامة المهنية','صحار', current_date + 35, 18);

-- الحذف بعد انتهاء الغرض. وعدنا الناس بالحذف خلال 90 يوماً، والأمر يُشغَّل مرة كل شهر،
-- لذلك يحذف ما مضى عليه 55 يوماً: لو كان الرقم 90 لبقيت بعض البيانات 120 يوماً.
-- delete from public.registrations r using public.workshops w
--  where w.id = r.workshop_id and w.held_on < current_date - 55;
