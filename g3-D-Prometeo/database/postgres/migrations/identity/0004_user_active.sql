-- Logical deactivation for identity employees. Rows, assignments and history
-- are preserved; inactive users cannot authenticate.
ALTER TABLE public.users ADD COLUMN active BOOLEAN NOT NULL DEFAULT TRUE;
