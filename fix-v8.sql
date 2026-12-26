-- =====================================================
-- חבר חברה מתחת לאפס · עדכון מסד נתונים (fix-v8)
-- להריץ לפני שפותחים את גרסה 17
-- =====================================================

-- סימון אם הכנסה כוללת מע״מ
alter table public.incomes add column if not exists vat boolean not null default true;

notify pgrst, 'reload schema';
