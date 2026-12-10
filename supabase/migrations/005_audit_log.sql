BEGIN;

CREATE TABLE public.audit_log (
    id bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    occurred_at timestamptz NOT NULL DEFAULT clock_timestamp(),
    transaction_id bigint NOT NULL DEFAULT txid_current(),
    actor_id uuid,
    table_name text NOT NULL,
    operation text NOT NULL CHECK (operation IN ('INSERT','UPDATE','DELETE')),
    old_data jsonb,
    new_data jsonb
);

ALTER TABLE public.audit_log ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.audit_log FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.audit_log TO authenticated;
CREATE POLICY "audit: admin read" ON public.audit_log
    FOR SELECT TO authenticated USING (public.is_admin());

CREATE INDEX audit_log_occurred_idx ON public.audit_log (occurred_at DESC);
CREATE INDEX audit_log_transaction_idx ON public.audit_log (transaction_id);

CREATE FUNCTION public.write_audit_log()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = ''
AS $$
DECLARE
    v_old jsonb;
    v_new jsonb;
BEGIN
    IF TG_OP <> 'INSERT' THEN v_old := to_jsonb(OLD); END IF;
    IF TG_OP <> 'DELETE' THEN v_new := to_jsonb(NEW); END IF;

    IF TG_OP = 'UPDATE' THEN
        IF TG_TABLE_NAME = 'allowed_users' THEN
            IF (v_old - 'last_seen_at') = (v_new - 'last_seen_at') THEN
                RETURN NEW;
            END IF;
        ELSIF TG_TABLE_NAME = 'rsvps' THEN
            IF (v_old - 'updated_at') = (v_new - 'updated_at') THEN
                RETURN NEW;
            END IF;
        ELSIF v_old = v_new THEN
            RETURN NEW;
        END IF;
    END IF;

    INSERT INTO public.audit_log
        (actor_id, table_name, operation, old_data, new_data)
    VALUES (auth.uid(), TG_TABLE_NAME, TG_OP, v_old, v_new);

    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;
    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.write_audit_log() FROM PUBLIC, anon, authenticated;

CREATE TRIGGER audit_events AFTER INSERT OR UPDATE OR DELETE ON public.events
FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER audit_event_races AFTER INSERT OR UPDATE OR DELETE ON public.event_races
FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER audit_rsvps AFTER INSERT OR UPDATE OR DELETE ON public.rsvps
FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();
CREATE TRIGGER audit_allowed_users AFTER INSERT OR UPDATE OR DELETE ON public.allowed_users
FOR EACH ROW EXECUTE FUNCTION public.write_audit_log();

COMMIT;
