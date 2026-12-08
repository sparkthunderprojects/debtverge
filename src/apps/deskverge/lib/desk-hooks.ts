import { useCallback, useEffect, useState } from "react";
import { supabase } from "@/core/supabase";

export type Priority = "low" | "normal" | "high" | "urgent";
export type Tone = "slate" | "blue" | "amber" | "rose" | "emerald" | "violet";
export type StatusCategory = "open" | "waiting" | "solved";

export interface DeskStatus { key: string; label: string; tone: Tone; category: StatusCategory; is_active: boolean }
export type ComplaintLevel = "unhappy" | "complaint" | "formal";
export const COMPLAINT_LABEL: Record<ComplaintLevel, string> = { unhappy: "Unhappy customer", complaint: "Complaint", formal: "Formal complaint" };
export interface TicketRow {
  id: string; number: number; subject: string; status_key: string; priority: Priority; channel: string; tags: string[];
  assignee_id: string | null; assignee: string | null; group_id: string | null; group: string | null;
  contact: { id: string; name: string; email: string | null }; complaint?: ComplaintLevel | null; preview: string | null; last_message_at: string; created_at: string;
}
export interface TicketList { total: number; rows: TicketRow[]; statuses: DeskStatus[] }
export interface DeskOverview {
  statuses: DeskStatus[]; mine: number; unassigned: number; open: number; waiting: number; solved: number; complaints?: number;
  can_edit: boolean; can_manage: boolean; me: string;
}
export interface DeskMessage { id: string; kind: "customer" | "agent" | "note" | "system"; author_name: string; body: string; delivery: string; created_at: string }
export interface TicketDetail {
  ticket: {
    id: string; number: number; subject: string; status_key: string; priority: Priority; channel: string; tags: string[];
    assignee_id: string | null; assignee: string | null; group_id: string | null; first_response_at: string | null; solved_at: string | null; created_at: string; updated_at: string;
    custom: Record<string, string | number | boolean>; snooze_until: string | null; following: boolean; followers: number; token: string; csat_score: number | null; csat_comment: string | null;
    complaint?: { level: ComplaintLevel; score: number; reasons: string[]; at: string | null } | null;
  };
  contact: { id: string; name: string; email: string | null; phone: string | null; company: string | null; other_tickets: number };
  related: { id: string; number: number; subject: string; status_key: string; created_at: string }[];
  suggested: { id: string; title: string; slug: string }[];
  fields: DeskField[]; portal_key: string | null;
  messages: DeskMessage[]; statuses: DeskStatus[]; can_edit: boolean;
}
export interface DeskContact { id: string; name: string; email: string | null; phone: string | null; company: string | null; notes: string | null; tickets: number }
export interface DeskGroup { id: string; name: string; is_active: boolean; members: { user_id: string; name: string | null }[] }
export interface DeskPerson { user_id: string; name: string | null }
export interface DeskView { id: string; name: string; filter: TicketFilter; shared: boolean; can_edit: boolean }
export interface DeskForm { id: string; name: string; public_key: string; group_id: string | null; priority: Priority; success_message: string; is_active: boolean }

export interface TicketFilter {
  scope?: "all" | "mine" | "unassigned"; category?: StatusCategory | ""; status?: string; priority?: Priority | ""; group_id?: string; assignee_id?: string;
  tag?: string; contact_id?: string; q?: string; complaint?: boolean;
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
  useEffect(() => {
    const t = setInterval(() => { if (document.visibilityState === "visible") void load(); }, 30000);
    return () => clearInterval(t);
  }, [load]);
  return { data, error, reload: load };
}

export function useTickets(filter: TicketFilter, page: number, pageSize = 30) {
  const [data, setData] = useState<TicketList | null>(null);
  const [loading, setLoading] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const key = JSON.stringify(filter);
  const load = useCallback(async (quiet = false) => {
    if (!quiet) setLoading(true);
    const { data: d, error: e } = await supabase.rpc("desk_ticket_list", { p_filter: JSON.parse(key), p_limit: pageSize, p_offset: page * pageSize });
    if (e) { if (!quiet) { setError(e.message); setData(null); } } else { setError(null); setData(d as TicketList); }
    if (!quiet) setLoading(false);
  }, [key, page, pageSize]);
  useEffect(() => { void load(); }, [load]);
  useEffect(() => {
    const t = setInterval(() => { if (document.visibilityState === "visible") void load(true); }, 15000);
    return () => clearInterval(t);
  }, [load]);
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
  // new customer messages and chat lines appear without reloading
  useEffect(() => {
    if (!id) return;
    const t = setInterval(async () => {
      if (document.visibilityState !== "visible") return;
      const { data: d, error: e } = await supabase.rpc("desk_ticket_get", { p_ticket: id });
      if (e) return;
      const nd = d as TicketDetail;
      setData((cur) => (cur && cur.ticket.updated_at === nd.ticket.updated_at && cur.messages.length === nd.messages.length ? cur : nd));
    }, 8000);
    return () => clearInterval(t);
  }, [id]);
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

export async function setComplaint(id: string, on: boolean): Promise<string | null> {
  const { error } = await supabase.rpc("desk_complaint_set", { p_ticket: id, p_on: on });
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

export interface DeskReplyActions { status_key?: string; priority?: Priority; add_tags?: string[] }
export interface DeskReply { id: string; title: string; body: string; shared: boolean; can_edit: boolean; actions: DeskReplyActions }

export function useDeskReplies() {
  const [replies, setReplies] = useState<DeskReply[]>([]);
  const load = useCallback(async () => {
    const { data } = await supabase.rpc("desk_reply_list");
    setReplies((data ?? []) as DeskReply[]);
  }, []);
  useEffect(() => { void load(); }, [load]);
  return { replies, reload: load };
}

export async function saveReply(r: { id?: string | null; title: string; body: string; shared: boolean; active?: boolean }): Promise<string | null> {
  const { error } = await supabase.rpc("desk_reply_save", { p_id: r.id ?? null, p_title: r.title, p_body: r.body, p_shared: r.shared, p_active: r.active ?? true });
  return msg(error);
}

/** Fills the reply's fields. A field with no value is left as written so the agent sees it before sending. */
export function fillReply(text: string, v: { customer_name: string; first_name: string; agent_name: string; ticket_number: string }): string {
  return text.replace(/\{([A-Za-z_]+)\}/g, (whole, k: string) => ((v as Record<string, string>)[k] || whole));
}

export interface DeskRule {
  id: string; name: string; is_active: boolean;
  conditions: { channel?: string; priority?: string; email_domain?: string; subject_contains?: string; text_contains?: string };
  actions: { set_priority?: string; set_group?: string; assign_to?: string; set_status?: string; add_tags?: string[] };
}

export function useRules() {
  const [rules, setRules] = useState<DeskRule[]>([]);
  const [error, setError] = useState<string | null>(null);
  const load = useCallback(async () => {
    const { data, error: e } = await supabase.rpc("desk_rules_list");
    if (e) setError(e.message); else { setError(null); setRules((data ?? []) as DeskRule[]); }
  }, []);
  useEffect(() => { void load(); }, [load]);
  return { rules, error, reload: load };
}

export async function saveRule(r: { id?: string | null; name: string; conditions: DeskRule["conditions"]; actions: DeskRule["actions"]; active: boolean }): Promise<string | null> {
  const { error } = await supabase.rpc("desk_rule_save", { p_id: r.id ?? null, p_name: r.name, p_conditions: r.conditions, p_actions: r.actions, p_active: r.active });
  return msg(error);
}

export type SlaHours = Record<Priority, number>;

export function useSla() {
  const [sla, setSla] = useState<SlaHours | null>(null);
  const load = useCallback(async () => {
    const { data } = await supabase.rpc("desk_sla_get");
    if (data) setSla(data as SlaHours);
  }, []);
  useEffect(() => { void load(); }, [load]);
  return { sla, reload: load };
}

export async function saveSla(h: SlaHours): Promise<string | null> {
  const { error } = await supabase.rpc("desk_sla_save", { p_hours: h });
  return msg(error);
}

/** When the first reply is due, for tickets on this page that still have not had one. */
export function useSlaDue(ids: string[]) {
  const [due, setDue] = useState<Record<string, string>>({});
  const key = ids.join(",");
  useEffect(() => {
    if (!ids.length) { setDue({}); return; }
    void supabase.rpc("desk_sla_due", { p_ids: ids }).then(({ data }) => setDue((data ?? {}) as Record<string, string>));
  }, [key]); // eslint-disable-line react-hooks/exhaustive-deps
  return due;
}

export async function bulkUpdate(ids: string[], patch: Record<string, unknown>): Promise<{ n?: number; error?: string }> {
  const { data, error } = await supabase.rpc("desk_ticket_bulk", { p_ids: ids, p_patch: patch });
  return error ? { error: error.message } : { n: data as number };
}

export async function mergeTickets(source: string, target: string): Promise<string | null> {
  const { error } = await supabase.rpc("desk_ticket_merge", { p_source: source, p_target: target });
  return msg(error);
}

export interface DeskReport {
  days: number; created: number; solved: number; open_now: number; unanswered_now: number; overdue_now: number;
  avg_first_reply_minutes: number | null; avg_solve_hours: number | null; replied_in_target_pct: number | null;
  per_day: { day: string; created: number; solved: number }[];
  by_channel: Record<string, number>; by_priority: Record<string, number>;
  by_team: { team: string; tickets: number }[]; by_agent: { agent: string; open: number; solved: number }[]; top_tags: { tag: string; n: number }[];
}

export function useReport(days: number) {
  const [data, setData] = useState<DeskReport | null>(null);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => {
    setData(null);
    void supabase.rpc("desk_reports", { p_days: days }).then(({ data: d, error: e }) => { if (e) setError(e.message); else { setError(null); setData(d as DeskReport); } });
  }, [days]);
  return { data, error };
}

// ---------- phase 2 ----------
export interface DeskField { key: string; label: string; kind: "text" | "number" | "date" | "select" | "checkbox"; options: string[]; required: boolean }
export interface DeskFieldRow extends DeskField { id: string; sort_order: number; is_active: boolean }
export interface DeskSettings {
  brand_name: string; portal_enabled: boolean; portal_key: string | null; portal_intro: string; auto_reply_enabled: boolean; auto_reply_text: string;
  auto_close_days: number; csat_enabled: boolean; escalate_overdue: boolean;
}
export interface DeskCategory { id: string; name: string; description: string | null; is_active: boolean; sort_order: number; articles: number }
export interface DeskArticleRow { id: string; title: string; slug: string; category_id: string | null; category: string | null; is_published: boolean; views: number; helpful_yes: number; helpful_no: number; updated_at: string }
export interface DeskAgent { user_id: string; name: string | null; available: boolean; max_open: number; open_tickets: number; is_me: boolean }

function useRpcList<T>(fn: string, empty: T) {
  const [data, setData] = useState<T>(empty);
  const [error, setError] = useState<string | null>(null);
  const load = useCallback(async () => {
    const { data: d, error: e } = await supabase.rpc(fn);
    if (e) setError(e.message); else { setError(null); setData((d ?? empty) as T); }
  }, [fn]); // eslint-disable-line react-hooks/exhaustive-deps
  useEffect(() => { void load(); }, [load]);
  return { data, error, reload: load };
}

export function useDeskSettings() {
  const { data, error, reload } = useRpcList<DeskSettings | null>("desk_settings_get", null);
  return { settings: data, error, reload };
}
export async function saveSettings(patch: Partial<DeskSettings>): Promise<string | null> {
  const { error } = await supabase.rpc("desk_settings_save", { p_patch: patch });
  return msg(error);
}
export function useFields() {
  const { data, error, reload } = useRpcList<DeskFieldRow[]>("desk_fields_list", []);
  return { fields: data, error, reload };
}
export async function saveField(f: { id?: string | null; label: string; kind: DeskField["kind"]; options: string[]; required: boolean; active: boolean; sort?: number }): Promise<string | null> {
  const { error } = await supabase.rpc("desk_field_save", { p_id: f.id ?? null, p_label: f.label, p_kind: f.kind, p_options: f.options, p_required: f.required, p_active: f.active, p_sort: f.sort ?? 0 });
  return msg(error);
}
export function useCategories() {
  const { data, error, reload } = useRpcList<DeskCategory[]>("desk_cat_list", []);
  return { categories: data, error, reload };
}
export async function saveCategory(c: { id?: string | null; name: string; description: string; active: boolean }): Promise<string | null> {
  const { error } = await supabase.rpc("desk_cat_save", { p_id: c.id ?? null, p_name: c.name, p_description: c.description, p_active: c.active, p_sort: 0 });
  return msg(error);
}
export function useArticles() {
  const { data, error, reload } = useRpcList<DeskArticleRow[]>("desk_article_list", []);
  return { articles: data, error, reload };
}
export async function getArticle(id: string): Promise<{ id: string; title: string; slug: string; body: string; category_id: string | null; is_published: boolean } | null> {
  const { data } = await supabase.rpc("desk_article_get", { p_id: id });
  return (data as never) ?? null;
}
export async function saveArticle(a: { id?: string | null; title: string; body: string; category: string | null; published: boolean; active?: boolean }): Promise<string | null> {
  const { error } = await supabase.rpc("desk_article_save", { p_id: a.id ?? null, p_title: a.title, p_body: a.body, p_category: a.category, p_published: a.published, p_active: a.active ?? true });
  return msg(error);
}
export function useAgents() {
  const { data, error, reload } = useRpcList<DeskAgent[]>("desk_agents_list", []);
  return { agents: data, error, reload };
}
export async function setAgent(user: string, available: boolean, maxOpen: number | null): Promise<string | null> {
  const { error } = await supabase.rpc("desk_agent_set", { p_user: user, p_available: available, p_max_open: maxOpen });
  return msg(error);
}
export function useGroupFlags() {
  const { data, reload } = useRpcList<Record<string, boolean>>("desk_group_flags", {});
  return { flags: data, reload };
}
export async function setRoundRobin(group: string, on: boolean): Promise<string | null> {
  const { error } = await supabase.rpc("desk_group_round_robin", { p_group: group, p_on: on });
  return msg(error);
}
export async function followTicket(id: string, on: boolean): Promise<string | null> {
  const { error } = await supabase.rpc("desk_ticket_follow", { p_ticket: id, p_on: on });
  return msg(error);
}
export async function setReplyActions(id: string, actions: DeskReplyActions): Promise<string | null> {
  const { error } = await supabase.rpc("desk_reply_actions", { p_id: id, p_actions: actions });
  return msg(error);
}
export async function importContacts(rows: { name: string; email: string; phone: string; company: string }[]): Promise<{ added?: number; skipped?: number; error?: string }> {
  const { data, error } = await supabase.rpc("desk_contact_import", { p_rows: rows });
  return error ? { error: error.message } : (data as { added: number; skipped: number });
}
export interface DeskReportExtra {
  csat_count: number; csat_avg: number | null; csat_spread: Record<string, number>; csat_recent: { number: number; score: number; comment: string; at: string }[];
  top_articles: { title: string; views: number; yes: number; no: number }[]; follow_ups: number;
}
export function useReportExtra(days: number) {
  const [data, setData] = useState<DeskReportExtra | null>(null);
  useEffect(() => { setData(null); void supabase.rpc("desk_reports_extra", { p_days: days }).then(({ data: d }) => { if (d) setData(d as DeskReportExtra); }); }, [days]);
  return data;
}

// ---- Email ----
export interface MailSettings { inbox_slug: string; address: string; mail_enabled: boolean; mail_from_name: string | null; signature: string | null; queued: number; failed: number }
export function useMailSettings() {
  const [settings, setSettings] = useState<MailSettings | null>(null);
  const load = useCallback(async () => {
    const { data } = await supabase.rpc("desk_mail_settings_get");
    setSettings((data ?? null) as MailSettings | null);
  }, []);
  useEffect(() => { void load(); }, [load]);
  return { settings, reload: load };
}
export async function saveMailSettings(patch: Record<string, string | boolean | null>): Promise<string | null> {
  const { error } = await supabase.rpc("desk_mail_settings_save", { p_patch: patch });
  return msg(error);
}
export interface TicketMailInfo { cc: string[]; failed: number; mail_on: boolean }
export function useTicketMail(ticketId: string, nonce: unknown) {
  const [info, setInfo] = useState<TicketMailInfo | null>(null);
  useEffect(() => {
    let live = true;
    void (async () => { const { data } = await supabase.rpc("desk_ticket_mailinfo", { p_ticket: ticketId }); if (live) setInfo((data ?? null) as TicketMailInfo | null); })();
    return () => { live = false; };
  }, [ticketId, nonce]);
  return info;
}
export async function setTicketCc(id: string, cc: string[]): Promise<string | null> {
  const { error } = await supabase.rpc("desk_ticket_cc", { p_ticket: id, p_cc: cc });
  return msg(error);
}
export async function retryMail(id: string): Promise<string | null> {
  const { error } = await supabase.rpc("desk_mail_retry", { p_ticket: id });
  return msg(error);
}

export interface ContactDetail {
  id: string; name: string; email: string | null; phone: string | null; company: string | null; notes: string | null; created_at: string;
  tickets: { id: string; number: number; subject: string; status_key: string; priority: Priority; created_at: string; csat_score: number | null }[];
  statuses: DeskStatus[];
}
export function useContactDetail(id: string | null) {
  const [data, setData] = useState<ContactDetail | null>(null);
  const [error, setError] = useState<string | null>(null);
  useEffect(() => {
    if (!id) { setData(null); return; }
    let live = true;
    void (async () => {
      const { data: d, error: e } = await supabase.rpc("desk_contact_get", { p_id: id });
      if (!live) return;
      if (e) setError(e.message); else { setError(null); setData(d as ContactDetail); }
    })();
    return () => { live = false; };
  }, [id]);
  return { data, error };
}

export interface WorkHours { on: boolean; tz: string; start: number; end: number; days: number[] }
export function useWorkHours() {
  const [hours, setHours] = useState<WorkHours | null>(null);
  const load = useCallback(async () => {
    const { data } = await supabase.rpc("desk_hours_get");
    if (data) setHours(data as WorkHours);
  }, []);
  useEffect(() => { void load(); }, [load]);
  return { hours, reload: load };
}
export async function saveWorkHours(h: WorkHours): Promise<string | null> {
  const { error } = await supabase.rpc("desk_hours_save", { p_on: h.on, p_tz: h.tz, p_start: h.start, p_end: h.end, p_days: h.days });
  return msg(error);
}

export interface BrandSettings { brand_color: string; chat_enabled: boolean; chat_welcome: string; portal_key: string | null; custom_css?: string }
export function useBrand() {
  const [brand, setBrand] = useState<BrandSettings | null>(null);
  const load = useCallback(async () => {
    const { data } = await supabase.rpc("desk_brand_get");
    if (data) setBrand(data as BrandSettings);
  }, []);
  useEffect(() => { void load(); }, [load]);
  return { brand, reload: load };
}
export async function saveBrand(patch: Record<string, string | boolean>): Promise<string | null> {
  const { error } = await supabase.rpc("desk_brand_save", { p_patch: patch });
  return msg(error);
}
export async function exportContact(id: string): Promise<{ data?: unknown; error?: string }> {
  const { data, error } = await supabase.rpc("desk_contact_export", { p_id: id });
  return error ? { error: msg(error) ?? "Could not export" } : { data };
}
export async function eraseContact(id: string): Promise<string | null> {
  const { error } = await supabase.rpc("desk_contact_erase", { p_id: id });
  return msg(error);
}
