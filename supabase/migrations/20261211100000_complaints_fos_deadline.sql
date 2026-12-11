ALTER TABLE public.complaints ADD COLUMN IF NOT EXISTS fos_deadline date GENERATED ALWAYS AS (((final_response_on::timestamp + interval '6 months')::date)) STORED;
