-- ============================================================
-- HWAKS GYM — Production Supabase Schema
-- Run once in Supabase SQL Editor on a fresh project.
-- Order: trainers → membership_plans → clients → payments
-- → notifications → gym_settings (each later table FKs into earlier ones).
-- ============================================================

-- ------------------------------------------------------------
-- 1. TRAINERS  (one row per authenticated gym owner/trainer)
-- ------------------------------------------------------------
create table public.trainers (
  id             uuid primary key default gen_random_uuid(),
  user_id        uuid not null references auth.users(id) on delete cascade,
  trainer_name   text not null,
  gym_name       text not null,
  mobile_number  text not null,
  email          text,
  created_at     timestamptz not null default now(),
  constraint trainers_user_id_unique  unique (user_id),
  constraint trainers_mobile_unique   unique (mobile_number),
  constraint trainers_mobile_format   check (mobile_number ~ '^[6-9][0-9]{9}$'),
  constraint trainers_email_format    check (email is null or email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$')
);

-- ------------------------------------------------------------
-- 2. MEMBERSHIP PLANS  (per-trainer, customizable)
-- ------------------------------------------------------------
create table public.membership_plans (
  id             uuid primary key default gen_random_uuid(),
  trainer_id     uuid not null references public.trainers(id) on delete cascade,
  name           text not null,
  duration_days  integer not null check (duration_days > 0),
  price          numeric(10,2) not null check (price >= 0),
  description    text,
  active         boolean not null default true,
  created_at     timestamptz not null default now(),
  constraint membership_plans_trainer_name_unique unique (trainer_id, name)
);

-- ------------------------------------------------------------
-- 3. CLIENTS
-- ------------------------------------------------------------
create table public.clients (
  id                     uuid primary key default gen_random_uuid(),
  trainer_id             uuid not null references public.trainers(id) on delete cascade,
  full_name              text not null,
  mobile_number          text not null,
  whatsapp_number        text,
  email                  text,
  age                    integer check (age is null or (age > 0 and age < 120)),
  gender                 text check (gender is null or gender in ('Male','Female','Other')),
  address                text,
  emergency_contact      text,
  joining_date           date not null default current_date,
  membership_start_date  date not null,
  membership_end_date    date not null,
  membership_plan_id     uuid references public.membership_plans(id) on delete set null,
  monthly_fee            numeric(10,2) not null default 0 check (monthly_fee >= 0),
  payment_status         text not null default 'PENDING' check (payment_status in ('PAID','PENDING','PARTIAL')),
  notes                  text,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now(),
  constraint clients_mobile_format check (mobile_number ~ '^[6-9][0-9]{9}$'),
  constraint clients_dates_check   check (membership_end_date >= membership_start_date)
);

-- A client's plan must belong to the same trainer (blocks cross-tenant
-- linking even via direct SQL/service-role access, not just the UI)
create or replace function public.validate_client_plan_trainer()
returns trigger language plpgsql as $$
begin
  if new.membership_plan_id is not null then
    if not exists (
      select 1 from public.membership_plans mp
      where mp.id = new.membership_plan_id and mp.trainer_id = new.trainer_id
    ) then
      raise exception 'membership_plan_id does not belong to this trainer';
    end if;
  end if;
  return new;
end;
$$;

create trigger trg_validate_client_plan_trainer
before insert or update on public.clients
for each row execute function public.validate_client_plan_trainer();

-- ------------------------------------------------------------
-- 4. PAYMENTS
-- ------------------------------------------------------------
create table public.payments (
  id                     uuid primary key default gen_random_uuid(),
  trainer_id             uuid not null references public.trainers(id) on delete cascade,
  client_id              uuid not null references public.clients(id) on delete cascade,
  amount                 numeric(10,2) not null check (amount > 0),
  payment_date           date not null default current_date,
  payment_method         text not null check (payment_method in ('Cash','UPI','Razorpay','Other')),
  transaction_id         text,
  membership_start_date  date,
  membership_end_date    date,
  status                 text not null default 'PAID' check (status in ('PAID','PENDING','PARTIAL')),
  notes                  text,
  created_at             timestamptz not null default now(),
  constraint payments_period_check check (
    membership_end_date is null or membership_start_date is null
    or membership_end_date >= membership_start_date
  )
);

-- A payment's client must belong to the same trainer
create or replace function public.validate_payment_client_trainer()
returns trigger language plpgsql as $$
begin
  if not exists (
    select 1 from public.clients c
    where c.id = new.client_id and c.trainer_id = new.trainer_id
  ) then
    raise exception 'client_id does not belong to this trainer';
  end if;
  return new;
end;
$$;

create trigger trg_validate_payment_client_trainer
before insert or update on public.payments
for each row execute function public.validate_payment_client_trainer();

-- Avoid duplicate transaction IDs per trainer (ignores '-' used for cash)
create unique index uq_payments_txn_per_trainer
  on public.payments(trainer_id, transaction_id)
  where transaction_id is not null and transaction_id <> '-';

-- ------------------------------------------------------------
-- 5. NOTIFICATIONS
-- ------------------------------------------------------------
create table public.notifications (
  id             uuid primary key default gen_random_uuid(),
  trainer_id     uuid not null references public.trainers(id) on delete cascade,
  client_id      uuid references public.clients(id) on delete cascade,
  type           text not null check (type in (
                   'EXPIRY_REMINDER','EXPIRED','PAYMENT_RECEIVED',
                   'PAYMENT_PENDING','WELCOME','RENEWAL','PAYMENT_LINK'
                 )),
  title          text not null,
  message        text not null,
  scheduled_for  timestamptz,
  sent_at        timestamptz,
  status         text not null default 'PENDING' check (status in ('PENDING','SENT','FAILED')),
  created_at     timestamptz not null default now()
);

create or replace function public.validate_notification_client_trainer()
returns trigger language plpgsql as $$
begin
  if new.client_id is not null then
    if not exists (
      select 1 from public.clients c
      where c.id = new.client_id and c.trainer_id = new.trainer_id
    ) then
      raise exception 'client_id does not belong to this trainer';
    end if;
  end if;
  return new;
end;
$$;

create trigger trg_validate_notification_client_trainer
before insert or update on public.notifications
for each row execute function public.validate_notification_client_trainer();

-- ------------------------------------------------------------
-- 6. GYM SETTINGS  (one row per trainer)
-- ------------------------------------------------------------
create table public.gym_settings (
  id                uuid primary key default gen_random_uuid(),
  trainer_id        uuid not null references public.trainers(id) on delete cascade,
  gym_name          text not null,
  gym_logo          text,
  gym_address       text,
  gym_mobile        text,
  whatsapp_number   text,
  upi_id            text,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  constraint gym_settings_trainer_unique unique (trainer_id)
);

-- ------------------------------------------------------------
-- INDEXES
-- ------------------------------------------------------------
create index idx_trainers_user_id            on public.trainers(user_id);
create index idx_trainers_mobile             on public.trainers(mobile_number);

create index idx_membership_plans_trainer_id on public.membership_plans(trainer_id);

create index idx_clients_trainer_id          on public.clients(trainer_id);
create index idx_clients_mobile              on public.clients(mobile_number);
create index idx_clients_membership_end_date on public.clients(membership_end_date);
create index idx_clients_plan_id             on public.clients(membership_plan_id);

create index idx_payments_trainer_id         on public.payments(trainer_id);
create index idx_payments_client_id          on public.payments(client_id);
create index idx_payments_date               on public.payments(payment_date);

create index idx_notifications_trainer_id    on public.notifications(trainer_id);
create index idx_notifications_client_id     on public.notifications(client_id);

create index idx_gym_settings_trainer_id     on public.gym_settings(trainer_id);

-- ------------------------------------------------------------
-- updated_at TRIGGERS
-- ------------------------------------------------------------
create or replace function public.set_updated_at()
returns trigger language plpgsql as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

create trigger trg_clients_updated_at
before update on public.clients
for each row execute function public.set_updated_at();

create trigger trg_gym_settings_updated_at
before update on public.gym_settings
for each row execute function public.set_updated_at();

-- ------------------------------------------------------------
-- HELPER: resolve the current logged-in user's trainer row id.
-- security definer lets this bypass RLS on `trainers` itself so
-- policies on other tables can safely call it without recursion.
-- ------------------------------------------------------------
create or replace function public.current_trainer_id()
returns uuid
language sql
security definer
set search_path = public
stable
as $$
  select id from public.trainers where user_id = auth.uid()
$$;

-- ------------------------------------------------------------
-- ROW LEVEL SECURITY
-- ------------------------------------------------------------
alter table public.trainers          enable row level security;
alter table public.membership_plans  enable row level security;
alter table public.clients           enable row level security;
alter table public.payments          enable row level security;
alter table public.notifications     enable row level security;
alter table public.gym_settings      enable row level security;

-- trainers: a user can only ever see/manage their own trainer row
create policy "trainers_select_own" on public.trainers
  for select using (auth.uid() = user_id);
create policy "trainers_insert_own" on public.trainers
  for insert with check (auth.uid() = user_id);
create policy "trainers_update_own" on public.trainers
  for update using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy "trainers_delete_own" on public.trainers
  for delete using (auth.uid() = user_id);

-- membership_plans
create policy "plans_select_own" on public.membership_plans
  for select using (trainer_id = public.current_trainer_id());
create policy "plans_insert_own" on public.membership_plans
  for insert with check (trainer_id = public.current_trainer_id());
create policy "plans_update_own" on public.membership_plans
  for update using (trainer_id = public.current_trainer_id()) with check (trainer_id = public.current_trainer_id());
create policy "plans_delete_own" on public.membership_plans
  for delete using (trainer_id = public.current_trainer_id());

-- clients
create policy "clients_select_own" on public.clients
  for select using (trainer_id = public.current_trainer_id());
create policy "clients_insert_own" on public.clients
  for insert with check (trainer_id = public.current_trainer_id());
create policy "clients_update_own" on public.clients
  for update using (trainer_id = public.current_trainer_id()) with check (trainer_id = public.current_trainer_id());
create policy "clients_delete_own" on public.clients
  for delete using (trainer_id = public.current_trainer_id());

-- payments
create policy "payments_select_own" on public.payments
  for select using (trainer_id = public.current_trainer_id());
create policy "payments_insert_own" on public.payments
  for insert with check (trainer_id = public.current_trainer_id());
create policy "payments_update_own" on public.payments
  for update using (trainer_id = public.current_trainer_id()) with check (trainer_id = public.current_trainer_id());
-- no delete policy on payments: financial records are corrected via new
-- entries, not deleted — omitted entirely, which means default-deny

-- notifications
create policy "notifications_select_own" on public.notifications
  for select using (trainer_id = public.current_trainer_id());
create policy "notifications_insert_own" on public.notifications
  for insert with check (trainer_id = public.current_trainer_id());
create policy "notifications_update_own" on public.notifications
  for update using (trainer_id = public.current_trainer_id()) with check (trainer_id = public.current_trainer_id());
create policy "notifications_delete_own" on public.notifications
  for delete using (trainer_id = public.current_trainer_id());

-- gym_settings
create policy "gym_settings_select_own" on public.gym_settings
  for select using (trainer_id = public.current_trainer_id());
create policy "gym_settings_insert_own" on public.gym_settings
  for insert with check (trainer_id = public.current_trainer_id());
create policy "gym_settings_update_own" on public.gym_settings
  for update using (trainer_id = public.current_trainer_id()) with check (trainer_id = public.current_trainer_id());
create policy "gym_settings_delete_own" on public.gym_settings
  for delete using (trainer_id = public.current_trainer_id());
