import { supabase } from "@/core/supabase";
import { startPaymentSession } from "@/apps/debtverge/lib/portal-hooks";

export interface PortalOverview {
  firm: string | null; first_name: string; full_name: string; reference: string; adviser_first_name: string | null; plan_type: string | null;
  total_debt: number; paid_to_date: number; remaining: number; monthly_payment: number | null; frequency: string | null; next_due: string | null;
  direct_debit: string | null; breathing_space: { starts_on: string; ends_on: string | null; kind: string } | null; review_in_progress: "call" | "working" | null;
  payments: { due_date: string; amount_due: number; amount_paid: number; status: string; cleared_date: string | null }[];
  creditors: { name: string; balance: number; monthly_share: number; status: string; ref_end: string; sold_from: string | null }[];
  appointments: { id: string; response: "confirmed" | "rearrange" | null; starts_at: string; minutes: number; what: string }[];
  documents: { id: string; name: string; created_at: string }[];
  uploads: { name: string; category: string; uploaded_at: string; seen: boolean }[];
  messages: { direction: "from_client" | "from_adviser"; kind: string; body: string; created_at: string }[];
}
export type LoginResult = { ok: true; session: string } | { ok: false; error: "invalid_link" | "locked" | "wrong"; attempts_left?: number };
export class SessionEnded extends Error {}

const base = () => import.meta.env.VITE_SUPABASE_URL as string;
const key = () => import.meta.env.VITE_SUPABASE_ANON_KEY as string;
const KEY = "dv_portal_session";
export const saveSession = (s: string | null) => { try { if (s) sessionStorage.setItem(KEY, s); else sessionStorage.removeItem(KEY); } catch { /* private mode */ } };
export const loadSession = (): string | null => { try { return sessionStorage.getItem(KEY); } catch { return null; } };

function wrap(error: { code?: string; message: string } | null) {
  if (!error) return;
  if (error.code === "28000") throw new SessionEnded();
  throw new Error(error.message);
}

export async function portalLogin(token: string, dob: string): Promise<LoginResult> {
  const { data, error } = await supabase.rpc("portal_login", { p_token: token, p_dob: dob });
  if (error) throw new Error(error.message);
  return data as LoginResult;
}
export async function portalOverview(session: string): Promise<PortalOverview> {
  const { data, error } = await supabase.rpc("portal_overview", { p_session: session }); wrap(error); return data as PortalOverview;
}
export async function portalAppointmentAnswer(session: string, appt: string, action: "confirm" | "rearrange", note: string) {
  const { error } = await supabase.rpc("portal_appt_respond", { p_session: session, p_appt: appt, p_action: action, p_note: note || null }); wrap(error);
}
export async function portalLogout(session: string) { await supabase.rpc("portal_logout", { p_session: session }); }
export async function portalMessage(session: string, kind: string, body: string) {
  const { error } = await supabase.rpc("portal_send_message", { p_session: session, p_kind: kind, p_body: body }); wrap(error);
}
export async function portalUpload(session: string, category: string, file: File) {
  const fd = new FormData(); fd.set("session", session); fd.set("category", category); fd.set("file", file);
  let res: Response;
  try { res = await fetch(`${base()}/functions/v1/portal-files`, { method: "POST", headers: { apikey: key() }, body: fd }); }
  catch { throw new Error("We couldn't reach the service. Please check your connection and try again."); }
  const out = await res.json().catch(() => ({}));
  if (res.status === 401) throw new SessionEnded();
  if (!res.ok) throw new Error(out.error ?? "The file could not be sent");
}
export async function portalDocumentUrl(session: string, doc: string): Promise<string> {
  const res = await fetch(`${base()}/functions/v1/portal-files`, { method: "POST", headers: { "Content-Type": "application/json", apikey: key() }, body: JSON.stringify({ session, doc }) });
  const out = await res.json().catch(() => ({}));
  if (res.status === 401) throw new SessionEnded();
  if (!res.ok || !out.url) throw new Error(out.error ?? "That document could not be opened");
  return out.url as string;
}
/** Opens the bank's own secure page to set up a new Direct Debit. DebtVerge never sees bank or card details. */
export async function portalChangeBank(session: string): Promise<string> {
  const { data, error } = await supabase.rpc("portal_payment_link", { p_session: session }); wrap(error);
  return startPaymentSession(data as string, "direct_debit");
}

/** The page opened from a reminder: no sign-in, the private link is the key. It shows only the time and the adviser's first name. */
export interface AppointmentLinkView { state: "ok" | "gone"; firm?: string | null; first_name?: string; adviser_first_name?: string | null; starts_at?: string; minutes?: number; visit?: boolean; response?: "confirmed" | "rearrange" | null }
export async function appointmentLinkView(token: string): Promise<AppointmentLinkView> {
  const { data, error } = await supabase.rpc("appt_link_view", { p_token: token });
  if (error) throw new Error(error.message);
  return data as AppointmentLinkView;
}
export async function appointmentLinkRespond(token: string, action: "confirm" | "rearrange", note: string) {
  const { error } = await supabase.rpc("appt_link_respond", { p_token: token, p_action: action, p_note: note || null });
  if (error) throw new Error(error.message);
}

/** The income and spending form a client fills in through the portal. */
export type SfsFrequency = "weekly" | "fortnightly" | "four_weekly" | "monthly" | "quarterly" | "annual";
export interface SfsLine { section: string; item: string; amount: number | string; frequency: SfsFrequency }
export interface SfsHousehold { adults: number; children: number; employment: string | null }
export interface PortalSfs {
  state: "none" | "draft" | "submitted" | "accepted"; id: string | null; year: number | null; adults: number | null; children: number | null; employment: string | null; note: string | null;
  return_note: string | null; submitted_at: string | null; accepted_at: string | null; lines: SfsLine[]; current: { category: string; label: string; amount: number }[];
}
export async function portalSfsGet(session: string): Promise<PortalSfs> {
  const { data, error } = await supabase.rpc("portal_sfs_get", { p_session: session }); wrap(error); return data as PortalSfs;
}
export async function portalSfsSave(session: string, household: SfsHousehold, note: string, lines: SfsLine[]) {
  const clean = lines.filter((l) => l.item.trim() && Number(l.amount) > 0).map((l) => ({ section: l.section, item: l.item.trim(), amount: Number(l.amount), frequency: l.frequency }));
  const { error } = await supabase.rpc("portal_sfs_save", { p_session: session, p_household: household, p_note: note || null, p_lines: clean }); wrap(error);
}
export async function portalSfsSubmit(session: string) {
  const { error } = await supabase.rpc("portal_sfs_submit", { p_session: session, p_declared: true }); wrap(error);
}

/** Open banking consent: what the client has agreed to share, and for how long. */
export interface PortalBank { state: "none" | "accepted" | "expired" | "withdrawn"; accepted_at?: string; expires_at?: string; withdrawn_at?: string | null; bank_name?: string | null; connected?: boolean; days_left?: number }
export async function portalBankGet(session: string): Promise<PortalBank> { const { data, error } = await supabase.rpc("portal_bank_get", { p_session: session }); wrap(error); return data as PortalBank; }
export async function portalBankAccept(session: string, bank: string): Promise<PortalBank> { const { data, error } = await supabase.rpc("portal_bank_accept", { p_session: session, p_agreed: true, p_bank: bank || null }); wrap(error); return data as PortalBank; }
export async function portalBankWithdraw(session: string): Promise<PortalBank> { const { data, error } = await supabase.rpc("portal_bank_withdraw", { p_session: session }); wrap(error); return data as PortalBank; }
