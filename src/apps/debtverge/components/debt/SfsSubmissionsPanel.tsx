import { useCallback, useEffect, useState } from "react";
import { CheckCircle2, ClipboardCheck, Loader2, Undo2 } from "lucide-react";
import { supabase } from "@/core/supabase";
import { announceDiaryChanged } from "@/apps/debtverge/lib/appointment-hooks";

interface Totals { income: number; essential: number; discretionary: number; priority: number; left: number; client_left?: number }
interface SubRow { id: string; status: "draft" | "submitted" | "accepted"; year: number; submitted_at: string | null; accepted_at: string | null; superseded: boolean; totals: Totals; lines: number }
interface Line { id: string; section: string; category: string; item: string; amount: number; frequency: string; monthly: number; adviser_monthly: number | null; adviser_reason: string | null }
interface Detail { id: string; status: string; year: number; adults: number; children: number; employment: string | null; client_note: string | null; submitted_at: string | null; review_note: string | null; totals: Totals; current_totals: Totals; lines: Line[] }
const gbp = (n = 0) => new Intl.NumberFormat("en-GB", { style: "currency", currency: "GBP" }).format(n);
const when = (d: string | null) => (d ? new Date(d).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" }) : "");
const CAT: [string, string][] = [["income", "Income"], ["essential_expense", "Essential spending"], ["discretionary_expense", "Other spending"], ["debt_repayment", "Priority arrears"]];
const FREQ: Record<string, string> = { weekly: "week", fortnightly: "2 weeks", four_weekly: "4 weeks", monthly: "month", quarterly: "3 months", annual: "year" };

async function call<T>(fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.rpc(fn, args);
  if (error) throw new Error(error.message);
  return data as T;
}

/** Budget forms the client filled in through their portal: the adviser checks them offline, adjusts figures, then accepts or sends back. */
export function SfsSubmissionsPanel({ caseId, onChanged }: { caseId: string; onChanged?: () => void }) {
  const [subs, setSubs] = useState<SubRow[]>([]);
  const [openId, setOpenId] = useState<string | null>(null);
  const [d, setD] = useState<Detail | null>(null);
  const [note, setNote] = useState("");
  const [edit, setEdit] = useState<{ id: string; v: string; why: string } | null>(null);
  const [busy, setBusy] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [ok, setOk] = useState<string | null>(null);

  const load = useCallback(async () => {
    try { const s = await call<SubRow[]>("dv_sfs_subs", { p_case: caseId }); setSubs(s); setOpenId((cur) => cur ?? s.find((x) => x.status === "submitted")?.id ?? null); }
    catch (e) { setErr(e instanceof Error ? e.message : "Could not load budget forms"); }
  }, [caseId]);
  useEffect(() => { setOpenId(null); setD(null); setErr(null); setOk(null); void load(); }, [load]);
  const loadDetail = useCallback(async (id: string) => { try { setD(await call<Detail>("dv_sfs_sub_get", { p_id: id })); } catch (e) { setErr(e instanceof Error ? e.message : "Could not open the form"); } }, []);
  useEffect(() => { if (openId) void loadDetail(openId); else setD(null); }, [openId, loadDetail]);

  const run = async (key: string, f: () => Promise<void>) => { setBusy(key); setErr(null); setOk(null); try { await f(); await load(); if (openId) await loadDetail(openId); announceDiaryChanged(); onChanged?.(); } catch (e) { setErr(e instanceof Error ? e.message : "That did not work"); } setBusy(null); };
  const adjust = (l: Line, v: number | null, why: string) => run("adj", async () => { await call("dv_sfs_line_adjust", { p_line: l.id, p_monthly: v, p_reason: why }); setEdit(null); });
  const accept = () => run("accept", async () => { const r = await call<{ entries: number }>("dv_sfs_accept", { p_id: openId, p_note: note }); setNote(""); setOk(`Accepted. The SFS now has ${r.entries} lines from the client's form. The old SFS is kept in the history.`); });
  const back = () => run("back", async () => { await call("dv_sfs_return", { p_id: openId, p_note: note }); setNote(""); setOpenId(null); setOk("Sent back to the client with your note."); });

  if (subs.length === 0 && !err) return null;
  const waiting = d?.status === "submitted";

  return (
    <section className="panel space-y-3 p-4" aria-label="Budget forms from the client portal">
      <div className="flex items-center gap-2"><ClipboardCheck className="h-4 w-4 text-brand-600" /><h3 className="text-sm font-semibold">Budget forms from the client</h3></div>
      {err && <p role="alert" className="rounded-lg bg-rose-50 px-3 py-2 text-sm text-rose-700 dark:bg-rose-500/20 dark:text-rose-300">{err}</p>}
      {ok && <p role="status" className="rounded-lg bg-emerald-50 px-3 py-2 text-sm text-emerald-800 dark:bg-emerald-500/20 dark:text-emerald-300">{ok}</p>}
      <ul className="divide-y divide-slate-200 dark:divide-slate-700">
        {subs.map((s) => (
          <li key={s.id}>
            <button onClick={() => s.status !== "draft" && setOpenId(openId === s.id ? null : s.id)} className="flex w-full items-center justify-between gap-3 py-2 text-left text-sm">
              <span>{s.status === "submitted" ? <b>Waiting for your check</b> : s.status === "accepted" ? (s.superseded ? "Accepted (replaced since)" : "Accepted") : "Client is still filling it in"} <span className="text-slate-500">· {s.status === "accepted" ? when(s.accepted_at) : s.status === "submitted" ? `sent ${when(s.submitted_at)}` : "draft"}</span></span>
              {s.status !== "draft" && <span className="tabular-nums text-slate-600">left over {gbp(s.totals.left)}</span>}
            </button>
          </li>
        ))}
      </ul>

      {d && openId && (
        <div className="space-y-3">
          <p className="text-sm text-slate-600">{d.adults} adult{d.adults === 1 ? "" : "s"}, {d.children} child{d.children === 1 ? "" : "ren"}{d.employment ? `, ${d.employment.replace(/_/g, " ")}` : ""}.</p>
          {d.client_note && <p className="rounded-lg bg-slate-100 p-3 text-sm dark:bg-slate-800"><b>Client says: </b>{d.client_note}</p>}
          <div className="grid grid-cols-3 gap-2 text-sm tabular-nums">
            {[["Current SFS", d.current_totals], ["Client's form", { ...d.totals, left: d.totals.client_left ?? d.totals.left }], ["After your changes", d.totals]].map(([t, v]) => (
              <div key={t as string} className="rounded-lg bg-slate-50 p-2 dark:bg-slate-800"><p className="text-xs text-slate-500">{t as string}</p>
                <p>In {gbp((v as Totals).income)}</p><p>Out {gbp((v as Totals).essential + (v as Totals).discretionary + (v as Totals).priority)}</p><p className="font-semibold">Left {gbp((v as Totals).left)}</p></div>
            ))}
          </div>
          {CAT.map(([c, title]) => {
            const ls = d.lines.filter((l) => l.category === c);
            if (!ls.length) return null;
            return (
              <div key={c}>
                <p className="text-xs font-semibold text-slate-500">{title}</p>
                <ul className="mt-1 divide-y divide-slate-100 text-sm dark:divide-slate-800">
                  {ls.map((l) => (
                    <li key={l.id} className="py-1.5">
                      <div className="flex flex-wrap items-center justify-between gap-2">
                        <span>{l.item}<span className="ml-2 text-xs text-slate-500">{gbp(l.amount)} every {FREQ[l.frequency]}</span></span>
                        <span className="flex items-center gap-2 tabular-nums">
                          {l.adviser_monthly != null ? <><s className="text-slate-400">{gbp(l.monthly)}</s> <b>{gbp(l.adviser_monthly)}</b></> : gbp(l.monthly)}<span className="text-xs text-slate-500">a month</span>
                          {waiting && <button onClick={() => setEdit({ id: l.id, v: String(l.adviser_monthly ?? l.monthly), why: l.adviser_reason ?? "" })} className="text-xs text-brand-600 hover:underline">Change</button>}
                        </span>
                      </div>
                      {l.adviser_reason && <p className="text-xs text-amber-700 dark:text-amber-400">You changed this: {l.adviser_reason}</p>}
                      {edit?.id === l.id && (
                        <div className="mt-2 flex flex-wrap items-center gap-2">
                          <input type="number" min={0} step="0.01" value={edit.v} onChange={(e) => setEdit({ ...edit, v: e.target.value })} aria-label="Monthly amount" className="input w-28 text-sm" />
                          <input value={edit.why} onChange={(e) => setEdit({ ...edit, why: e.target.value })} placeholder="Why (for example: payslip shows…)" aria-label="Reason" className="input min-w-[200px] flex-1 text-sm" />
                          <button disabled={busy === "adj"} onClick={() => void adjust(l, Number(edit.v), edit.why)} className="btn-primary text-sm">Save</button>
                          {l.adviser_monthly != null && <button onClick={() => void adjust(l, null, "")} className="btn-secondary text-sm">Use client's figure</button>}
                          <button onClick={() => setEdit(null)} className="btn-secondary text-sm">Cancel</button>
                        </div>
                      )}
                    </li>
                  ))}
                </ul>
              </div>
            );
          })}
          {waiting ? (
            <div className="space-y-2 border-t border-slate-200 pt-3 dark:border-slate-700">
              <label className="text-sm font-medium" htmlFor="sfsnote">Your note (what you checked, or what the client needs to fix)</label>
              <textarea id="sfsnote" value={note} onChange={(e) => setNote(e.target.value)} rows={2} maxLength={1500} className="input w-full text-sm" />
              <div className="flex flex-wrap gap-2">
                <button disabled={!!busy || note.trim().length < 5} onClick={() => void accept()} className="btn-primary flex items-center gap-2 text-sm">{busy === "accept" ? <Loader2 className="h-4 w-4 animate-spin" /> : <CheckCircle2 className="h-4 w-4" />} Accept and update the SFS</button>
                <button disabled={!!busy || note.trim().length < 5} onClick={() => void back()} className="btn-secondary flex items-center gap-2 text-sm">{busy === "back" ? <Loader2 className="h-4 w-4 animate-spin" /> : <Undo2 className="h-4 w-4" />} Send back to client</button>
              </div>
              <p className="text-xs text-slate-500">Accepting replaces the current SFS lines with these figures. The old lines are kept in the history, and the client is told.</p>
            </div>
          ) : d.review_note && <p className="text-sm text-slate-600"><b>Your note: </b>{d.review_note}</p>}
        </div>
      )}
    </section>
  );
}
