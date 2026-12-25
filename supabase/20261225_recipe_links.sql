-- Share a recipe by link (owner call 2026-12-25). A recipe the owner shares by link gets
-- visibility 'link': it is never in Discover, search or any feed (RLS: only its owner, and people
-- it was sent to in the app, can list it), but anyone holding its id can open it:
--   recipe_link_preview(id)  title + cover only, for the public link page (anon).
--   recipe_by_link(id)       the whole recipe, for a signed-in CraveCircle user who opened the link.
-- enforce_no_publish_imports still blocks imports from ever becoming 'everyone'.

ALTER TABLE cravecircle.recipes DROP CONSTRAINT IF EXISTS recipes_visibility_check;
ALTER TABLE cravecircle.recipes ADD CONSTRAINT recipes_visibility_check
    CHECK (visibility = ANY (ARRAY['everyone'::text, 'followers'::text, 'link'::text]));

CREATE OR REPLACE FUNCTION cravecircle.recipe_link_preview(p_id text)
RETURNS TABLE (title text, thumbnail_url text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'cravecircle'
AS $$
    SELECT r.title, r.thumbnail_url FROM cravecircle.recipes r
     WHERE r.id = p_id AND r.visibility IN ('everyone', 'link')
     LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION cravecircle.recipe_by_link(p_id text)
RETURNS SETOF cravecircle.recipes
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'cravecircle'
AS $$
    SELECT r.* FROM cravecircle.recipes r
     WHERE r.id = p_id AND r.visibility IN ('everyone', 'link')
     LIMIT 1;
$$;

REVOKE ALL ON FUNCTION cravecircle.recipe_link_preview(text) FROM PUBLIC;
REVOKE ALL ON FUNCTION cravecircle.recipe_by_link(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION cravecircle.recipe_link_preview(text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION cravecircle.recipe_by_link(text) TO authenticated;

NOTIFY pgrst, 'reload schema';
