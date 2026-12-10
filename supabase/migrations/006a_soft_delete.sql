BEGIN;
ALTER TABLE public.events ADD COLUMN deleted_at timestamptz, ADD COLUMN deleted_by uuid;

CREATE POLICY "events: hide deleted" ON public.events AS RESTRICTIVE
FOR ALL TO authenticated USING (deleted_at IS NULL) WITH CHECK (deleted_at IS NULL);

CREATE POLICY "races: hide deleted events" ON public.event_races AS RESTRICTIVE
FOR ALL TO authenticated USING (EXISTS (SELECT 1 FROM public.events e WHERE e.id=event_id AND e.deleted_at IS NULL))
WITH CHECK (EXISTS (SELECT 1 FROM public.events e WHERE e.id=event_id AND e.deleted_at IS NULL));

CREATE POLICY "rsvps: hide deleted events" ON public.rsvps AS RESTRICTIVE
FOR ALL TO authenticated USING (EXISTS (SELECT 1 FROM public.event_races r JOIN public.events e ON e.id=r.event_id WHERE r.id=race_id AND e.deleted_at IS NULL))
WITH CHECK (EXISTS (SELECT 1 FROM public.event_races r JOIN public.events e ON e.id=r.event_id WHERE r.id=race_id AND e.deleted_at IS NULL));

CREATE FUNCTION public.soft_delete_event(p_event_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
 IF NOT public.is_approved() THEN RAISE EXCEPTION 'Access denied' USING ERRCODE='42501'; END IF;
 UPDATE public.events SET deleted_at=now(),deleted_by=auth.uid()
 WHERE id=p_event_id AND deleted_at IS NULL AND (created_by=auth.uid() OR public.is_admin());
 IF NOT FOUND THEN RAISE EXCEPTION 'Event not found or access denied'; END IF;
END; $$;

CREATE FUNCTION public.admin_trash() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path = '' AS $$
BEGIN
 IF NOT public.is_admin() THEN RAISE EXCEPTION 'Access denied' USING ERRCODE='42501'; END IF;
 RETURN (SELECT coalesce(jsonb_agg(to_jsonb(e) || jsonb_build_object(
 'race_count',(SELECT count(*) FROM public.event_races r WHERE r.event_id=e.id),
 'rsvp_count',(SELECT count(*) FROM public.rsvps v JOIN public.event_races r ON r.id=v.race_id WHERE r.event_id=e.id)
 ) ORDER BY e.deleted_at DESC),'[]'::jsonb) FROM public.events e WHERE e.deleted_at IS NOT NULL);
END; $$;

CREATE FUNCTION public.admin_restore_event(p_event_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
 IF NOT public.is_admin() THEN RAISE EXCEPTION 'Access denied' USING ERRCODE='42501'; END IF;
 UPDATE public.events SET deleted_at=NULL,deleted_by=NULL WHERE id=p_event_id AND deleted_at IS NOT NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Event not in trash'; END IF;
END; $$;

CREATE FUNCTION public.admin_purge_event(p_event_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
 IF NOT public.is_admin() THEN RAISE EXCEPTION 'Access denied' USING ERRCODE='42501'; END IF;
 DELETE FROM public.events WHERE id=p_event_id AND deleted_at IS NOT NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'Event not in trash'; END IF;
END; $$;

REVOKE ALL ON FUNCTION public.soft_delete_event(uuid),public.admin_trash(),public.admin_restore_event(uuid),public.admin_purge_event(uuid) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.soft_delete_event(uuid),public.admin_trash(),public.admin_restore_event(uuid),public.admin_purge_event(uuid) TO authenticated;

CREATE OR REPLACE FUNCTION public.interest_counts() RETURNS TABLE(ev uuid,rc uuid,n bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path = '' AS $$
WITH i AS (SELECT ra.event_id AS e,r.race_id AS c,r.user_id AS u
FROM public.rsvps r JOIN public.event_races ra ON ra.id=r.race_id JOIN public.events ev ON ev.id=ra.event_id
WHERE ev.deleted_at IS NULL AND auth.uid() IS NOT NULL AND NOT public.is_blocked()
AND r.status IN ('signed','keen','likely') AND (r.user_id=auth.uid() OR EXISTS(SELECT 1 FROM public.allowed_users a WHERE a.user_id=r.user_id AND a.approved AND NOT a.blocked)))
SELECT e,c,count(*) FROM i GROUP BY e,c UNION ALL SELECT e,NULL::uuid,count(DISTINCT u) FROM i GROUP BY e; $$;

-- Guard privileged import and merge against stale IDs pointing into trash.
ALTER FUNCTION public.admin_import_event(jsonb,jsonb,uuid) RENAME TO admin_import_event_internal;
REVOKE ALL ON FUNCTION public.admin_import_event_internal(jsonb,jsonb,uuid) FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.admin_import_event(p_event jsonb,p_races jsonb,p_event_id uuid DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
BEGIN
 IF NOT public.is_admin() THEN RAISE EXCEPTION 'Access denied' USING ERRCODE='42501'; END IF;
 IF p_event_id IS NOT NULL THEN
 PERFORM id FROM public.events WHERE id=p_event_id AND deleted_at IS NULL FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'Event not found or in trash'; END IF;
 END IF;
 RETURN public.admin_import_event_internal(p_event,p_races,p_event_id);
END; $$;

ALTER FUNCTION public.admin_merge_events(uuid,uuid,jsonb,text) RENAME TO admin_merge_events_internal;
REVOKE ALL ON FUNCTION public.admin_merge_events_internal(uuid,uuid,jsonb,text) FROM PUBLIC,anon,authenticated;
CREATE FUNCTION public.admin_merge_events(p_source_id uuid,p_target_id uuid,p_race_map jsonb DEFAULT '{}'::jsonb,p_conflict text DEFAULT 'target')
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = '' AS $$
DECLARE n integer;
BEGIN
 IF NOT public.is_admin() THEN RAISE EXCEPTION 'Access denied' USING ERRCODE='42501'; END IF;
 PERFORM id FROM public.events WHERE id IN (p_source_id,p_target_id) AND deleted_at IS NULL ORDER BY id FOR UPDATE;
 GET DIAGNOSTICS n=ROW_COUNT;
 IF n<>2 THEN RAISE EXCEPTION 'Event not found or in trash'; END IF;
 RETURN public.admin_merge_events_internal(p_source_id,p_target_id,p_race_map,p_conflict);
END; $$;
REVOKE ALL ON FUNCTION public.admin_import_event(jsonb,jsonb,uuid),public.admin_merge_events(uuid,uuid,jsonb,text) FROM PUBLIC,anon;
GRANT EXECUTE ON FUNCTION public.admin_import_event(jsonb,jsonb,uuid),public.admin_merge_events(uuid,uuid,jsonb,text) TO authenticated;

-- Direct DELETE remains available until both frontends use the new RPC.
COMMIT;
NOTIFY pgrst, 'reload schema';
