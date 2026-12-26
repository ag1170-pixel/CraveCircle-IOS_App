-- Speed indexes (owner yes 2026-12-26). Before this, recipes had only its primary key and was
-- scanned in full 6,002 times; shares 6,193 times. Each index matches a filter or sort the app uses:
--   recipes  ?owner_id=eq.X                      -> recipes(owner_id)
--   recipes  ?order=updated_at.desc&limit&offset -> recipes(updated_at desc)
--   shares   RLS from_user_id / to_user_id, order created_at desc
--   notifications  user_id, order created_at desc
-- CONCURRENTLY: builds without locking the tables; run each statement on its own (no transaction).
-- IF NOT EXISTS: safe to run again.
create index concurrently if not exists recipes_owner_id_idx on cravecircle.recipes (owner_id);
create index concurrently if not exists recipes_updated_at_idx on cravecircle.recipes (updated_at desc);
create index concurrently if not exists shares_to_user_created_idx on cravecircle.shares (to_user_id, created_at desc);
create index concurrently if not exists shares_from_user_created_idx on cravecircle.shares (from_user_id, created_at desc);
create index concurrently if not exists notifications_user_created_idx on cravecircle.notifications (user_id, created_at desc);
