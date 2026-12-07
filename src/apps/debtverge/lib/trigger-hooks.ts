import { useCallback, useEffect, useState } from "react";
import { supabase } from "@/core/supabase";

export type TriggerRule =
  | { field: "status" | "channel"; op: "is" | "is_not"; value: string }
  | { field: "tag"; op: "has" | "has_not"; value: string }
  | { field: "assignee"; op: "assigned" | "unassigned"; value?: undefined }
  | { field: "hours_since_update"; op: "more_than" | "less_than"; value: string }
  | { field: "last_direction"; op: "is"; value: "inbound" | "outbound" }
  | { field: "vulnerable" | "unread" | "closed" | "complaint"; op: "yes" | "no"; value?: undefined };

export type TriggerAction = { type: "set_status" | "add_tag" | "remove_tag" | "assign" | "route_group" | "add_note"; value: string };

export interface Trigger {
  id: string; name: string; description: string | null; event: "inbound_message" | "timed"; match: "all" | "any";
  rules: TriggerRule[]; actions: TriggerAction[]; is_active: boolean; times_used: number; last_run_at: string | null;
}
export interface TriggerLogEntry { ran_at: string; case_number: string; applied: { type: string; value?: string }[] }

export function useTriggers() {
  const [triggers, setTriggers] = useState<Trigger[]>([]);
  const [canEdit, setCanEdit] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const load = useCallback(async () => {
    const { data, error: e } = await supabase.rpc("dv_trigger_list");
    if (e) { setError(e.message); return; }
    const d = data as { can_edit: boolean; triggers: Trigger[] };
    setError(null); setCanEdit(!!d.can_edit); setTriggers(d.triggers ?? []);
  }, []);
  useEffect(() => { void load(); }, [load]);
  return { triggers, canEdit, error, reload: load };
}

export async function saveTrigger(t: { id?: string | null; name: string; description: string; event: "inbound_message" | "timed"; match: "all" | "any"; rules: TriggerRule[]; actions: TriggerAction[]; active: boolean }): Promise<string | null> {
  const { error } = await supabase.rpc("dv_trigger_save", { p_id: t.id ?? null, p_name: t.name, p_description: t.description || null, p_event: t.event, p_match: t.match, p_rules: t.rules, p_actions: t.actions, p_active: t.active });
  return error ? error.message : null;
}

export async function runTriggersNow(): Promise<{ error: string | null; acted: number }> {
  const { data, error } = await supabase.rpc("dv_triggers_run_now");
  return { error: error ? error.message : null, acted: Number(data ?? 0) };
}

export async function loadTriggerLog(id: string): Promise<TriggerLogEntry[]> {
  const { data } = await supabase.rpc("dv_trigger_log", { p_id: id });
  return (data ?? []) as TriggerLogEntry[];
}
