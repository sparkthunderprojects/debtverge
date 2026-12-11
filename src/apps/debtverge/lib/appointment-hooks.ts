import { useCallback, useEffect, useState } from "react";
import { supabase } from "@/core/supabase";

export const APPT_KINDS: [string, string][] = [
  ["annual_review_call", "Annual review call"], ["payment_change_call", "Payment change call"], ["welfare_call", "Welfare check call"],
  ["general_call", "Call"], ["visit", "Visit"], ["other", "Other"],
];
export const apptKindLabel = (k: string) => APPT_KINDS.find(([x]) => x === k)?.[1] ?? k;

export interface Appointment { id: string; kind: string; starts_at: string; duration_minutes: number; assigned_to: string; adviser: string | null; purpose: string; status: "scheduled" | "completed" | "cancelled" | "no_answer"; outcome_note: string | null; attempts: number; review_id: string | null }
export interface DashAppt { id: string; case_id: string; case_number: string; client: string; kind: string; starts_at: string; duration_minutes: number; adviser: string | null; purpose: string; attempts: number; review_id: string | null; is_overdue: boolean }
export interface MissedAppt { id: string; case_id: string; case_number: string; client: string; kind: string; starts_at: string; adviser: string | null; purpose: string }
export interface Review {
  id: string; case_id: string; due_on: string; status: "due" | "call_needed" | "call_booked" | "ready_to_complete" | "completed" | "cancelled";
  statements_received_on: string | null; current_payment: number | null; proposed_payment: number | null; findings: string | null; increase_proposed: boolean;
  call_appointment_id: string | null; client_agreed: boolean | null; outcome_note: string | null; completed_at: string | null;
}
export interface OpenReview { id: string; case_id: string; case_number: string; client: string; due_on: string; status: Review["status"]; increase_proposed: boolean; adviser: string | null }
export interface PlanChange { id: string; changed_at: string; who: string | null; reason: string; note: string | null; old_amount: number | null; new_amount: number; old_frequency: string | null; new_frequency: string; old_day: string | null; new_day: string | null; review_id: string | null }

export const REVIEW_STATUS: Record<Review["status"], string> = {
  due: "Review due", call_needed: "Call the client", call_booked: "Call booked", ready_to_complete: "Ready to complete", completed: "Completed", cancelled: "Cancelled",
};
export const PLAN_REASONS: [string, string][] = [
  ["annual_review", "Annual review"], ["client_request", "Client asked for it"], ["affordability_change", "Change in the client's finances"], ["arrears_recovery", "Catching up arrears"], ["other", "Other"],
];

const CHANGED = "dv-diary-changed";
export const announceDiaryChanged = () => window.dispatchEvent(new Event(CHANGED));

async function rpc<T>(fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.rpc(fn, args);
  if (error) throw new Error(error.message);
  return data as T;
}
function useRpcList<T>(fn: string, args: Record<string, unknown> | null) {
  const [rows, setRows] = useState<T[]>([]);
  const [loading, setLoading] = useState(true);
  const key = JSON.stringify(args);
  const reload = useCallback(async () => {
    if (!args) { setRows([]); setLoading(false); return; }
    try { setRows(((await rpc<T[]>(fn, args)) ?? []) as T[]); } catch { setRows([]); }
    setLoading(false);
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, [fn, key]);
  useEffect(() => { reload(); window.addEventListener(CHANGED, reload); return () => window.removeEventListener(CHANGED, reload); }, [reload]);
  return { rows, loading, reload };
}

export const useCaseAppointments = (caseId: string | null) => useRpcList<Appointment>("dv_appts_for_case", caseId ? { p_case: caseId } : null);
export const useCaseReviews = (caseId: string | null) => useRpcList<Review>("dv_reviews_for_case", caseId ? { p_case: caseId } : null);
export const usePlanHistory = (caseId: string | null) => useRpcList<PlanChange>("dv_payment_plan_history", caseId ? { p_case: caseId } : null);
export function useDashAppts(from: string, to: string, everyone: boolean) { return useRpcList<DashAppt>("dv_appts_mine", { p_from: from, p_to: to, p_everyone: everyone }); }
export const useMissedAppts = (everyone: boolean) => useRpcList<MissedAppt>("dv_appts_missed", { p_everyone: everyone });
export const useOpenReviews = (everyone: boolean) => useRpcList<OpenReview>("dv_reviews_open", { p_everyone: everyone });

const done = async <T,>(p: Promise<T>) => { const r = await p; announceDiaryChanged(); return r; };
export const createAppointment = (a: { caseId: string; kind: string; startsAt: string; minutes: number; assignedTo: string | null; purpose: string; reviewId?: string | null; force?: boolean }) =>
  done(rpc<string>("dv_appt_create", { p_case: a.caseId, p_kind: a.kind, p_starts: a.startsAt, p_minutes: a.minutes, p_assigned: a.assignedTo, p_purpose: a.purpose, p_review: a.reviewId ?? null, p_force: a.force ?? false }));
export const updateAppointment = (id: string, action: "complete" | "cancel" | "no_answer" | "reschedule", note?: string, newStart?: string) =>
  done(rpc<void>("dv_appt_update", { p_id: id, p_action: action, p_note: note ?? null, p_new_start: newStart ?? null }));
export const startReview = (caseId: string, due?: string) => done(rpc<string>("dv_review_start", { p_case: caseId, p_due: due ?? null }));
export const recordReview = (id: string, statements: string | null, proposed: number, findings: string) => done(rpc<string>("dv_review_record", { p_id: id, p_statements: statements, p_proposed: proposed, p_findings: findings }));
export const completeReview = (id: string, agreed: boolean | null, note: string) => done(rpc<void>("dv_review_complete", { p_id: id, p_client_agreed: agreed, p_note: note }));
export const changePaymentPlan = (p: { caseId: string; amount: number; frequency: string; day: string; nextDue: string; reason: string; note: string; reviewId?: string | null }) =>
  done(rpc<string>("dv_payment_plan_change", { p_case: p.caseId, p_amount: p.amount, p_frequency: p.frequency, p_day: p.day, p_next_due: p.nextDue, p_reason: p.reason, p_note: p.note || null, p_review: p.reviewId ?? null }));
