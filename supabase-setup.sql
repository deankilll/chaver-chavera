-- =====================================================
-- חבר חברה מתחת לאפס · הגדרת מסד נתונים · גרסה 1
-- =====================================================
-- לפני ההרצה: החלף את שתי כתובות המייל בשורות 12-13
-- לכתובות שאיתן אתה ובת הזוג תתחברו לאפליקציה.
-- רק כתובות שמופיעות כאן יוכלו לראות נתונים.
-- =====================================================

create table if not exists public.household_members (email text primary key);

insert into public.household_members (email) values
  ('dean@example.com'),
  ('partner@example.com')
on conflict do nothing;

-- ---------- פונקציית חברות ----------
create or replace function public.is_member()
returns boolean language sql stable security definer set search_path = public, auth as $$
  select exists (
    select 1 from auth.users u
    join public.household_members m on lower(m.email) = lower(u.email)
    where u.id = auth.uid()
  );
$$;

-- ---------- טבלאות ----------
create table if not exists public.profiles (
  id uuid primary key references auth.users on delete cascade,
  name text not null default '',
  theme text not null default 'light',
  main_currency text not null default 'ILS' check (main_currency in ('ILS','EUR')),
  shortcut_token uuid not null default gen_random_uuid() unique,
  created_at timestamptz not null default now()
);

create table if not exists public.categories (
  id bigint generated always as identity primary key,
  name text not null,
  icon text not null default 'tag',
  sort int not null default 0
);

create table if not exists public.expenses (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  scope text not null default 'personal' check (scope in ('personal','shared')),
  my_share numeric not null default 50 check (my_share between 0 and 100),
  amount numeric(12,2) not null check (amount >= 0),
  currency text not null default 'ILS' check (currency in ('ILS','EUR','USD')),
  merchant text not null default '',
  note text not null default '',
  category_id bigint references public.categories(id) on delete set null,
  spent_at timestamptz not null default now(),
  source text not null default 'manual' check (source in ('manual','applepay','import','fixed')),
  fixed_id bigint,
  fixed_month date,
  created_at timestamptz not null default now(),
  unique (fixed_id, fixed_month)
);
create index if not exists expenses_spent_idx on public.expenses (spent_at);

create table if not exists public.incomes (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  amount numeric(12,2) not null check (amount >= 0),
  currency text not null default 'ILS' check (currency in ('ILS','EUR','USD')),
  label text not null default '',
  received_at timestamptz not null default now(),
  created_at timestamptz not null default now()
);

create table if not exists public.budgets (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  category_id bigint not null references public.categories(id) on delete cascade,
  amount numeric(12,2) not null check (amount >= 0),
  currency text not null default 'ILS' check (currency in ('ILS','EUR')),
  unique (user_id, category_id)
);

create table if not exists public.fixed_expenses (
  id bigint generated always as identity primary key,
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  scope text not null default 'personal' check (scope in ('personal','shared')),
  my_share numeric not null default 50 check (my_share between 0 and 100),
  name text not null,
  amount numeric(12,2) not null check (amount >= 0),
  currency text not null default 'ILS' check (currency in ('ILS','EUR','USD')),
  category_id bigint references public.categories(id) on delete set null,
  day_of_month int not null default 1 check (day_of_month between 1 and 28),
  every_months int not null default 1 check (every_months between 1 and 12),
  variable boolean not null default false,
  start_month date not null default date_trunc('month', now())::date,
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.merchant_rules (
  merchant text primary key,
  category_id bigint references public.categories(id) on delete cascade
);

-- ---------- יצירת פרופיל אוטומטית בהרשמה ----------
create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  insert into public.profiles (id, name)
  values (new.id, coalesce(new.raw_user_meta_data->>'name', split_part(new.email, '@', 1)))
  on conflict do nothing;
  return new;
end; $$;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------- גישה ל-API (רק למשתמשים מחוברים) ----------
grant usage on schema public to anon, authenticated;
grant select, insert, update, delete on all tables in schema public to authenticated;
grant usage, select on all sequences in schema public to authenticated;
revoke all on all tables in schema public from anon;

-- ---------- הרשאות (RLS) ----------
alter table public.household_members enable row level security;
alter table public.profiles       enable row level security;
alter table public.categories     enable row level security;
alter table public.expenses       enable row level security;
alter table public.incomes        enable row level security;
alter table public.budgets        enable row level security;
alter table public.fixed_expenses enable row level security;
alter table public.merchant_rules enable row level security;

-- פרופילים: שניכם רואים, כל אחד מעדכן את שלו
create policy profiles_read on public.profiles for select to authenticated using (is_member());
create policy profiles_update on public.profiles for update to authenticated using (id = auth.uid() and is_member());

-- קטגוריות וחוקי בתי עסק: משותפים
create policy cat_all on public.categories for all to authenticated using (is_member()) with check (is_member());
create policy rules_all on public.merchant_rules for all to authenticated using (is_member()) with check (is_member());

-- הוצאות: שניכם רואים הכול; כל אחד עורך את שלו, ומשותפות עורכים שניכם
create policy exp_read on public.expenses for select to authenticated using (is_member());
create policy exp_insert on public.expenses for insert to authenticated with check (is_member() and user_id = auth.uid());
create policy exp_update on public.expenses for update to authenticated using (is_member() and (user_id = auth.uid() or scope = 'shared'));
create policy exp_delete on public.expenses for delete to authenticated using (is_member() and (user_id = auth.uid() or scope = 'shared'));

-- הכנסות: פרטיות לגמרי
create policy inc_all on public.incomes for all to authenticated
  using (is_member() and user_id = auth.uid()) with check (is_member() and user_id = auth.uid());

-- תקציבים: שניכם רואים, כל אחד עורך את שלו
create policy bud_read on public.budgets for select to authenticated using (is_member());
create policy bud_write on public.budgets for all to authenticated
  using (is_member() and user_id = auth.uid()) with check (is_member() and user_id = auth.uid());

-- הוצאות קבועות: כמו הוצאות
create policy fix_read on public.fixed_expenses for select to authenticated using (is_member());
create policy fix_insert on public.fixed_expenses for insert to authenticated with check (is_member() and user_id = auth.uid());
create policy fix_update on public.fixed_expenses for update to authenticated using (is_member() and (user_id = auth.uid() or scope = 'shared'));
create policy fix_delete on public.fixed_expenses for delete to authenticated using (is_member() and (user_id = auth.uid() or scope = 'shared'));

-- ---------- רישום מהקיצור של Apple Pay ----------
create or replace function public.currency_symbol(c text)
returns text language sql immutable as $$
  select case c when 'EUR' then '€' when 'USD' then '$' else '₪' end;
$$;

-- תיקון: התראה בטקסט נקי (גרסה 2 של ההגדרה)
do $$ begin
  if not exists (select 1 from pg_type where typname = 'text/plain') then
    create domain "text/plain" as text;
  end if;
end $$;
drop function if exists public.log_apple_pay(uuid, text, text, text);
create or replace function public.log_apple_pay(
  p_token uuid, p_amount text, p_merchant text default '', p_card text default ''
) returns "text/plain"
language plpgsql security definer set search_path = public as $$
declare
  v_user uuid;
  v_clean text;
  v_amount numeric;
  v_cur text := 'ILS';
  v_merchant text := trim(coalesce(p_merchant, ''));
  v_cat bigint;
  v_cat_name text;
  v_budget numeric;
  v_bcur text;
  v_spent numeric;
  v_msg text;
begin
  select id into v_user from profiles where shortcut_token = p_token;
  if v_user is null then
    raise exception 'קוד קיצור לא תקין';
  end if;

  if p_amount ~ '(€|EUR)' then v_cur := 'EUR';
  elsif p_amount ~ '(\$|USD)' then v_cur := 'USD';
  end if;

  v_clean := regexp_replace(coalesce(p_amount, ''), '[^0-9.,]', '', 'g');
  if v_clean ~ ',' and v_clean ~ '\.' then
    if position(',' in v_clean) < position('.' in v_clean) then
      v_clean := replace(v_clean, ',', '');
    else
      v_clean := replace(replace(v_clean, '.', ''), ',', '.');
    end if;
  elsif v_clean ~ ',' then
    if v_clean ~ ',\d{1,2}$' then v_clean := replace(v_clean, ',', '.');
    else v_clean := replace(v_clean, ',', '');
    end if;
  end if;
  if v_clean = '' then
    raise exception 'לא זוהה סכום';
  end if;
  v_amount := v_clean::numeric;

  select category_id into v_cat from merchant_rules where lower(merchant) = lower(v_merchant);

  insert into expenses (user_id, amount, currency, merchant, note, category_id, source)
  values (v_user, v_amount, v_cur, v_merchant, coalesce(p_card, ''), v_cat, 'applepay');

  v_msg := 'נרשם: ' || currency_symbol(v_cur) || trim(to_char(v_amount, case when v_amount = trunc(v_amount) then 'FM999G999' else 'FM999G999D00' end)) ||
           case when v_merchant <> '' then ' · ' || v_merchant else '' end;

  if v_cat is not null then
    select name into v_cat_name from categories where id = v_cat;
    select amount, currency into v_budget, v_bcur from budgets where user_id = v_user and category_id = v_cat;
    if v_budget is not null then
      select coalesce(sum(case when scope = 'shared'
                               then amount * (case when user_id = v_user then my_share else 100 - my_share end) / 100
                               else amount end), 0)
        into v_spent
        from expenses
       where category_id = v_cat
         and currency = v_bcur
         and spent_at >= date_trunc('month', now())
         and (user_id = v_user or scope = 'shared');
      v_msg := v_msg || ' · ' || v_cat_name || ': ' ||
        case when v_budget - v_spent >= 0
             then 'נשארו ' || currency_symbol(v_bcur) || trim(to_char(v_budget - v_spent, 'FM999G999'))
             else 'חריגה של ' || currency_symbol(v_bcur) || trim(to_char(v_spent - v_budget, 'FM999G999')) || ' · היסססס'
        end;
    end if;
  end if;

  return v_msg;
end; $$;

revoke all on function public.log_apple_pay(uuid, text, text, text) from public;
grant execute on function public.log_apple_pay(uuid, text, text, text) to anon, authenticated;


-- ---------- קטגוריות התחלתיות ----------
insert into public.categories (name, icon, sort) values
  ('סופר', 'shopping-cart', 1),
  ('אוכל בחוץ', 'tools-kitchen-2', 2),
  ('תחבורה', 'car', 3),
  ('בית', 'home', 4),
  ('חתולות', 'fish', 5),
  ('בילויים', 'confetti', 6),
  ('בריאות', 'heart', 7),
  ('ביגוד', 'shirt', 8),
  ('מנויים', 'repeat', 9),
  ('אחר', 'dots', 10);

-- גרסה 3 של ההגדרה: תקציבים משותפים
alter table public.budgets add column if not exists scope text not null default 'personal' check (scope in ('personal','shared'));
alter table public.budgets drop constraint if exists budgets_user_id_category_id_key;
create unique index if not exists budgets_personal_uniq on public.budgets (user_id, category_id) where scope = 'personal';
create unique index if not exists budgets_shared_uniq on public.budgets (category_id) where scope = 'shared';
drop policy if exists bud_write on public.budgets;
drop policy if exists bud_insert on public.budgets;
drop policy if exists bud_update on public.budgets;
drop policy if exists bud_delete on public.budgets;
create policy bud_insert on public.budgets for insert to authenticated with check (is_member() and user_id = auth.uid());
create policy bud_update on public.budgets for update to authenticated using (is_member() and (user_id = auth.uid() or scope = 'shared'));
create policy bud_delete on public.budgets for delete to authenticated using (is_member() and (user_id = auth.uid() or scope = 'shared'));
alter table public.categories add column if not exists kind text not null default 'expense' check (kind in ('expense','saving'));
insert into public.categories (name, icon, sort, kind) select 'חיסכון', 'pig-money', 11, 'saving' where not exists (select 1 from public.categories where kind = 'saving');
drop function if exists public.log_apple_pay(uuid, text, text, text);
create or replace function public.log_apple_pay(
  p_token uuid, p_amount text, p_merchant text default '', p_card text default ''
) returns "text/plain"
language plpgsql security definer set search_path = public as $$
declare
  v_user uuid;
  v_clean text;
  v_amount numeric;
  v_cur text := 'ILS';
  v_merchant text := trim(coalesce(p_merchant, ''));
  v_cat bigint;
  v_cat_name text;
  v_budget numeric;
  v_bcur text;
  v_spent numeric;
  v_msg text;
begin
  select id into v_user from profiles where shortcut_token = p_token;
  if v_user is null then
    raise exception 'קוד קיצור לא תקין';
  end if;

  if p_amount ~ '(€|EUR)' then v_cur := 'EUR';
  elsif p_amount ~ '(\$|USD)' then v_cur := 'USD';
  end if;

  v_clean := regexp_replace(coalesce(p_amount, ''), '[^0-9.,]', '', 'g');
  if v_clean ~ ',' and v_clean ~ '\.' then
    if position(',' in v_clean) < position('.' in v_clean) then
      v_clean := replace(v_clean, ',', '');
    else
      v_clean := replace(replace(v_clean, '.', ''), ',', '.');
    end if;
  elsif v_clean ~ ',' then
    if v_clean ~ ',\d{1,2}$' then v_clean := replace(v_clean, ',', '.');
    else v_clean := replace(v_clean, ',', '');
    end if;
  end if;
  if v_clean = '' then
    raise exception 'לא זוהה סכום';
  end if;
  v_amount := v_clean::numeric;

  select category_id into v_cat from merchant_rules where lower(merchant) = lower(v_merchant);

  insert into expenses (user_id, amount, currency, merchant, note, category_id, source)
  values (v_user, v_amount, v_cur, v_merchant, coalesce(p_card, ''), v_cat, 'applepay');

  v_msg := 'נרשם: ' || currency_symbol(v_cur) || trim(to_char(v_amount, case when v_amount = trunc(v_amount) then 'FM999G999' else 'FM999G999D00' end)) ||
           case when v_merchant <> '' then ' · ' || v_merchant else '' end;

  if v_cat is not null then
    select name into v_cat_name from categories where id = v_cat;
    select amount, currency into v_budget, v_bcur from budgets where user_id = v_user and category_id = v_cat and scope = 'personal';
    if v_budget is not null then
      select coalesce(sum(case when scope = 'shared'
                               then case when exists (select 1 from budgets b where b.scope = 'shared' and b.category_id = v_cat) then 0
                                    else amount * (case when user_id = v_user then my_share else 100 - my_share end) / 100 end
                               else amount end), 0)
        into v_spent
        from expenses
       where category_id = v_cat
         and currency = v_bcur
         and spent_at >= date_trunc('month', now())
         and ((scope = 'personal' and user_id = v_user) or scope = 'shared');
      v_msg := v_msg || ' · ' || v_cat_name || ': ' ||
        case when v_budget - v_spent >= 0
             then 'נשארו ' || currency_symbol(v_bcur) || trim(to_char(v_budget - v_spent, 'FM999G999'))
             else 'חריגה של ' || currency_symbol(v_bcur) || trim(to_char(v_spent - v_budget, 'FM999G999')) || ' · היסססס'
        end;
    end if;
  end if;

  return v_msg;
end; $$;

revoke all on function public.log_apple_pay(uuid, text, text, text) from public;
grant execute on function public.log_apple_pay(uuid, text, text, text) to anon, authenticated;

-- גרסה 4 של ההגדרה: הוצאות מוכרות, פרטי עסק, חניון ומותרות
alter table public.expenses add column if not exists deductible smallint not null default 0 check (deductible between 0 and 100);
alter table public.fixed_expenses add column if not exists deductible smallint not null default 0 check (deductible between 0 and 100);
alter table public.profiles add column if not exists business_type text check (business_type in ('patur','murshe'));
alter table public.profiles add column if not exists tax_rate numeric not null default 20 check (tax_rate between 0 and 50);
do $$ begin
  if not exists (select 1 from public.categories where name = 'חניון') then
    update public.categories set sort = sort * 10;
    insert into public.categories (name, icon, sort) values ('חניון', 'parking', 35), ('מותרות', 'diamond', 95);
  end if;
end $$;

-- גרסה 5 של ההגדרה: קטגוריית ציוד מוזיקה עם ברירת מחדל של הוצאה מוכרת
alter table public.categories add column if not exists default_deductible smallint not null default 0 check (default_deductible between 0 and 100);
insert into public.categories (name, icon, sort, default_deductible)
select 'ציוד מוזיקה', 'guitar-pick', 98, 100
where not exists (select 1 from public.categories where name = 'ציוד מוזיקה');
notify pgrst, 'reload schema';
insert into public.categories (name, icon, sort)
select 'ביטוח', 'shield', 96 where not exists (select 1 from public.categories where name = 'ביטוח');
insert into public.categories (name, icon, sort)
select 'מיסים', 'receipt-tax', 97 where not exists (select 1 from public.categories where name = 'מיסים');
notify pgrst, 'reload schema';

-- גרסה 6 של ההגדרה: סוג הכנסה (הכנסה רגילה או כסף מוחזק, כמו כסף להקה)
alter table public.incomes add column if not exists kind text not null default 'income' check (kind in ('income','held'));
notify pgrst, 'reload schema';

-- ===== fix-v7 =====
-- =====================================================
-- חבר חברה מתחת לאפס · עדכון אבטחה (fix-v7)
-- להריץ רק אחרי שהאפליקציה מראה "גרסה 16"
-- =====================================================

-- 1. הקוד של הקיצור גלוי רק לבעליו
revoke select, update on public.profiles from anon, authenticated;
do $$
declare sel text; upd text;
begin
  select string_agg(quote_ident(column_name), ', ') into sel
    from information_schema.columns
   where table_schema = 'public' and table_name = 'profiles' and column_name <> 'shortcut_token';
  select string_agg(quote_ident(column_name), ', ') into upd
    from information_schema.columns
   where table_schema = 'public' and table_name = 'profiles'
     and column_name not in ('id', 'shortcut_token', 'created_at');
  execute format('grant select (%s) on public.profiles to authenticated', sel);
  execute format('grant update (%s) on public.profiles to authenticated', upd);
end $$;

create or replace function public.my_shortcut_token()
returns uuid language sql stable security definer set search_path = public as $$
  select shortcut_token from profiles where id = auth.uid() and is_member();
$$;
revoke all on function public.my_shortcut_token() from public;
grant execute on function public.my_shortcut_token() to authenticated;

create or replace function public.rotate_shortcut_token()
returns uuid language plpgsql security definer set search_path = public as $$
declare t uuid := gen_random_uuid();
begin
  if auth.uid() is null or not is_member() then
    raise exception 'אין הרשאה';
  end if;
  update profiles set shortcut_token = t where id = auth.uid();
  return t;
end; $$;
revoke all on function public.rotate_shortcut_token() from public;
grant execute on function public.rotate_shortcut_token() to authenticated;

-- 2. הגבלת אורך וסכום ברישום מהקיצור
create or replace function public.log_apple_pay(
  p_token uuid, p_amount text, p_merchant text default '', p_card text default ''
) returns "text/plain"
language plpgsql security definer set search_path = public as $$
declare
  v_user uuid;
  v_clean text;
  v_amount numeric;
  v_cur text := 'ILS';
  v_merchant text := left(trim(coalesce(p_merchant, '')), 80);
  v_card text := left(trim(coalesce(p_card, '')), 60);
  v_cat bigint;
  v_cat_name text;
  v_budget numeric;
  v_bcur text;
  v_spent numeric;
  v_msg text;
begin
  select id into v_user from profiles where shortcut_token = p_token;
  if v_user is null then
    raise exception 'קוד קיצור לא תקין';
  end if;

  p_amount := left(coalesce(p_amount, ''), 40);
  if p_amount ~ '(€|EUR)' then v_cur := 'EUR';
  elsif p_amount ~ '(\$|USD)' then v_cur := 'USD';
  end if;

  v_clean := regexp_replace(coalesce(p_amount, ''), '[^0-9.,]', '', 'g');
  if v_clean ~ ',' and v_clean ~ '\.' then
    if position(',' in v_clean) < position('.' in v_clean) then
      v_clean := replace(v_clean, ',', '');
    else
      v_clean := replace(replace(v_clean, '.', ''), ',', '.');
    end if;
  elsif v_clean ~ ',' then
    if v_clean ~ ',\d{1,2}$' then v_clean := replace(v_clean, ',', '.');
    else v_clean := replace(v_clean, ',', '');
    end if;
  end if;
  if v_clean = '' then
    raise exception 'לא זוהה סכום';
  end if;
  begin
    v_amount := v_clean::numeric;
  exception when others then
    raise exception 'לא זוהה סכום';
  end;
  if v_amount <= 0 or v_amount > 100000 then
    raise exception 'סכום לא סביר';
  end if;

  select category_id into v_cat from merchant_rules where lower(merchant) = lower(v_merchant);

  insert into expenses (user_id, amount, currency, merchant, note, category_id, source)
  values (v_user, v_amount, v_cur, v_merchant, v_card, v_cat, 'applepay');

  v_msg := 'נרשם: ' || currency_symbol(v_cur) || trim(to_char(v_amount, case when v_amount = trunc(v_amount) then 'FM999G999' else 'FM999G999D00' end)) ||
           case when v_merchant <> '' then ' · ' || v_merchant else '' end;

  if v_cat is not null then
    select name into v_cat_name from categories where id = v_cat;
    select amount, currency into v_budget, v_bcur from budgets where user_id = v_user and category_id = v_cat and scope = 'personal';
    if v_budget is not null then
      select coalesce(sum(case when scope = 'shared'
                               then case when exists (select 1 from budgets b where b.scope = 'shared' and b.category_id = v_cat) then 0
                                    else amount * (case when user_id = v_user then my_share else 100 - my_share end) / 100 end
                               else amount end), 0)
        into v_spent
        from expenses
       where category_id = v_cat
         and currency = v_bcur
         and spent_at >= date_trunc('month', now())
         and ((scope = 'personal' and user_id = v_user) or scope = 'shared');
      v_msg := v_msg || ' · ' || v_cat_name || ': ' ||
        case when v_budget - v_spent >= 0
             then 'נשארו ' || currency_symbol(v_bcur) || trim(to_char(v_budget - v_spent, 'FM999G999'))
             else 'חריגה של ' || currency_symbol(v_bcur) || trim(to_char(v_spent - v_budget, 'FM999G999')) || ' · היסססס'
        end;
    end if;
  end if;

  return v_msg;
end; $$;

revoke all on function public.log_apple_pay(uuid, text, text, text) from public;
grant execute on function public.log_apple_pay(uuid, text, text, text) to anon, authenticated;

notify pgrst, 'reload schema';

-- ===== fix-v8 =====
-- =====================================================
-- חבר חברה מתחת לאפס · עדכון מסד נתונים (fix-v8)
-- להריץ לפני שפותחים את גרסה 17
-- =====================================================

-- סימון אם הכנסה כוללת מע״מ
alter table public.incomes add column if not exists vat boolean not null default true;

notify pgrst, 'reload schema';
