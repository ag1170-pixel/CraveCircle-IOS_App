-- Imported recipes reach all of the owner's own devices (owner call 2026-12-26), privately.
-- visibility 'private': only the owner can see it (recipes_select already allows owner_id =
-- auth.uid()); never in Discover, search, feeds or by link. enforce_no_publish_imports still
-- refuses imports as 'everyone'. A new, changed or deleted recipe nudges the owner's devices
-- through user_sync (see 20261226_user_sync.sql), so they re-read without being refreshed.

ALTER TABLE cravecircle.recipes DROP CONSTRAINT IF EXISTS recipes_visibility_check;
ALTER TABLE cravecircle.recipes ADD CONSTRAINT recipes_visibility_check
    CHECK (visibility = ANY (ARRAY['everyone'::text, 'followers'::text, 'link'::text, 'private'::text]));

CREATE OR REPLACE FUNCTION cravecircle.bump_recipe_owner_sync()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'cravecircle'
AS $$
DECLARE
    who uuid := COALESCE(NEW.owner_id, OLD.owner_id);
BEGIN
    IF who IS NOT NULL THEN
        INSERT INTO cravecircle.user_sync (user_id, changed_at, what)
        VALUES (who, now(), 'recipes')
        ON CONFLICT (user_id) DO UPDATE SET changed_at = excluded.changed_at, what = excluded.what;
    END IF;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS bump_recipe_owner_sync ON cravecircle.recipes;
CREATE TRIGGER bump_recipe_owner_sync AFTER INSERT OR UPDATE OR DELETE ON cravecircle.recipes
    FOR EACH ROW EXECUTE FUNCTION cravecircle.bump_recipe_owner_sync();
