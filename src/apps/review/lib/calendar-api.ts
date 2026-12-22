import { useCallback, useEffect, useState } from "react";
import { supabase } from "@/core/supabase";
import { fromLondon, ymdOf, minutesOf, isoDow } from "./london";

export interface Block { weekday: number; start: string; end: string }
export interface TimeOff { id: string; starts_on: string; ends_on: string; reason: string | null }
export interface Member { id: string; name: string; hours: Block[]; time_off: TimeOff[] }
export interface TeamHours { me: string; manager: boolean; members: Member[] }
export interface CalEvent {
  id: string; case_id: string | null; case_number: string | null; client: string | null; kind: string; starts_at: string; duration_minutes: number; assigned_to: string;
  adviser: string | null; purpose: string | null; status: "scheduled" | "completed" | "no_answer"; review_id: string | null; attempts: number; busy: boolean;
  outcome: string | null; outcome_note: string | null; client_response: "confirmed" | "rearrange" | null; client_note: string | null; reminder_queued_at: string | null;
}
export interface Overdue { id: string; case_id: string; case_number: string; client: string; due_on: string; days_overdue: number; status: string; increase_proposed: boolean; adviser: string | null; adviser_id: string | null; call_at: string | null }
export interface ReviewInfo { id: string; status: string; increase_proposed: boolean; proposed_payment: number | null; current_payment: number | null }
export interface ToBook { id: string; case_id: string; case_number: string; client: string; due_on: string; status: string; increase_proposed: boolean; adviser: string | null; adviser_id: string | null }

export const KINDS: [string, string][] = [["annual_review_call", "Annual review call"], ["payment_change_call", "Payment change call"], ["welfare_call", "Welfare check call"], ["general_call", "Call"], ["visit", "Visit"], ["other", "Other"]];
export const kindLabel = (k: string) => KINDS.find(([x]) => x === k)?.[1] ?? k;

/** Raised when the only thing in the way is working hours or a clash, so the person can choose to carry on. */
export class NeedsConfirm extends Error {}

async function rpc<T>(fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.rpc(fn, args);
  if (error) {
    if (/^(CLASH|OUTSIDE_HOURS):/.test(error.message)) throw new NeedsConfirm(error.message.replace(/^[A-Z_]+:\s*/, ""));
    throw new Error(error.message);
  }
  return data as T;
}

export const bookAppointment = (a: { caseId: string; kind: string; start: Date; minutes: number; adviser: string; purpose: string; review: string | null; force: boolean }) =>
  rpc<string>("dv_appt_create", { p_case: a.caseId, p_kind: a.kind, p_starts: a.start.toISOString(), p_minutes: a.minutes, p_assigned: a.adviser, p_purpose: a.purpose, p_review: a.review, p_force: a.force });
export const moveAppointment = (id: string, start: Date, adviser: string | null, force: boolean) =>
  rpc<void>("dv_appt_move", { p_id: id, p_start: start.toISOString(), p_assignee: adviser, p_force: force });
export const closeAppointment = (id: string, action: "complete" | "cancel" | "no_answer", note: string) => rpc<void>("dv_appt_update", { p_id: id, p_action: action, p_note: note || null, p_new_start: null });
export const noAnswer = (id: string, note: string) => rpc<{ attempts: number; closed: boolean }>("dv_appt_no_answer", { p_id: id, p_note: note || null });
export const recordOutcome = (id: string, outcome: string, note: string, minutes: number | null, followUpDays: number | null) =>
  rpc<{ review: "completed" | "open" | "none"; follow_up: boolean }>("dv_appt_outcome", { p_id: id, p_outcome: outcome, p_note: note, p_minutes: minutes, p_follow_up_days: followUpDays });
export async function reviewForEvent(caseId: string, reviewId: string): Promise<ReviewInfo | null> {
  const rows = await rpc<ReviewInfo[]>("dv_reviews_for_case", { p_case: caseId });
  return rows.find((r) => r.id === reviewId) ?? null;
}
export const saveHours = (user: string, blocks: Block[]) => rpc<void>("dv_hours_save", { p_user: user, p_blocks: blocks });
export const addTimeOff = (user: string, from: string, to: string, reason: string) => rpc<number>("dv_time_off_add", { p_user: user, p_from: from, p_to: to, p_reason: reason });
export const removeTimeOff = (id: string) => rpc<void>("dv_time_off_remove", { p_id: id });
export const openReviewForCase = async (caseId: string): Promise<{ id: string; due_on: string } | null> => {
  const rows = await rpc<{ id: string; status: string; due_on: string }[]>("dv_reviews_for_case", { p_case: caseId });
  const r = rows.find((x) => x.status === "due" || x.status === "call_needed");
  return r ? { id: r.id, due_on: r.due_on } : null;
};
export async function searchCases(q: string): Promise<{ id: string; case_number: string; debtor_name: string }[]> {
  const clean = q.replace(/[^A-Za-z0-9 '\-]/g, "").trim();
  if (clean.length < 2) return [];
  const { data } = await supabase.from("debt_cases").select("id,case_number,debtor_name").is("deleted_at", null).or(`debtor_name.ilike.%${clean}%,case_number.ilike.%${clean}%`).limit(8);
  return (data ?? []) as { id: string; case_number: string; debtor_name: string }[];
}

/** Is this adviser free to take a booking at this UK day and minute? No hours saved means no limits. */
export function isWorking(m: Member | undefined, ymd: string, minute: number, len = 30): boolean {
  if (!m) return true;
  if (m.time_off.some((t) => ymd >= t.starts_on && ymd <= t.ends_on)) return false;
  if (m.hours.length === 0) return true;
  const wd = isoDow(ymd);
  return m.hours.some((h) => h.weekday === wd && toMinutes(h.start) <= minute && toMinutes(h.end) >= minute + len);
}
const toMinutes = (s: string) => { const [h, mm] = s.split(":").map(Number); return h * 60 + mm; };
export const startOf = (e: CalEvent) => new Date(e.starts_at);
export const dayOf = (e: CalEvent) => ymdOf(startOf(e));
export const startMinute = (e: CalEvent) => minutesOf(startOf(e));

export function useCalendar(from: string, toExclusive: string) {
  const [events, setEvents] = useState<CalEvent[]>([]);
  const [error, setError] = useState<string | null>(null);
  const load = useCallback(async () => {
    try { setEvents(await rpc<CalEvent[]>("dv_calendar", { p_from: fromLondon(from, 0).toISOString(), p_to: fromLondon(toExclusive, 0).toISOString() })); setError(null); }
    catch (e) { setError(e instanceof Error ? e.message : "Could not load the calendar"); }
  }, [from, toExclusive]);
  useEffect(() => { void load(); const t = window.setInterval(() => { if (!document.hidden) void load(); }, 45000); const f = () => { if (!document.hidden) void load(); }; document.addEventListener("visibilitychange", f); return () => { window.clearInterval(t); document.removeEventListener("visibilitychange", f); }; }, [load]);
  return { events, error, reload: load };
}
export function useTeam() {
  const [team, setTeam] = useState<TeamHours | null>(null);
  const [error, setError] = useState<string | null>(null);
  const load = useCallback(async () => { try { setTeam(await rpc<TeamHours>("dv_team_hours", {})); } catch (e) { setError(e instanceof Error ? e.message : "Could not load the team"); } }, []);
  useEffect(() => { void load(); }, [load]);
  return { team, error, reload: load };
}
export function useToBook() {
  const [rows, setRows] = useState<ToBook[]>([]);
  const load = useCallback(async () => { try { setRows(await rpc<ToBook[]>("dv_reviews_to_book", {})); } catch { setRows([]); } }, []);
  useEffect(() => { void load(); }, [load]);
  return { rows, reload: load };
}

/** Why this adviser cannot take that slot, or null when they are free. `ignore` is an appointment being moved. */
export function whyBusy(m: Member, events: CalEvent[], ymd: string, minute: number, len: number, ignore?: string): string | null {
  if (m.time_off.some((t) => ymd >= t.starts_on && ymd <= t.ends_on)) return "away";
  if (!isWorking(m, ymd, minute, len)) return "not working";
  const s = fromLondon(ymd, minute).getTime(), e = s + len * 60000;
  if (events.some((x) => x.id !== ignore && x.assigned_to === m.id && x.status === "scheduled" && +startOf(x) < e && +startOf(x) + x.duration_minutes * 60000 > s)) return "busy then";
  return null;
}

export function useOverdue() {
  const [rows, setRows] = useState<Overdue[]>([]);
  const load = useCallback(async () => { try { setRows(await rpc<Overdue[]>("dv_reviews_overdue", {})); } catch { setRows([]); } }, []);
  useEffect(() => { void load(); }, [load]);
  return { rows, reload: load };
}
