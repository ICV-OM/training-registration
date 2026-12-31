-- اختبار الصلاحيات على قاعدة Postgres محلية (يحاكي الأدوار التي يوفرها Supabase)
\set ON_ERROR_STOP on
create role anon nologin; create role authenticated nologin;
create schema auth; create table auth.users(id uuid primary key);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claim.sub',true),'')::uuid $$;
grant usage on schema auth to anon, authenticated; grant execute on function auth.uid() to anon, authenticated;
-- أسوأ حالة: المشروع يمنح كل الصلاحيات للجداول الجديدة تلقائياً
alter default privileges in schema public grant all on tables to anon, authenticated;
\i schema.sql
insert into auth.users values ('00000000-0000-0000-0000-000000000001'),('00000000-0000-0000-0000-000000000002');
insert into private.admins values ('00000000-0000-0000-0000-000000000001');
create temp table res(n int generated always as identity, test text, want text, got text);
grant all on res to anon, authenticated; 
create function pg_temp.t(role text, uid text, q text, name text, want text) returns void language plpgsql as $f$
declare g text; c bigint;
begin
  perform set_config('request.jwt.claim.sub', uid, true);
  execute format('set local role %I', role);
  begin execute q; get diagnostics c = row_count; g := c::text;
  exception when others then g := case when sqlstate='P0001' then sqlerrm else sqlstate end; end;
  reset role; insert into res(test,want,got) values(name,want,g);
end $f$;
\set A '''00000000-0000-0000-0000-000000000001'''
\set U '''00000000-0000-0000-0000-000000000002'''
begin;
select pg_temp.t('anon','','select * from public.workshops','زائر يقرأ الورش','3');
select pg_temp.t('anon','','insert into public.registrations(workshop_id,full_name,email,consent,consent_version) values(1,''متدرب تجريبي'',''a@example.com'',true,''1'')','زائر يسجل بموافقة','1');
select pg_temp.t('anon','','insert into public.registrations(workshop_id,full_name,email,consent,consent_version) values(1,''متدرب تجريبي'',''b@example.com'',false,''1'')','زائر يسجل بلا موافقة','42501');
select pg_temp.t('anon','','insert into public.registrations(workshop_id,full_name,email,consent,consent_version) values(1,''متدرب تجريبي'',''A@Example.com'',true,''1'')','البريد نفسه مرتين: الرد كالمعتاد','1');
select pg_temp.t('anon','','insert into public.registrations(workshop_id,full_name,email,consent,consent_version) select 3,''متدرب تجريبي'',''bulk@example.com'',true,''1'' from generate_series(1,5)','بريد واحد خمس مرات في طلب واحد: الرد كالمعتاد','5');
select pg_temp.t('anon','','insert into public.registrations(workshop_id,full_name,email,consent,consent_version,consent_at) values(1,''متدرب تجريبي'',''c@example.com'',true,''1'',''2020-01-01'')','زائر يزوّر وقت الموافقة','42501');
select pg_temp.t('anon','','select * from private.admins','زائر يقرأ جدول المشرفين','42501');
select pg_temp.t('anon','','truncate public.registrations','زائر يفرغ الجدول','42501');
select pg_temp.t('anon','','insert into public.registrations(workshop_id,full_name,email,consent,consent_version,status) values(1,''متدرب تجريبي'',''c@example.com'',true,''1'',''confirmed'')','زائر يؤكد نفسه','42501');
select pg_temp.t('anon','','select * from public.registrations','زائر يقرأ التسجيلات','42501');
select pg_temp.t('anon','','delete from public.registrations','زائر يحذف','42501');
select pg_temp.t('authenticated',:U,'select * from public.registrations','حساب عادي يقرأ التسجيلات','0');
select pg_temp.t('authenticated',:U,'update public.registrations set status=''confirmed''','حساب عادي يغير الحالة','0');
select pg_temp.t('authenticated',:U,'delete from public.registrations','حساب عادي يحذف','0');
select pg_temp.t('authenticated',:U,'insert into private.admins values(''00000000-0000-0000-0000-000000000002'')','حساب عادي يجعل نفسه مشرفاً','42501');
select pg_temp.t('authenticated',:U,'insert into public.workshops(title,city,held_on,seats) values(''س'',''ص'',current_date,5)','حساب عادي يضيف ورشة','42501');
select pg_temp.t('authenticated',:A,'select * from public.registrations','مشرف يقرأ: لم يبقَ تكرار','2');
select pg_temp.t('authenticated',:A,'update public.registrations set status=''confirmed''','مشرف يؤكد','2');
select pg_temp.t('authenticated',:A,'update public.registrations set email=''x@example.com''','مشرف يغير البريد','42501');
update public.workshops set seats=1 where id=1; update public.workshops set is_open=false where id=2;
select pg_temp.t('anon','','select * from public.workshops','زائر لا يرى الورشة المغلقة','2');
select pg_temp.t('authenticated',:A,'select * from public.workshops','مشرف يرى كل الورش','3');
select pg_temp.t('anon','','insert into public.registrations(workshop_id,full_name,email,consent,consent_version) values(1,''متدرب تجريبي'',''d@example.com'',true,''1'')','ورشة ممتلئة','WORKSHOP_FULL');
select pg_temp.t('anon','','insert into public.registrations(workshop_id,full_name,email,consent,consent_version) values(2,''متدرب تجريبي'',''d@example.com'',true,''1'')','ورشة مغلقة','WORKSHOP_CLOSED');
select pg_temp.t('authenticated',:A,'delete from public.registrations','مشرف يحذف','2');
update public.workshops set is_open=true, seats=5, held_on=current_date-1 where id=2; update public.workshops set seats=5 where id=1;
select pg_temp.t('anon','','select * from public.workshops','زائر لا يرى ورشة مضى موعدها','2');
insert into public.registrations(workshop_id,full_name,email,consent,consent_version,status) values(1,'متدرب تجريبي','back@example.com',true,'1','cancelled');
select pg_temp.t('anon','','insert into public.registrations(workshop_id,full_name,email,consent,consent_version) values(1,''متدرب تجريبي'',''back@example.com'',true,''1'')','من أُلغي تسجيله يسجل من جديد','1');
select pg_temp.t('authenticated',:A,'select * from public.registrations','مشرف يرى الملغى والجديد','2');
select n,test,want,got,case when want=got then 'نجح' else 'فشل' end as r from res order by n;
rollback;
