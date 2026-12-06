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
