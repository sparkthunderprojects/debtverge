import { useCallback, useEffect, useState } from "react";
import { supabase } from "@/core/supabase";

export const DIR_KINDS: [string, string][] = [
  ["lender", "Lender (bank, card, loan)"], ["debt_purchaser", "Debt purchaser"], ["collection_agent", "Collection agent"], ["utility", "Utility"], ["telecoms", "Telecoms"],
  ["council", "Council"], ["hmrc", "HMRC"], ["landlord", "Landlord"], ["government", "Other government body"], ["other", "Other"],
];
export const DEBT_STATUSES: [string, string][] = [
  ["active", "Active"], ["proposal_sent", "Proposal sent"], ["accepted", "Proposal accepted"], ["rejected", "Proposal rejected"], ["disputed", "Disputed"],
  ["settled", "Settled"], ["paid_in_full", "Paid in full"], ["written_off", "Written off"], ["statute_barred", "Statute barred"], ["sold_on", "Sold on"],
];

export interface DirSummary { id: string; name: string; kind: string; town: string | null; postcode: string | null; phone: string | null; proposals_email: string | null; has_bank: boolean }
export interface DirRecord {
  id: string; name: string; kind: string; trading_names: string | null; address_line1: string | null; address_line2: string | null; town: string | null; county: string | null; postcode: string | null;
  country: string; phone: string | null; email: string | null; proposals_email: string | null; website: string | null; fca_reference: string | null; companies_house_no: string | null;
  accepts_electronic_proposals: boolean; notes: string | null;
}
export interface DirContact { id: string; name: string; role: string | null; department: string | null; phone: string | null; email: string | null; notes: string | null }
export interface DirBank {
  id: string; payee_name: string; bank_name: string | null; sort_code_masked: string; account_masked: string; payment_reference_format: string | null;
  status: "pending" | "approved" | "rejected" | "superseded"; callback_verified: boolean; verification_note: string; requested_at: string; decided_at: string | null; decision_note: string | null; can_decide: boolean;
}
export interface DirFull { directory: DirRecord; contacts: DirContact[]; bank_accounts: DirBank[]; debts_linked: number }
export interface Assignment { id: string; from_name: string; to_name: string; from_reference: string | null; to_reference: string | null; effective_on: string; notified_on: string | null; balance_at_transfer: number | null; note: string | null; recorded_at: string }
export interface HolderSummary { debt_id: string; directory_id: string | null; has_address: boolean; has_contact: boolean; bank_status: "none" | "pending" | "approved" }

const call = async <T,>(fn: string, args: Record<string, unknown>): Promise<T> => {
  const { data, error } = await supabase.rpc(fn, args);
  if (error) throw new Error(error.message);
  return data as T;
};

export const searchDirectory = (q: string) => call<DirSummary[]>("dv_creditor_dir_search", { p_q: q });
export const saveDirectory = (id: string | null, p: Partial<DirRecord>) => call<string>("dv_creditor_dir_save", { p_id: id, p });
export const saveContact = (dir: string, id: string | null, c: Partial<DirContact> & { active?: boolean }) =>
  call<string>("dv_creditor_contact_save", { p_dir: dir, p_id: id, p_name: c.name ?? "", p_role: c.role ?? null, p_department: c.department ?? null, p_phone: c.phone ?? null, p_email: c.email ?? null, p_notes: c.notes ?? null, p_active: c.active ?? true });
export const requestBank = (dir: string, b: { payee: string; bank: string; sort: string; account: string; refFormat: string; callback: boolean; note: string }) =>
  call<string>("dv_creditor_bank_request", { p_dir: dir, p_payee: b.payee, p_bank: b.bank || null, p_sort: b.sort, p_account: b.account, p_ref_format: b.refFormat || null, p_callback: b.callback, p_note: b.note });
export const decideBank = (id: string, approve: boolean, note?: string) => call<void>("dv_creditor_bank_decide", { p_id: id, p_approve: approve, p_note: note ?? null });
export const revealBank = (id: string) => call<{ sort_code: string; account_number: string }>("dv_creditor_bank_reveal", { p_id: id });
export const linkDebt = (debt: string, dir: string | null, agent: string | null) => call<void>("dv_debt_link_directory", { p_debt: debt, p_dir: dir, p_agent: agent });
export const reassignDebt = (debt: string, toDir: string, effective: string, notified: string | null, newRef: string, note: string) =>
  call<string>("dv_debt_reassign", { p_debt: debt, p_to_dir: toDir, p_effective: effective, p_notified: notified || null, p_new_ref: newRef || null, p_note: note || null });

export function useDirRecord(id: string | null) {
  const [data, setData] = useState<DirFull | null>(null);
  const reload = useCallback(async () => {
    if (!id) { setData(null); return; }
    try { setData(await call<DirFull | null>("dv_creditor_dir_get", { p_id: id })); } catch { setData(null); }
  }, [id]);
  useEffect(() => { reload(); }, [reload]);
  return { data, reload };
}
export function useDebtHistory(debtId: string | null) {
  const [rows, setRows] = useState<Assignment[]>([]);
  const reload = useCallback(async () => {
    if (!debtId) { setRows([]); return; }
    try { setRows(await call<Assignment[]>("dv_debt_history", { p_debt: debtId })); } catch { setRows([]); }
  }, [debtId]);
  useEffect(() => { reload(); }, [reload]);
  return { rows, reload };
}
export function useHolderSummary(caseId: string | null, bump: number) {
  const [map, setMap] = useState<Record<string, HolderSummary>>({});
  useEffect(() => {
    if (!caseId) { setMap({}); return; }
    let live = true;
    call<HolderSummary[]>("dv_debt_holder_summary", { p_case: caseId }).then((r) => { if (live) setMap(Object.fromEntries((r ?? []).map((x) => [x.debt_id, x]))); }).catch(() => {});
    return () => { live = false; };
  }, [caseId, bump]);
  return map;
}
export async function updateDebtFields(id: string, f: Record<string, unknown>) {
  const { error } = await supabase.from("debt_creditors").update(f).eq("id", id);
  if (error) throw new Error(error.message);
}
export async function loadDebt(id: string) {
  const { data, error } = await supabase.from("debt_creditors").select("*").eq("id", id).single();
  if (error) throw new Error(error.message);
  return data as Record<string, any>;
}
