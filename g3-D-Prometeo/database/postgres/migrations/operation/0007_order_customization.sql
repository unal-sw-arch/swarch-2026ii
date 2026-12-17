-- Orders v1.3: customer notes, line customization and parent/child lines.
-- The migration runner owns the transaction. All changes are additive; rows
-- created by previous versions keep NULL notes and empty customization.

ALTER TABLE public.orders
    ADD COLUMN description TEXT NULL
        CHECK (description IS NULL OR length(description) <= 1000);

ALTER TABLE public.order_items
    ADD COLUMN specifications TEXT NULL
        CHECK (specifications IS NULL OR length(specifications) <= 1000),
    ADD COLUMN parent_order_item_id INTEGER NULL
        REFERENCES public.order_items(id) ON DELETE CASCADE,
    ADD COLUMN category_name TEXT NOT NULL DEFAULT '',
    ADD COLUMN category_special BOOLEAN NOT NULL DEFAULT false;

-- A line can never be its own parent. The service also checks the parent is in
-- the same order and that the child's category is special.
ALTER TABLE public.order_items
    ADD CONSTRAINT order_items_not_own_parent
        CHECK (parent_order_item_id IS NULL OR parent_order_item_id <> id);

CREATE INDEX order_items_parent_order_item_id_idx
    ON public.order_items (parent_order_item_id)
    WHERE parent_order_item_id IS NOT NULL;

-- Removed ingredients belong to the line. Operation keeps no ingredient table,
-- so `ingredient_id` references the catalog contract without a local FK.
CREATE TABLE public.order_item_removed_ingredients (
    order_item_id INTEGER NOT NULL
        REFERENCES public.order_items(id) ON DELETE CASCADE,
    ingredient_id INTEGER NOT NULL CHECK (ingredient_id > 0),
    PRIMARY KEY (order_item_id, ingredient_id)
);

-- The local catalog projection now carries what the editor needs to render
-- customization: description, the category path/special flag and its
-- ingredients. Events from older producers default to NULL/empty/false/[].
ALTER TABLE public.catalog_products
    ADD COLUMN description TEXT NULL,
    ADD COLUMN category_name TEXT NOT NULL DEFAULT '',
    ADD COLUMN category_special BOOLEAN NOT NULL DEFAULT false,
    ADD COLUMN ingredients JSONB NOT NULL DEFAULT '[]';
