import { useCallback, useEffect, useState } from "react";
import { supabase } from "@/core/supabase";
import type { QueueItem } from "@/apps/debtverge/components/comms/comms-shared";
import type { ThreadLabel } from "@/apps/debtverge/lib/thread-label-hooks";

export type ViewRule =
  | { field: "status"; op: "is" | "is_not"; value: string }
  | { field: "channel"; op: "is" | "is_not"; value: "email" | "sms" | "whatsapp" | "internal_note" }
  | { field: "tag"; op: "has" | "has_not"; value: string }
  | { field: "assignee"; op: "me" | "unassigned" | "assigned" | "not_me"; value?: undefined }
  | { field: "hours_since_update"; op: "more_than" | "less_than"; value: string }
  | { field: "vulnerable" | "unread" | "closed"; op: "yes" | "no"; value?: undefined };

export interface SavedView {
  id: string; name: string; match: "all" | "any"; rules: ViewRule[]; pinned: boolean; sort_order: number;
  shared: boolean; mine: boolean; can_edit: boolean;
}

/** Does one thread meet one condition? Mirrors the field list the database accepts. */
function ruleMatches(r: ViewRule, q: QueueItem, label: ThreadLabel | undefined, agentId: string, now: number): boolean {
  switch (r.field) {
    case "status": { const s = label?.status ?? "none"; return r.op === "is" ? s === r.value : s !== r.value; }
    case "channel": return r.op === "is" ? q.channel === r.value : q.channel !== r.value;
    case "tag": { const has = !!label?.tags.includes(r.value); return r.op === "has" ? has : !has; }
    case "assignee":
      if (r.op === "me") return q.assignedAgentId === agentId;
      if (r.op === "not_me") return q.assignedAgentId !== agentId;
      return r.op === "assigned" ? !!q.assignedAgentId : !q.assignedAgentId;
    case "hours_since_update": {
      const t = q.lastMessage ? new Date(q.lastMessage.timestamp).getTime() : 0;
      const hours = t ? (now - t) / 3_600_000 : Number.POSITIVE_INFINITY;
      return r.op === "more_than" ? hours > Number(r.value) : hours < Number(r.value);
    }
    case "vulnerable": return (r.op === "yes") === q.hasVulnerability;
    case "unread": return (r.op === "yes") === (q.unreadCount > 0);
    case "closed": return (r.op === "yes") === q.isClosed;
  }
}

/** A view with no conditions matches every open thread; closed threads only show when a condition asks for them. */
export function viewMatches(v: SavedView, q: QueueItem, label: ThreadLabel | undefined, agentId: string, now: number): boolean {
  const mentionsClosed = v.rules.some((r) => r.field === "closed");
  if (!mentionsClosed && q.isClosed) return false;
  if (v.rules.length === 0) return true;
  const test = (r: ViewRule) => ruleMatches(r, q, label, agentId, now);
  return v.match === "all" ? v.rules.every(test) : v.rules.some(test);
}

export function useSavedViews() {
  const [views, setViews] = useState<SavedView[]>([]);
  const [error, setError] = useState<string | null>(null);
  const load = useCallback(async () => {
    const { data, error: e } = await supabase.rpc("dv_view_list");
    if (e) { setError(e.message); return; }
    setError(null); setViews((data ?? []) as SavedView[]);
  }, []);
  useEffect(() => { void load(); }, [load]);
  return { views, error, reload: load };
}

export async function saveView(v: { id?: string | null; name: string; match: "all" | "any"; rules: ViewRule[]; pinned: boolean; shared: boolean; sort: number }): Promise<string | null> {
  const { error } = await supabase.rpc("dv_view_save", { p_id: v.id ?? null, p_name: v.name, p_match: v.match, p_rules: v.rules, p_pinned: v.pinned, p_shared: v.shared, p_sort: v.sort });
  return error ? error.message : null;
}

export async function archiveView(id: string): Promise<string | null> {
  const { error } = await supabase.rpc("dv_view_archive", { p_id: id });
  return error ? error.message : null;
}
