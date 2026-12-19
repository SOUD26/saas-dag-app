-- Réplica mínima de lo que Supabase pone alrededor de la base (roles, auth, storage, cron, net).
-- Solo para pruebas en el chequeo automático: no se usa jamás en la base real.
do $$ begin create role anon nologin; exception when duplicate_object then null; end $$;
do $$ begin create role authenticated nologin; exception when duplicate_object then null; end $$;
do $$ begin create role service_role nologin bypassrls; exception when duplicate_object then null; end $$;
do $$ begin create role supabase_auth_admin nologin; exception when duplicate_object then null; end $$;
create schema extensions; create extension pgcrypto with schema extensions; create extension btree_gist with schema extensions;
create schema auth;
create table auth.sessions(id uuid primary key default gen_random_uuid(), user_id uuid not null, created_at timestamptz default now());
create table auth.users(id uuid primary key, instance_id uuid, aud text, role text, email text, encrypted_password text, email_confirmed_at timestamptz, created_at timestamptz, updated_at timestamptz, raw_app_meta_data jsonb, raw_user_meta_data jsonb, phone text, last_sign_in_at timestamptz, banned_until timestamptz, is_anonymous bool default false);
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('request.jwt.claims',true)::json->>'sub','')::uuid $$;
create function auth.role() returns text language sql stable as $$ select coalesce(current_setting('request.jwt.claims',true)::json->>'role','anon') $$;
create function auth.jwt() returns jsonb language sql stable as $$ select coalesce(nullif(current_setting('request.jwt.claims',true),'')::jsonb,'{}'::jsonb) $$;
create schema storage;
create table storage.buckets(id text primary key, name text, public bool default false, file_size_limit bigint, allowed_mime_types text[]);
create table storage.objects(id uuid primary key default gen_random_uuid(), bucket_id text, name text, owner uuid, owner_id text, metadata jsonb, created_at timestamptz default now(), updated_at timestamptz default now());
create function storage.foldername(name text) returns text[] language sql immutable as $$ select string_to_array(name,'/') $$;
create function storage.filename(name text) returns text language sql immutable as $$ select (string_to_array(name,'/'))[array_length(string_to_array(name,'/'),1)] $$;
alter table storage.objects enable row level security;
create schema cron; create table cron.job(jobid serial primary key, jobname text, schedule text, command text);
create function cron.schedule(jobname text, schedule text, command text) returns bigint language sql as $$ insert into cron.job(jobname,schedule,command) values ($1,$2,$3) returning jobid $$;
create function cron.schedule(schedule text, command text) returns bigint language sql as $$ insert into cron.job(schedule,command) values ($1,$2) returning jobid $$;
create function cron.unschedule(jobname text) returns bool language sql as $$ delete from cron.job where cron.job.jobname=$1 returning true $$;
create function cron.unschedule(job bigint) returns bool language sql as $$ select true $$;
create schema net; create function net.http_post(url text, body jsonb default '{}', params jsonb default '{}', headers jsonb default '{}', timeout_milliseconds int default 5000) returns bigint language sql as $$ select 1::bigint $$;
create schema supabase_migrations;
grant usage on schema auth, storage, extensions to anon, authenticated, service_role;
create function public.rls_auto_enable() returns void language sql as $$ select $$;
create publication supabase_realtime;

-- Como en Supabase: lo que se crea en public nace con permisos para los roles de la API; las migraciones los quitan donde toca.
alter default privileges in schema public grant all on tables to anon, authenticated, service_role;
alter default privileges in schema public grant all on sequences to anon, authenticated, service_role;
alter default privileges in schema public grant execute on functions to anon, authenticated, service_role;
grant select, insert, update, delete on storage.objects to authenticated, service_role; grant select on storage.buckets to authenticated, anon, service_role;
create table cron.job_run_details(runid bigserial primary key, jobid int, status text, return_message text, start_time timestamptz default now());
