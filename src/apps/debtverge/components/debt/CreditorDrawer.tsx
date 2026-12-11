import { useEffect, useState } from "react";
import { createPortal } from "react-dom";
import { X, Search, Plus, ShieldCheck, Eye, Repeat } from "lucide-react";
import {
  DEBT_STATUSES, DIR_KINDS, decideBank, linkDebt, loadDebt, reassignDebt, requestBank, revealBank, saveContact, saveDirectory, searchDirectory, updateDebtFields,
  useDebtHistory, useDirRecord, type DirRecord, type DirSummary,
} from "@/apps/debtverge/lib/creditor-directory-hooks";

const fmtDate = (s: string | null) => (s ? new Date(s.slice(0, 10) + "T00:00:00").toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" }) : "—");
const today = () => new Date().toISOString().slice(0, 10);
const lbl = "mb-1 block text-xs font-semibold text-slate-500 dark:text-slate-400";
const Row = ({ label, children }: { label: string; children: React.ReactNode }) => <label className="block"><span className={lbl}>{label}</span>{children}</label>;

/** Search the firm's creditor directory, or add a new one. */
function DirPicker({ onPick, kinds, placeholder }: { onPick: (d: DirSummary) => void; kinds?: string[]; placeholder?: string }) {
  const [q, setQ] = useState("");
  const [rows, setRows] = useState<DirSummary[]>([]);
  const [adding, setAdding] = useState(false);
  const [name, setName] = useState("");
  const [kind, setKind] = useState(kinds?.[0] ?? "lender");
  const [err, setErr] = useState<string | null>(null);
  useEffect(() => {
    const t = setTimeout(() => { searchDirectory(q).then((r) => setRows(kinds ? r.filter((x) => kinds.includes(x.kind)) : r)).catch(() => setRows([])); }, 200);
    return () => clearTimeout(t);
  }, [q, kinds]);
  const create = async () => {
    setErr(null);
    try { const id = await saveDirectory(null, { name, kind }); onPick({ id, name: name.trim(), kind, town: null, postcode: null, phone: null, proposals_email: null, has_bank: false }); }
    catch (e) { setErr(e instanceof Error ? e.message : "Could not add"); }
  };
  return (
    <div className="space-y-2">
      <div className="relative"><Search className="absolute left-2.5 top-2.5 h-4 w-4 text-slate-400" /><input value={q} onChange={(e) => setQ(e.target.value)} className="input pl-8 text-sm" placeholder={placeholder ?? "Search your creditor directory"} aria-label="Search creditor directory" /></div>
      <ul className="max-h-48 overflow-y-auto rounded-lg border border-slate-200 dark:border-slate-700">
        {rows.length === 0 && <li className="px-3 py-2 text-xs text-slate-400">No match. Add them below.</li>}
        {rows.map((r) => (
          <li key={r.id}><button type="button" onClick={() => onPick(r)} className="flex w-full items-center justify-between px-3 py-2 text-left text-sm hover:bg-slate-50 dark:hover:bg-slate-800">
            <span><span className="font-medium">{r.name}</span><span className="ml-2 text-xs text-slate-400">{[r.town, r.postcode].filter(Boolean).join(", ")}</span></span>
            <span className={`text-[10px] ${r.has_bank ? "text-emerald-600" : "text-slate-400"}`}>{r.has_bank ? "bank details held" : "no bank details"}</span>
          </button></li>
        ))}
      </ul>
      {adding ? (
        <div className="flex flex-wrap items-end gap-2 rounded-lg bg-slate-50 p-2 dark:bg-slate-800/50">
          <div className="min-w-[10rem] flex-1"><Row label="New creditor name"><input value={name} onChange={(e) => setName(e.target.value)} className="input text-sm" /></Row></div>
          <Row label="Kind"><select value={kind} onChange={(e) => setKind(e.target.value)} className="input text-sm">{DIR_KINDS.filter(([k]) => !kinds || kinds.includes(k)).map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></Row>
          <button type="button" onClick={create} disabled={name.trim().length < 2} className="btn btn-primary text-sm disabled:opacity-40">Add creditor</button>
          {err && <p className="w-full text-xs text-rose-600">{err}</p>}
        </div>
      ) : <button type="button" onClick={() => setAdding(true)} className="text-xs font-semibold text-emerald-700 hover:underline dark:text-emerald-400"><Plus className="mr-1 inline h-3 w-3" />Add a creditor that is not listed</button>}
    </div>
  );
}

type Tab = "debt" | "creditor" | "contacts" | "bank" | "history";

export function CreditorDrawer({ debtId, onClose, onChanged }: { debtId: string; onClose: () => void; onChanged: () => void }) {
  const [debt, setDebt] = useState<Record<string, any> | null>(null);
  const [tab, setTab] = useState<Tab>("debt");
  const [err, setErr] = useState<string | null>(null);
  const [msg, setMsg] = useState<string | null>(null);
  const [saving, setSaving] = useState(false);
  const [sell, setSell] = useState(false);
  const [bump, setBump] = useState(0);
  const dir = useDirRecord(debt?.directory_id ?? null);
  const agent = useDirRecord(debt?.collection_agent_id ?? null);
  const hist = useDebtHistory(debtId);

  const reloadDebt = async () => { try { setDebt(await loadDebt(debtId)); } catch (e) { setErr(e instanceof Error ? e.message : "Could not load"); } };
  useEffect(() => { reloadDebt(); /* eslint-disable-next-line */ }, [debtId, bump]);
  const changed = () => { setBump((b) => b + 1); dir.reload(); agent.reload(); hist.reload(); onChanged(); };
  const act = async (f: () => Promise<unknown>, ok: string) => {
    setSaving(true); setErr(null); setMsg(null);
    try { await f(); setMsg(ok); changed(); } catch (e) { setErr(e instanceof Error ? e.message : "Something went wrong"); } finally { setSaving(false); }
  };

  const [d, setD] = useState<Record<string, any>>({});
  useEffect(() => { if (debt) setD({ ...debt }); }, [debt]);
  const set = (k: string, v: unknown) => setD((p) => ({ ...p, [k]: v }));
  const [rec, setRec] = useState<Partial<DirRecord>>({});
  useEffect(() => { if (dir.data) setRec({ ...dir.data.directory }); }, [dir.data]);
  const setR = (k: keyof DirRecord, v: unknown) => setRec((p) => ({ ...p, [k]: v }));

  const [c, setC] = useState({ name: "", role: "", department: "", phone: "", email: "" });
  const [bk, setBk] = useState({ payee: "", bank: "", sort: "", account: "", refFormat: "", callback: false, note: "" });
  const [shown, setShown] = useState<Record<string, { sort_code: string; account_number: string }>>({});
  const [rej, setRej] = useState("");
  const [sl, setSl] = useState({ to: null as DirSummary | null, effective: today(), notified: "", ref: "", note: "" });

  const num = (v: unknown) => (v === "" || v === null || v === undefined ? null : Number(v));
  const saveDebt = () => act(() => updateDebtFields(debtId, {
    status: d.status, account_opened_on: d.account_opened_on || null, default_date: d.default_date || null, arrears_amount: num(d.arrears_amount), credit_limit: num(d.credit_limit),
    joint_debt: !!d.joint_debt, joint_with: d.joint_debt ? d.joint_with || null : null, payment_reference: d.payment_reference || null, proposal_sent_on: d.proposal_sent_on || null,
    response_received_on: d.response_received_on || null, cca_requested_on: d.cca_requested_on || null, cca_received_on: d.cca_received_on || null,
    charges_frozen: !!d.charges_frozen, interest_frozen_on: d.interest_frozen_on || null, debt_notes: d.debt_notes || null,
  }), "Debt details saved");

  if (!debt) return <div className="fixed inset-0 z-50 flex justify-end bg-black/40"><div className="w-full max-w-2xl bg-white p-6 dark:bg-slate-900">{err ?? "Loading…"}</div></div>;
  const di = dir.data;
  const tabs: [Tab, string][] = [["debt", "Debt"], ["creditor", "Creditor"], ["contacts", "Contacts"], ["bank", "Bank details"], ["history", "History"]];

  return createPortal(
    <div className="fixed inset-0 z-[60] flex justify-end bg-black/40" onClick={onClose}>
      <aside className="relative flex h-full w-full max-w-2xl flex-col bg-white shadow-xl dark:bg-slate-900" onClick={(e) => e.stopPropagation()} role="dialog" aria-label="Creditor details">
        <header className="flex items-start justify-between gap-3 border-b border-slate-200 p-4 dark:border-slate-700">
          <div className="min-w-0">
            <h2 className="truncate text-lg font-bold">{debt.creditor_name}</h2>
            <p className="text-xs text-slate-500">
              {debt.account_reference ? `Account ${debt.account_reference}` : "No account reference"}
              {debt.original_creditor_name && debt.original_creditor_name !== debt.creditor_name ? ` · originally ${debt.original_creditor_name}` : ""}
            </p>
          </div>
          <div className="flex shrink-0 items-center gap-2">
            <button onClick={() => { setSell(true); setErr(null); }} className="btn btn-secondary text-xs"><Repeat className="h-3.5 w-3.5" /> Sold on</button>
            <button onClick={onClose} className="rounded p-1.5 hover:bg-slate-100 dark:hover:bg-slate-800" aria-label="Close"><X className="h-4 w-4" /></button>
          </div>
        </header>
        <nav className="flex gap-1 border-b border-slate-200 px-3 dark:border-slate-700" role="tablist">
          {tabs.map(([k, v]) => <button key={k} role="tab" aria-selected={tab === k} onClick={() => { setTab(k); setErr(null); setMsg(null); }} className={`px-3 py-2.5 text-sm font-medium ${tab === k ? "border-b-2 border-emerald-600 text-emerald-700 dark:text-emerald-400" : "text-slate-500"}`}>{v}</button>)}
        </nav>
        <div className="flex-1 space-y-4 overflow-y-auto p-4">
          {err && <p className="rounded-lg bg-rose-50 px-3 py-2 text-sm text-rose-700 dark:bg-rose-500/20 dark:text-rose-300" role="alert">{err}</p>}
          {msg && <p className="rounded-lg bg-emerald-50 px-3 py-2 text-sm text-emerald-700 dark:bg-emerald-500/20 dark:text-emerald-300" role="status">{msg}</p>}

          {tab === "debt" && (
            <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
              <Row label="Status"><select value={d.status ?? "active"} onChange={(e) => set("status", e.target.value)} className="input text-sm">{DEBT_STATUSES.map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></Row>
              <Row label="Payment reference to use when paying"><input value={d.payment_reference ?? ""} onChange={(e) => set("payment_reference", e.target.value)} className="input text-sm" /></Row>
              <Row label="Account opened"><input type="date" value={d.account_opened_on ?? ""} onChange={(e) => set("account_opened_on", e.target.value)} className="input text-sm" /></Row>
              <Row label="Date of default"><input type="date" value={d.default_date ?? ""} onChange={(e) => set("default_date", e.target.value)} className="input text-sm" /></Row>
              <Row label="Arrears (£)"><input type="number" step="0.01" min="0" value={d.arrears_amount ?? ""} onChange={(e) => set("arrears_amount", e.target.value)} className="input text-sm" /></Row>
              <Row label="Credit limit (£)"><input type="number" step="0.01" min="0" value={d.credit_limit ?? ""} onChange={(e) => set("credit_limit", e.target.value)} className="input text-sm" /></Row>
              <Row label="Proposal sent"><input type="date" value={d.proposal_sent_on ?? ""} onChange={(e) => set("proposal_sent_on", e.target.value)} className="input text-sm" /></Row>
              <Row label="Response received"><input type="date" value={d.response_received_on ?? ""} onChange={(e) => set("response_received_on", e.target.value)} className="input text-sm" /></Row>
              <Row label="Credit agreement copy requested"><input type="date" value={d.cca_requested_on ?? ""} onChange={(e) => set("cca_requested_on", e.target.value)} className="input text-sm" /></Row>
              <Row label="Credit agreement copy received"><input type="date" value={d.cca_received_on ?? ""} onChange={(e) => set("cca_received_on", e.target.value)} className="input text-sm" /></Row>
              <Row label="Interest frozen from"><input type="date" value={d.interest_frozen_on ?? ""} onChange={(e) => set("interest_frozen_on", e.target.value)} className="input text-sm" /></Row>
              <label className="flex items-end gap-2 pb-2 text-sm"><input type="checkbox" checked={!!d.charges_frozen} onChange={(e) => set("charges_frozen", e.target.checked)} className="h-4 w-4" /> Charges frozen</label>
              <label className="flex items-center gap-2 text-sm sm:col-span-2"><input type="checkbox" checked={!!d.joint_debt} onChange={(e) => set("joint_debt", e.target.checked)} className="h-4 w-4" /> Joint debt</label>
              {d.joint_debt && <div className="sm:col-span-2"><Row label="Joint with"><input value={d.joint_with ?? ""} onChange={(e) => set("joint_with", e.target.value)} className="input text-sm" /></Row></div>}
              <div className="sm:col-span-2"><Row label="Notes on this debt"><textarea rows={3} value={d.debt_notes ?? ""} onChange={(e) => set("debt_notes", e.target.value)} className="input text-sm" /></Row></div>
              <div className="sm:col-span-2">
                <span className={lbl}>Collection agent (if one is chasing this debt)</span>
                {agent.data ? <p className="text-sm">{agent.data.directory.name} <button className="ml-2 text-xs text-rose-600 hover:underline" onClick={() => act(() => linkDebt(debtId, debt.directory_id, null), "Collection agent removed")}>Remove</button></p>
                  : <DirPicker kinds={["collection_agent", "debt_purchaser"]} placeholder="Search collection agents" onPick={(x) => act(() => linkDebt(debtId, debt.directory_id, x.id), "Collection agent added")} />}
              </div>
              <div className="sm:col-span-2"><button onClick={saveDebt} disabled={saving} className="btn btn-primary bg-emerald-600 text-sm hover:bg-emerald-700 disabled:opacity-40">Save debt details</button></div>
            </div>
          )}

          {tab === "creditor" && (!di ? (
            <div><p className="mb-2 text-sm text-slate-600 dark:text-slate-300">This debt is not linked to a creditor record yet. Choose the creditor to bring in their address, contacts and bank details.</p>
              <DirPicker onPick={(x) => act(() => linkDebt(debtId, x.id, debt.collection_agent_id ?? null), `Linked to ${x.name}`)} /></div>
          ) : (
            <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
              <p className="text-xs text-slate-500 sm:col-span-2">Shared across the firm: {di.debts_linked} debt{di.debts_linked === 1 ? "" : "s"} use this record. Changes here apply to all of them.</p>
              <Row label="Name"><input value={rec.name ?? ""} onChange={(e) => setR("name", e.target.value)} className="input text-sm" /></Row>
              <Row label="Kind"><select value={rec.kind ?? "lender"} onChange={(e) => setR("kind", e.target.value)} className="input text-sm">{DIR_KINDS.map(([k, v]) => <option key={k} value={k}>{v}</option>)}</select></Row>
              <div className="sm:col-span-2"><Row label="Also trades as"><input value={rec.trading_names ?? ""} onChange={(e) => setR("trading_names", e.target.value)} className="input text-sm" /></Row></div>
              <Row label="Address line 1"><input value={rec.address_line1 ?? ""} onChange={(e) => setR("address_line1", e.target.value)} className="input text-sm" /></Row>
              <Row label="Address line 2"><input value={rec.address_line2 ?? ""} onChange={(e) => setR("address_line2", e.target.value)} className="input text-sm" /></Row>
              <Row label="Town or city"><input value={rec.town ?? ""} onChange={(e) => setR("town", e.target.value)} className="input text-sm" /></Row>
              <Row label="County"><input value={rec.county ?? ""} onChange={(e) => setR("county", e.target.value)} className="input text-sm" /></Row>
              <Row label="Postcode"><input value={rec.postcode ?? ""} onChange={(e) => setR("postcode", e.target.value)} className="input text-sm" /></Row>
              <Row label="Switchboard phone"><input value={rec.phone ?? ""} onChange={(e) => setR("phone", e.target.value)} className="input text-sm" /></Row>
              <Row label="General email"><input type="email" value={rec.email ?? ""} onChange={(e) => setR("email", e.target.value)} className="input text-sm" /></Row>
              <Row label="Email for proposals"><input type="email" value={rec.proposals_email ?? ""} onChange={(e) => setR("proposals_email", e.target.value)} className="input text-sm" /></Row>
              <Row label="Website"><input value={rec.website ?? ""} onChange={(e) => setR("website", e.target.value)} className="input text-sm" /></Row>
              <Row label="FCA firm reference"><input value={rec.fca_reference ?? ""} onChange={(e) => setR("fca_reference", e.target.value)} className="input text-sm" /></Row>
              <Row label="Companies House number"><input value={rec.companies_house_no ?? ""} onChange={(e) => setR("companies_house_no", e.target.value)} className="input text-sm" /></Row>
              <label className="flex items-end gap-2 pb-2 text-sm"><input type="checkbox" checked={!!rec.accepts_electronic_proposals} onChange={(e) => setR("accepts_electronic_proposals", e.target.checked)} className="h-4 w-4" /> Accepts proposals by email</label>
              <div className="sm:col-span-2"><Row label="Notes (how they like to be contacted, quirks)"><textarea rows={3} value={rec.notes ?? ""} onChange={(e) => setR("notes", e.target.value)} className="input text-sm" /></Row></div>
              <div className="flex gap-2 sm:col-span-2">
                <button disabled={saving} onClick={() => act(() => saveDirectory(di.directory.id, rec), "Creditor saved")} className="btn btn-primary bg-emerald-600 text-sm hover:bg-emerald-700 disabled:opacity-40">Save creditor</button>
                <button onClick={() => act(() => linkDebt(debtId, null, debt.collection_agent_id ?? null), "Unlinked")} className="btn btn-secondary text-sm">Link to a different record</button>
              </div>
            </div>
          ))}

          {tab === "contacts" && (!di ? <p className="text-sm text-slate-500">Link this debt to a creditor first (Creditor tab).</p> : (
            <div className="space-y-3">
              {di.contacts.length === 0 && <p className="text-sm text-slate-500">No named contacts yet.</p>}
              <ul className="divide-y divide-slate-100 rounded-lg border border-slate-200 dark:divide-slate-800 dark:border-slate-700">
                {di.contacts.map((x) => (
                  <li key={x.id} className="flex items-start justify-between gap-2 px-3 py-2 text-sm">
                    <div><p className="font-medium">{x.name}{x.role ? <span className="ml-2 text-xs font-normal text-slate-400">{x.role}{x.department ? `, ${x.department}` : ""}</span> : null}</p>
                      <p className="text-xs text-slate-500">{[x.phone, x.email].filter(Boolean).join(" · ") || "No phone or email"}</p></div>
                    <button className="text-xs text-rose-600 hover:underline" onClick={() => act(() => saveContact(di.directory.id, x.id, { ...x, active: false }), "Contact removed")}>Remove</button>
                  </li>
                ))}
              </ul>
              <div className="grid grid-cols-2 gap-2 rounded-lg bg-slate-50 p-3 dark:bg-slate-800/50">
                <Row label="Name"><input value={c.name} onChange={(e) => setC({ ...c, name: e.target.value })} className="input text-sm" /></Row>
                <Row label="Role"><input value={c.role} onChange={(e) => setC({ ...c, role: e.target.value })} className="input text-sm" /></Row>
                <Row label="Department"><input value={c.department} onChange={(e) => setC({ ...c, department: e.target.value })} className="input text-sm" /></Row>
                <Row label="Direct phone"><input value={c.phone} onChange={(e) => setC({ ...c, phone: e.target.value })} className="input text-sm" /></Row>
                <div className="col-span-2"><Row label="Email"><input type="email" value={c.email} onChange={(e) => setC({ ...c, email: e.target.value })} className="input text-sm" /></Row></div>
                <div className="col-span-2"><button disabled={saving || !c.name.trim()} onClick={() => act(async () => { await saveContact(di.directory.id, null, c); setC({ name: "", role: "", department: "", phone: "", email: "" }); }, "Contact added")} className="btn btn-secondary text-sm disabled:opacity-40"><Plus className="h-4 w-4" /> Add contact</button></div>
              </div>
            </div>
          ))}

          {tab === "bank" && (!di ? <p className="text-sm text-slate-500">Link this debt to a creditor first (Creditor tab).</p> : (
            <div className="space-y-3">
              <p className="flex gap-2 rounded-lg bg-amber-50 p-3 text-xs text-amber-900 dark:bg-amber-500/10 dark:text-amber-200"><ShieldCheck className="h-4 w-4 shrink-0" />Fraudsters pose as creditors to redirect payments. A change is only used once you have phoned the creditor on a number you already hold, and a different manager has approved it.</p>
              <ul className="space-y-2">
                {di.bank_accounts.length === 0 && <li className="text-sm text-slate-500">No bank details held.</li>}
                {di.bank_accounts.map((b) => (
                  <li key={b.id} className="rounded-lg border border-slate-200 p-3 text-sm dark:border-slate-700">
                    <div className="flex items-center justify-between gap-2">
                      <p className="font-medium">{b.payee_name}{b.bank_name ? <span className="ml-2 text-xs font-normal text-slate-400">{b.bank_name}</span> : null}</p>
                      <span className={`rounded-full px-2 py-0.5 text-[11px] font-semibold ${b.status === "approved" ? "bg-emerald-100 text-emerald-800" : b.status === "pending" ? "bg-amber-100 text-amber-800" : "bg-slate-100 text-slate-600"}`}>{b.status === "approved" ? "Current" : b.status === "pending" ? "Waiting for approval" : b.status === "rejected" ? "Rejected" : "Replaced"}</span>
                    </div>
                    <p className="mt-1 font-mono text-xs">{shown[b.id] ? `${shown[b.id].sort_code} · ${shown[b.id].account_number}` : `${b.sort_code_masked} · ${b.account_masked}`}
                      {!shown[b.id] && <button className="ml-3 font-sans text-emerald-700 hover:underline" onClick={async () => { try { setShown({ ...shown, [b.id]: await revealBank(b.id) }); } catch (e) { setErr(e instanceof Error ? e.message : "Could not show"); } }}><Eye className="mr-1 inline h-3 w-3" />Show (logged)</button>}</p>
                    {b.payment_reference_format && <p className="text-xs text-slate-500">Reference: {b.payment_reference_format}</p>}
                    <p className="mt-1 text-xs text-slate-500">Checked: {b.verification_note} · requested {fmtDate(b.requested_at)}{b.decision_note ? ` · ${b.decision_note}` : ""}</p>
                    {b.can_decide && (
                      <div className="mt-2 flex flex-wrap items-center gap-2">
                        <button disabled={saving} onClick={() => act(() => decideBank(b.id, true), "Bank details approved")} className="btn btn-primary bg-emerald-600 text-xs hover:bg-emerald-700">Approve</button>
                        <input value={rej} onChange={(e) => setRej(e.target.value)} placeholder="Reason, if rejecting" className="input w-48 text-xs" />
                        <button disabled={saving} onClick={() => act(() => decideBank(b.id, false, rej), "Bank details rejected")} className="btn btn-secondary text-xs">Reject</button>
                      </div>
                    )}
                  </li>
                ))}
              </ul>
              {!di.bank_accounts.some((b) => b.status === "pending") && (
                <div className="grid grid-cols-2 gap-2 rounded-lg bg-slate-50 p-3 dark:bg-slate-800/50">
                  <p className="col-span-2 text-sm font-semibold">{di.bank_accounts.some((b) => b.status === "approved") ? "Change bank details" : "Add bank details"}</p>
                  <Row label="Payee name"><input value={bk.payee} onChange={(e) => setBk({ ...bk, payee: e.target.value })} className="input text-sm" /></Row>
                  <Row label="Bank"><input value={bk.bank} onChange={(e) => setBk({ ...bk, bank: e.target.value })} className="input text-sm" /></Row>
                  <Row label="Sort code"><input inputMode="numeric" value={bk.sort} onChange={(e) => setBk({ ...bk, sort: e.target.value })} className="input text-sm" placeholder="12-34-56" autoComplete="off" /></Row>
                  <Row label="Account number"><input inputMode="numeric" value={bk.account} onChange={(e) => setBk({ ...bk, account: e.target.value })} className="input text-sm" autoComplete="off" /></Row>
                  <div className="col-span-2"><Row label="How the payment reference should look"><input value={bk.refFormat} onChange={(e) => setBk({ ...bk, refFormat: e.target.value })} className="input text-sm" /></Row></div>
                  <label className="col-span-2 flex items-center gap-2 text-sm"><input type="checkbox" checked={bk.callback} onChange={(e) => setBk({ ...bk, callback: e.target.checked })} className="h-4 w-4" /> I phoned the creditor on a number we already hold and they confirmed these details</label>
                  <div className="col-span-2"><Row label="Who you spoke to, the number you called, and when"><textarea rows={2} value={bk.note} onChange={(e) => setBk({ ...bk, note: e.target.value })} className="input text-sm" /></Row></div>
                  <div className="col-span-2"><button disabled={saving} onClick={() => act(async () => { await requestBank(di.directory.id, bk); setBk({ payee: "", bank: "", sort: "", account: "", refFormat: "", callback: false, note: "" }); }, "Sent for approval by another manager")} className="btn btn-primary bg-emerald-600 text-sm hover:bg-emerald-700 disabled:opacity-40">Send for approval</button></div>
                </div>
              )}
            </div>
          ))}

          {tab === "history" && (
            <div className="space-y-3">
              {debt.original_creditor_name && <p className="text-sm"><span className="font-semibold">Original creditor:</span> {debt.original_creditor_name}</p>}
              {hist.rows.length === 0 ? <p className="text-sm text-slate-500">This debt has not been sold on.</p> : (
                <ol className="space-y-2">
                  {hist.rows.map((h) => (
                    <li key={h.id} className="rounded-lg border border-slate-200 p-3 text-sm dark:border-slate-700">
                      <p className="font-medium">{h.from_name} → {h.to_name}</p>
                      <p className="text-xs text-slate-500">Sold {fmtDate(h.effective_on)}{h.notified_on ? ` · client told ${fmtDate(h.notified_on)}` : ""}{h.balance_at_transfer !== null ? ` · balance £${Number(h.balance_at_transfer).toFixed(2)}` : ""}</p>
                      {(h.from_reference || h.to_reference) && <p className="text-xs text-slate-500">Reference {h.from_reference ?? "—"} → {h.to_reference ?? "—"}</p>}
                      {h.note && <p className="mt-1 text-xs">{h.note}</p>}
                    </li>
                  ))}
                </ol>
              )}
            </div>
          )}
        </div>

        {sell && (
          <div className="absolute inset-0 z-10 flex items-center justify-center bg-black/40 p-4" onClick={() => setSell(false)}>
            <div className="w-full max-w-md space-y-3 rounded-2xl bg-white p-5 dark:bg-slate-900" onClick={(e) => e.stopPropagation()} role="dialog" aria-label="Debt sold on">
              <h3 className="text-base font-bold">This debt has been sold on</h3>
              <p className="text-xs text-slate-500">The old creditor stays on record. The debt moves to the new holder, and a task is raised to get proof of the sale and check their bank details.</p>
              {err && <p className="rounded bg-rose-50 px-2 py-1 text-xs text-rose-700" role="alert">{err}</p>}
              {sl.to ? <p className="text-sm">New holder: <span className="font-semibold">{sl.to.name}</span> <button className="ml-2 text-xs text-emerald-700 hover:underline" onClick={() => setSl({ ...sl, to: null })}>Change</button></p>
                : <DirPicker kinds={["lender", "debt_purchaser", "collection_agent", "other"]} placeholder="Search for the new holder" onPick={(x) => setSl({ ...sl, to: x })} />}
              <div className="grid grid-cols-2 gap-2">
                <Row label="Date of sale"><input type="date" max={today()} value={sl.effective} onChange={(e) => setSl({ ...sl, effective: e.target.value })} className="input text-sm" /></Row>
                <Row label="Client told on"><input type="date" max={today()} value={sl.notified} onChange={(e) => setSl({ ...sl, notified: e.target.value })} className="input text-sm" /></Row>
                <div className="col-span-2"><Row label="New account reference"><input value={sl.ref} onChange={(e) => setSl({ ...sl, ref: e.target.value })} className="input text-sm" /></Row></div>
                <div className="col-span-2"><Row label="Note"><textarea rows={2} value={sl.note} onChange={(e) => setSl({ ...sl, note: e.target.value })} className="input text-sm" /></Row></div>
              </div>
              <div className="flex justify-end gap-2">
                <button onClick={() => setSell(false)} className="btn btn-secondary text-sm">Cancel</button>
                <button disabled={!sl.to || saving} onClick={async () => { setSaving(true); setErr(null); try { await reassignDebt(debtId, sl.to!.id, sl.effective, sl.notified, sl.ref, sl.note); setSell(false); setTab("history"); setMsg("Debt moved to the new holder"); changed(); } catch (e) { setErr(e instanceof Error ? e.message : "Could not move"); } finally { setSaving(false); } }} className="btn btn-primary bg-emerald-600 text-sm hover:bg-emerald-700 disabled:opacity-40">Move the debt</button>
              </div>
            </div>
          </div>
        )}
      </aside>
    </div>,
    document.body,
  );
}
