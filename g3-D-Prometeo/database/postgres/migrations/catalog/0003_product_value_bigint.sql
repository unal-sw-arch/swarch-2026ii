-- Preserve the source API's nonnegative JavaScript safe-integer peso range.
-- The original products_value_check continues enforcing value >= 0.
ALTER TABLE public.products ALTER COLUMN value TYPE BIGINT;
ALTER TABLE public.products ADD CONSTRAINT products_value_safe_integer_check
    CHECK (value <= 9007199254740991);
