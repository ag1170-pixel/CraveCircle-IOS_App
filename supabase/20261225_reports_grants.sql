-- 20261225_reports_grants.sql
--
-- Reporting never worked from the app: `cravecircle.reports` had row rules (reporter inserts
-- their own; reporter or admin reads; admin closes or deletes) but the `authenticated` role was
-- never granted the table, so every insert failed with "permission denied" (found 2026-12-25
-- testing report/block as two users). Grant the table; the row rules still decide which rows.
--
-- Additive and idempotent. Undo: revoke select, insert, update, delete on cravecircle.reports from authenticated;

SET search_path = cravecircle, public;

grant select, insert, update, delete on cravecircle.reports to authenticated;

notify pgrst, 'reload schema';
