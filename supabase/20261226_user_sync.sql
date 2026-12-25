-- Live updates for a person's own likes and saves across their devices (owner call 2026-12-26:
-- "the trigger should be there"). Privacy first: nobody is told about anyone else's saves.
-- Each change to recipe_likes / recipe_saves bumps that person's one row in user_sync. Their
-- devices listen (Supabase Realtime) to UPDATEs of their own row only (RLS: select own), and on a
-- bump re-read their likes and saves from the database, which stays the source of truth.

CREATE TABLE IF NOT EXISTS cravecircle.user_sync (
    user_id uuid PRIMARY KEY REFERENCES cravecircle.profiles (id) ON DELETE CASCADE,
    changed_at timestamptz NOT NULL DEFAULT now(),
    what text NOT NULL DEFAULT ''
);
ALTER TABLE cravecircle.user_sync ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS user_sync_select_own ON cravecircle.user_sync;
CREATE POLICY user_sync_select_own ON cravecircle.user_sync FOR SELECT TO authenticated
    USING (user_id = auth.uid());
GRANT SELECT ON cravecircle.user_sync TO authenticated;   -- writes only through the trigger below

CREATE OR REPLACE FUNCTION cravecircle.bump_user_sync()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'cravecircle'
AS $$
DECLARE
    who uuid := COALESCE(NEW.user_id, OLD.user_id);
BEGIN
    INSERT INTO cravecircle.user_sync (user_id, changed_at, what)
    VALUES (who, now(), TG_TABLE_NAME)
    ON CONFLICT (user_id) DO UPDATE SET changed_at = excluded.changed_at, what = excluded.what;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS bump_user_sync ON cravecircle.recipe_likes;
CREATE TRIGGER bump_user_sync AFTER INSERT OR DELETE ON cravecircle.recipe_likes
    FOR EACH ROW EXECUTE FUNCTION cravecircle.bump_user_sync();
DROP TRIGGER IF EXISTS bump_user_sync ON cravecircle.recipe_saves;
CREATE TRIGGER bump_user_sync AFTER INSERT OR DELETE ON cravecircle.recipe_saves
    FOR EACH ROW EXECUTE FUNCTION cravecircle.bump_user_sync();

-- Everyone already signed in gets their row, so the first change is an UPDATE their devices see.
INSERT INTO cravecircle.user_sync (user_id) SELECT id FROM cravecircle.profiles ON CONFLICT DO NOTHING;
CREATE OR REPLACE FUNCTION cravecircle.add_user_sync_row()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'cravecircle'
AS $$ BEGIN INSERT INTO cravecircle.user_sync (user_id) VALUES (NEW.id) ON CONFLICT DO NOTHING; RETURN NULL; END; $$;
DROP TRIGGER IF EXISTS add_user_sync_row ON cravecircle.profiles;
CREATE TRIGGER add_user_sync_row AFTER INSERT ON cravecircle.profiles
    FOR EACH ROW EXECUTE FUNCTION cravecircle.add_user_sync_row();

DO $$ BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_publication_tables
                   WHERE pubname = 'supabase_realtime' AND schemaname = 'cravecircle' AND tablename = 'user_sync') THEN
        ALTER PUBLICATION supabase_realtime ADD TABLE cravecircle.user_sync;
    END IF;
END $$;
