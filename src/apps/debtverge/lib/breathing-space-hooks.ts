import { useCallback, useEffect, useState } from "react";
import { supabase } from "@/core/supabase";

export interface BreathingSpace {
  id: string; kind: "standard" | "mental_health_crisis"; registered_on: string; starts_on: string; ends_on: string | null; reference: string | null;
  status: "active" | "ended"; ended_on: string | null; end_reason: string | null; end_note: string | null; note: string | null; days_left: number | null;
}
export const BS_KIND_LABEL: Record<BreathingSpace["kind"], string> = { standard: "Breathing space", mental_health_crisis: "Mental health crisis breathing space" };
export const BS_END_REASONS: [string, string][] = [
  ["entered_solution", "Client entered a debt solution"], ["completed", "Completed"], ["expired", "Ran its full length"], ["cancelled_by_adviser", "Cancelled by the adviser"],
  ["cancelled_by_creditor", "Cancelled after a creditor's request"], ["client_breach", "Client did not meet the conditions"], ["treatment_ended", "Crisis treatment ended"], ["other", "Other (add a note)"],
];

export function useBreathingSpace(caseId: string | null) {
  const [rows, setRows] = useState<BreathingSpace[]>([]);
  const reload = useCallback(async () => {
    if (!caseId) { setRows([]); return; }
    const { data } = await supabase.rpc("dv_breathing_space_for_case", { p_case: caseId });
    setRows((data ?? []) as BreathingSpace[]);
  }, [caseId]);
  useEffect(() => { reload(); }, [reload]);
  return { active: rows.find((r) => r.status === "active") ?? null, history: rows.filter((r) => r.status === "ended"), reload };
}

const run = async (fn: string, args: Record<string, unknown>) => { const { error } = await supabase.rpc(fn, args); if (error) throw new Error(error.message); };
export const startBreathingSpace = (p: { caseId: string; kind: string; registeredOn: string; reference?: string; note?: string }) =>
  run("dv_breathing_space_start", { p_case: p.caseId, p_kind: p.kind, p_registered_on: p.registeredOn, p_reference: p.reference ?? null, p_note: p.note ?? null });
export const setBreathingSpaceEnd = (id: string, endsOn: string) => run("dv_breathing_space_set_end", { p_id: id, p_ends_on: endsOn });
export const endBreathingSpace = (id: string, reason: string, note?: string) => run("dv_breathing_space_end", { p_id: id, p_reason: reason, p_note: note ?? null, p_ended_on: null });
