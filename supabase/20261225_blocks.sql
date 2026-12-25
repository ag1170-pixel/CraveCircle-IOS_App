-- 20261225_blocks.sql
--
-- Block a user (App Store guideline 1.2: apps with user posts must let people block abusive
-- users). One row per (blocker, blocked). The app hides the blocked person's recipes and
-- comments for the blocker; each person can only see, add and remove their own blocks.
-- Blocking also files a 'user' report (cravecircle.reports) so the team hears about it.
--
-- Additive and idempotent: creates one table and its row rules, changes nothing else.
-- Undo: drop table cravecircle.blocks;

SET search_path = cravecircle, public;

create table if not exists cravecircle.blocks (
    blocker_id  uuid        not null default auth.uid() references cravecircle.profiles(id) on delete cascade,
    blocked_id  uuid        not null references cravecircle.profiles(id) on delete cascade,
    created_at  timestamptz not null default now(),
    primary key (blocker_id, blocked_id),
    check (blocker_id <> blocked_id)
);

alter table cravecircle.blocks enable row level security;
grant select, insert, delete on cravecircle.blocks to authenticated;

drop policy if exists blocks_select_own on cravecircle.blocks;
create policy blocks_select_own
    on cravecircle.blocks for select
    to authenticated
    using (blocker_id = auth.uid());

drop policy if exists blocks_insert_own on cravecircle.blocks;
create policy blocks_insert_own
    on cravecircle.blocks for insert
    to authenticated
    with check (blocker_id = auth.uid());

drop policy if exists blocks_delete_own on cravecircle.blocks;
create policy blocks_delete_own
    on cravecircle.blocks for delete
    to authenticated
    using (blocker_id = auth.uid());

notify pgrst, 'reload schema';
