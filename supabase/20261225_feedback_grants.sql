-- Report Issue, app feedback and "request this recipe" all failed with "check your connection"
-- (found 2026-12-25): user_feedback and search_requests had row rules for signed-in users but
-- no table permission, so every insert was refused before the rules ran. The rules still
-- decide which rows: own feedback only, admins see all; own search request only.
-- Guardrail G24 keeps every table with a policy paired with its grant.
-- user_feedback: its rules (feedback_insert_own, feedback_select_own_or_admin,
-- feedback_update_admin, feedback_delete_admin) were made outside this folder.
grant select, insert, update, delete on cravecircle.user_feedback to authenticated;
grant insert on cravecircle.search_requests to authenticated;
notify pgrst, 'reload schema';
