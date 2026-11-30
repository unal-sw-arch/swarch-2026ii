\getenv seed_environment PROMETEO_ENV
\getenv seed_enabled PROMETEO_ENABLE_DEVELOPMENT_FIXTURES
SELECT :'seed_environment' = 'development' AND :'seed_enabled' = '1'
    AS development_allowed
\gset
\if :development_allowed
\else
DO $guard$ BEGIN RAISE EXCEPTION 'Development fixtures are disabled'; END $guard$;
\endif

BEGIN;
-- Serialize opt-in fixtures. Never assign explicit IDs or reset sequences.
SELECT pg_advisory_xact_lock(hashtext('prometeo.catalog.development_seed')::bigint);
-- The fixture is a complete minimal catalog only on an empty catalog.
-- Existing business data, even a partial catalog, is never filled or overwritten.
LOCK TABLE public.menu, public.ingredient_categories IN SHARE ROW EXCLUSIVE MODE;
SELECT NOT EXISTS (SELECT FROM public.menu)
   AND NOT EXISTS (SELECT FROM public.ingredient_categories) AS empty_catalog
\gset
\if :empty_catalog
INSERT INTO public.ingredient_categories(name) VALUES ('Desarrollo');
INSERT INTO public.ingredients(name, category_id)
    SELECT 'Ingrediente de desarrollo', id FROM public.ingredient_categories
    WHERE name = 'Desarrollo';
INSERT INTO public.menu(name) VALUES ('Menú de desarrollo');
INSERT INTO public.menu_categories(menu_id, name)
    SELECT id, 'Productos de desarrollo' FROM public.menu WHERE name = 'Menú de desarrollo';
INSERT INTO public.products(name, value, menu_id, category_id)
    SELECT 'Producto de desarrollo', 10000, menu_id, id FROM public.menu_categories
    WHERE name = 'Productos de desarrollo';
INSERT INTO public.category_product_positions(category_id, product_id, position)
    SELECT category_id, id, 0 FROM public.products WHERE name = 'Producto de desarrollo';
INSERT INTO public.product_ingredients(product_id, ingredient_id)
    SELECT p.id, i.id FROM public.products p CROSS JOIN public.ingredients i
    WHERE p.name = 'Producto de desarrollo' AND i.name = 'Ingrediente de desarrollo';
\endif
COMMIT;
