-- גרסה 6 של ההגדרה: סוג הכנסה (הכנסה רגילה או כסף מוחזק, כמו כסף להקה)
alter table public.incomes add column if not exists kind text not null default 'income' check (kind in ('income','held'));
notify pgrst, 'reload schema';
