import { useCallback, useEffect, useState } from "react";
import { supabase } from "@/core/supabase";

export type Priority = "low" | "normal" | "high" | "urgent";
export type Tone = "slate" | "blue" | "amber" | "rose" | "emerald" | "violet";
export type StatusCategory = "open" | "waiting" | "solved";

export interface DeskStatus { key: string; label: string; tone: Tone; category: StatusCategory; is_active: boolean }
export interface TicketRow {
  id: string; number: number; subject: string; status_key: string; priority: Priority; channel: string; tags: string[];
  assignee_id: string | null; assignee: string | null; group_id: string | null; group: string | null;
  contact: { id: string; name: string; email: string | null }; preview: string | null; last_message_at: string; created_at: string;
}
export interface TicketList { total: number; rows: TicketRow[]; statuses: DeskStatus[] }
export interface DeskOverview {
  statuses: DeskStatus[]; mine: number; unassigned: number; open: number; waiting: number; solved: number;
  can_edit: boolean; can_manage: boolean; me: string;
}
export interface DeskMessage { id: string; kind: "customer" | "agent" | "note" | "system"; author_name: string; body: string; delivery: string; created_at: string }
export interface TicketDetail {
  ticket: {
    id: string; number: number; subject: string; status_key: string; priority: Priority; channel: string; tags: string[];
    assignee_id: string | null; assignee: string | null; group_id: string | null; first_response_at: string | null; solved_at: string | null; created_at: string; updated_at: string;
  };
  contact: { id: string; name: string; email: string | null; phone: string | null; company: string | null; other_tickets: number };
  messages: DeskMessage[]; statuses: DeskStatus[]; can_edit: boolean;
}
export interface DeskContact { id: string; name: string; email: string | null; phone: string | null; company: string | null; tickets: number }
export interface DeskGroup { id: string; name: string; is_active: boolean; members: { user_id: string; name: string | null }[] }
export interface DeskPerson { user_id: string; name: string | null }
export interface DeskView { id: string; name: string; filter: TicketFilter; shared: boolean; can_edit: boolean }
export interface DeskForm { id: string; name: string; public_key: string; group_id: string | null; priority: Priority; success_message: string; is_active: boolean }

export interface TicketFilter {
  scope?: "all" | "mine" | "unassigned"; category?: StatusCategory | ""; status?: string; priority?: Priority | ""; group_id?: string; assignee_id?: string;
  tag?: string; contact_id?: string; q?: string;
}

const msg = (e: { message: string } | null) => (e ? e.message : null);

export function useDeskOverview() {
  const [data, setData] = useState<DeskOverview | null>(null);
  const [error, setError] = useState<string | null>(null);
  const load = useCallback(async () => {
    const { data: d, error: e } = await supabase.rpc("desk_overview");
    if (e) setError(e.message); else { setError(null); setData(d as DeskOverview); }
  }, []);
  useEffect(() => { void load(); }, [load]);
  return { data, error, reload: load };
}

export function useTickets(filter: TicketFilter, page: number, pageSize = 30) {
  const [data, setData] = useState<TicketList | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const key = JSON.stringify(filter);
  const load = useCallback(async () => {
    setLoading(true);
    const { data: d, error: e } = await supabase.rpc("desk_ticket_list", { p_filter: JSON.parse(key), p_limit: pageSize, p_offset: page * pageSize });
    if (e) { setError(e.message); setData(null); } else { setError(null); setData(d as TicketList); }
    setLoading(false);
  }, [key, page, pageSize]);
  useEffect(() => { void load(); }, [load]);
  return { data, loading, error, reload: load };
}

export function useTicket(id: string | null) {
  const [data, setData] = useState<TicketDetail | null>(null);
  const [error, setError] = useState<string | null>(null);
  const load = useCallback(async () => {
    if (!id) { setData(null); return; }
    const { data: d, error: e } = await supabase.rpc("desk_ticket_get", { p_ticket: id });
    if (e) { setError(e.message); setData(null); } else { setError(null); setData(d as TicketDetail); }
  }, [id]);
  useEffect(() => { setData(null); void load(); }, [load]);
  return { data, error, reload: load };
}

export function useContacts(q: string) {
  const [rows, setRows] = useState<DeskContact[]>([]);
  const [error, setError] = useState<string | null>(null);
  const load = useCallback(async () => {
    const { data, error: e } = await supabase.rpc("desk_contact_list", { p_q: q || null, p_limit: 100 });
    if (e) setError(e.message); else { setError(null); setRows((data ?? []) as DeskContact[]); }
  }, [q]);
  useEffect(() => { void load(); }, [load]);
  return { rows, error, reload: load };
}

export function useGroups() {
  const [groups, setGroups] = useState<DeskGroup[]>([]);
  const [people, setPeople] = useState<DeskPerson[]>([]);
  const [error, setError] = useState<string | null>(null);
  const load = useCallback(async () => {
    const { data, error: e } = await supabase.rpc("desk_groups_list");
    if (e) { setError(e.message); return; }
    const d = data as { groups: DeskGroup[]; people: DeskPerson[] };
    setError(null); setGroups(d.groups ?? []); setPeople(d.people ?? []);
  }, []);
  useEffect(() => { void load(); }, [load]);
  return { groups, people, error, reload: load };
}

export function useViews() {
  const [views, setViews] = useState<DeskView[]>([]);
  const load = useCallback(async () => {
    const { data } = await supabase.rpc("desk_views_list");
    setViews((data ?? []) as DeskView[]);
  }, []);
  useEffect(() => { void load(); }, [load]);
  return { views, reload: load };
}

export function useForms() {
  const [forms, setForms] = useState<DeskForm[]>([]);
  const [error, setError] = useState<string | null>(null);
  const load = useCallback(async () => {
    const { data, error: e } = await supabase.rpc("desk_forms_list");
    if (e) setError(e.message); else { setError(null); setForms((data ?? []) as DeskForm[]); }
  }, []);
  useEffect(() => { void load(); }, [load]);
  return { forms, error, reload: load };
}

export async function createTicket(t: {
  subject: string; body: string; name: string; email: string; phone: string; priority: Priority; group: string | null; assignee: string | null; channel: string;
}): Promise<{ id?: string; number?: number; error?: string }> {
  const { data, error } = await supabase.rpc("desk_ticket_create", {
    p_subject: t.subject, p_body: t.body, p_name: t.name, p_email: t.email || null, p_phone: t.phone || null,
    p_priority: t.priority, p_group: t.group, p_assignee: t.assignee, p_channel: t.channel,
  });
  if (error) return { error: error.message };
  return data as { id: string; number: number };
}

export async function replyToTicket(id: string, body: string, kind: "reply" | "note", status: string | null): Promise<string | null> {
  const { error } = await supabase.rpc("desk_ticket_reply", { p_ticket: id, p_body: body, p_kind: kind, p_status: status });
  return msg(error);
}

export async function updateTicket(id: string, patch: Record<string, unknown>): Promise<string | null> {
  const { error } = await supabase.rpc("desk_ticket_update", { p_ticket: id, p_patch: patch });
  return msg(error);
}

export async function saveContact(c: { id?: string | null; name: string; email: string; phone: string; company: string; notes: string }): Promise<string | null> {
  const { error } = await supabase.rpc("desk_contact_save", { p_id: c.id ?? null, p_name: c.name, p_email: c.email, p_phone: c.phone, p_company: c.company, p_notes: c.notes });
  return msg(error);
}

export async function saveGroup(g: { id?: string | null; name: string; members: string[]; active: boolean }): Promise<string | null> {
  const { error } = await supabase.rpc("desk_group_save", { p_id: g.id ?? null, p_name: g.name, p_members: g.members, p_active: g.active });
  return msg(error);
}

export async function saveStatuses(list: DeskStatus[]): Promise<string | null> {
  const { error } = await supabase.rpc("desk_statuses_save", { p_list: list });
  return msg(error);
}

export async function saveView(v: { id?: string | null; name: string; filter: TicketFilter; shared: boolean; active?: boolean }): Promise<string | null> {
  const { error } = await supabase.rpc("desk_view_save", { p_id: v.id ?? null, p_name: v.name, p_filter: v.filter, p_shared: v.shared, p_active: v.active ?? true });
  return msg(error);
}

export async function saveForm(f: { id?: string | null; name: string; group: string | null; priority: Priority; success: string; active: boolean }): Promise<string | null> {
  const { error } = await supabase.rpc("desk_form_save", { p_id: f.id ?? null, p_name: f.name, p_group: f.group, p_priority: f.priority, p_success: f.success, p_active: f.active });
  return msg(error);
}

export const TONE_CLASS: Record<Tone, string> = {
  slate: "bg-slate-100 text-slate-700 dark:bg-slate-700 dark:text-slate-200",
  blue: "bg-blue-100 text-blue-700 dark:bg-blue-900/40 dark:text-blue-200",
  amber: "bg-amber-100 text-amber-800 dark:bg-amber-900/40 dark:text-amber-200",
  rose: "bg-rose-100 text-rose-700 dark:bg-rose-900/40 dark:text-rose-200",
  emerald: "bg-emerald-100 text-emerald-700 dark:bg-emerald-900/40 dark:text-emerald-200",
  violet: "bg-violet-100 text-violet-700 dark:bg-violet-900/40 dark:text-violet-200",
};

export const PRIORITY_LABEL: Record<Priority, string> = { low: "Low", normal: "Normal", high: "High", urgent: "Urgent" };
export const PRIORITY_CLASS: Record<Priority, string> = {
  low: "text-slate-500", normal: "text-slate-600 dark:text-slate-300", high: "text-amber-600", urgent: "text-rose-600 font-semibold",
};
export const CHANNEL_LABEL: Record<string, string> = { manual: "Created by staff", phone: "Phone", email: "Email", web_form: "Web form", chat: "Chat" };

export interface DeskReply { id: string; title: string; body: string }

/** The firm's saved replies (shared with the other apps through the database, not through code). */
export function useSavedReplies() {
  const [replies, setReplies] = useState<DeskReply[]>([]);
  useEffect(() => {
    void supabase.rpc("dv_reply_list", { p_channel: null }).then(({ data }) => setReplies((data ?? []) as DeskReply[]));
  }, []);
  return { replies };
}
