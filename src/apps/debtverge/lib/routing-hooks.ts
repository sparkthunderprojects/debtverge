import { useCallback, useEffect, useState } from "react";
import { supabase } from "@/core/supabase";

export interface RoutingMember { user_id: string; name: string | null; priority: number; available: boolean }
export interface RoutingGroup { id: string; name: string; method: "auto" | "manual"; is_active: boolean; is_member: boolean; queued: number; members: RoutingMember[] }
export interface MyAvailability { accepting: boolean; max_open: number; hours_start: string | null; hours_end: string | null; work_days: number[]; can_take_now: boolean }
export interface QueuedCase { case_id: string; case_number: string; group_id: string; group: string; queued_at: string }
export interface OrgMember { user_id: string; email: string | null; full_name: string | null; role_name: string | null }

export function useRouting() {
  const [groups, setGroups] = useState<RoutingGroup[]>([]);
  const [me, setMe] = useState<MyAvailability | null>(null);
  const [canManage, setCanManage] = useState(false);
  const [queue, setQueue] = useState<QueuedCase[]>([]);
  const [error, setError] = useState<string | null>(null);
  const load = useCallback(async () => {
    const [o, q] = await Promise.all([supabase.rpc("dv_routing_overview"), supabase.rpc("dv_route_queue")]);
    if (o.error || q.error) { setError((o.error ?? q.error)!.message); return; }
    setError(null);
    const d = o.data as { can_manage: boolean; me: MyAvailability; groups: RoutingGroup[] };
    setGroups(d.groups ?? []); setMe(d.me); setCanManage(!!d.can_manage); setQueue((q.data ?? []) as QueuedCase[]);
  }, []);
  useEffect(() => { void load(); }, [load]);
  return { groups, me, canManage, queue, error, reload: load };
}

export async function loadOrgMembers(): Promise<OrgMember[]> {
  const { data } = await supabase.rpc("list_org_members");
  return ((data ?? []) as OrgMember[]);
}

export async function saveGroup(g: { id?: string | null; name: string; method: "auto" | "manual"; members: { user_id: string; priority: number }[]; active: boolean }): Promise<string | null> {
  const { error } = await supabase.rpc("dv_routing_group_save", { p_id: g.id ?? null, p_name: g.name, p_method: g.method, p_members: g.members, p_active: g.active });
  return error ? error.message : null;
}

export async function setAvailability(a: { accepting: boolean; max: number; start: string | null; end: string | null; days: number[] }): Promise<string | null> {
  const { error } = await supabase.rpc("dv_availability_set", { p_user: null, p_accepting: a.accepting, p_max: a.max, p_start: a.start, p_end: a.end, p_days: a.days });
  return error ? error.message : null;
}

export async function routeCase(caseId: string, groupId: string): Promise<{ error: string | null; queued: boolean }> {
  const { data, error } = await supabase.rpc("dv_route_case", { p_case: caseId, p_group: groupId });
  return { error: error ? error.message : null, queued: !!(data as { queued?: boolean } | null)?.queued };
}

export async function claimCase(caseId: string): Promise<string | null> {
  const { error } = await supabase.rpc("dv_route_claim", { p_case: caseId });
  return error ? error.message : null;
}
