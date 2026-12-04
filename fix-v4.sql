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
notify pgrst, 'reload schema';
