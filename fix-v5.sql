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
