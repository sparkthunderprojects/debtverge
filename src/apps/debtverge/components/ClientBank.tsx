import { useEffect, useRef, useState } from "react";
import { CheckCircle2, Loader2, Landmark } from "lucide-react";
import { portalBankAccept, portalBankGet, portalBankWithdraw, SessionEnded, type PortalBank } from "@/apps/debtverge/lib/client-portal-api";

const dayShort = (d?: string | null) => (d ? new Date(d).toLocaleDateString("en-GB", { day: "numeric", month: "long", year: "numeric" }) : "");
const field = "w-full rounded-lg border border-slate-300 bg-white px-3 py-3 outline-none focus:border-teal-700 focus:ring-2 focus:ring-teal-700/20";

/** Optional: the client agrees to share their bank transactions with their adviser, and can stop at any time. */
export function ClientBank({ session, reload }: { session: string; reload: () => void }) {
  const [s, setS] = useState<PortalBank | null>(null); const [agree, setAgree] = useState(false); const [bank, setBank] = useState("");
  const [busy, setBusy] = useState(false); const [err, setErr] = useState<string | null>(null); const [asking, setAsking] = useState(false);
  const rr = useRef(reload); rr.current = reload;
  const run = async (f: () => Promise<PortalBank>) => {
    setBusy(true); setErr(null);
    try { setS(await f()); setAsking(false); setAgree(false); } catch (e) { if (e instanceof SessionEnded) rr.current(); else setErr(e instanceof Error ? e.message : "That did not work"); }
    setBusy(false);
  };
  useEffect(() => { portalBankGet(session).then(setS).catch((e) => { if (e instanceof SessionEnded) rr.current(); }); }, [session]);
  if (!s) return null;
  const live = s.state === "accepted";
  return (
    <section className="rounded-2xl bg-white p-5 shadow-sm ring-1 ring-slate-200" aria-labelledby="bank-h">
      <h2 id="bank-h" className="flex items-center gap-2 text-lg font-semibold"><Landmark className="h-5 w-5 text-slate-500" /> Share your bank details with us (optional)</h2>
      {live && !asking ? (
        <>
          <p className="mt-2 flex items-center gap-2 text-sm text-emerald-800"><CheckCircle2 className="h-4 w-4" /> You agreed on {dayShort(s.accepted_at)}. This lasts until {dayShort(s.expires_at)} ({s.days_left} days).</p>
          <p className="mt-2 text-sm text-slate-600">Your adviser can use this to check your income and spending, so you send fewer statements.</p>
          <div className="mt-3 flex flex-wrap gap-3">
            <button onClick={() => setAsking(true)} className="rounded-lg border border-slate-300 px-4 py-2.5 text-sm font-medium hover:bg-slate-50">Renew for another 90 days</button>
            <button disabled={busy} onClick={() => void run(() => portalBankWithdraw(session))} className="rounded-lg border border-rose-300 px-4 py-2.5 text-sm font-medium text-rose-800 hover:bg-rose-50">{busy ? "Stopping…" : "Stop sharing"}</button>
          </div>
        </>
      ) : !asking ? (
        <>
          <p className="mt-2 text-sm text-slate-700">{s.state === "expired" ? "Your permission has run out. " : s.state === "withdrawn" ? "You stopped sharing on " + dayShort(s.withdrawn_at) + ". " : ""}If you agree, your adviser can see your bank balances and transactions through your bank's secure open banking service. It saves you sending statements.</p>
          <button onClick={() => setAsking(true)} className="mt-3 rounded-lg bg-teal-800 px-5 py-3 font-medium text-white hover:bg-teal-900">{s.state === "none" ? "Find out more and agree" : "Agree again"}</button>
        </>
      ) : (
        <div className="mt-3">
          <ul className="list-disc space-y-1 pl-5 text-sm text-slate-700">
            <li>We can see your account balances and transactions. We cannot move money or make payments.</li>
            <li>We never see your bank login. You approve it on your own bank's page.</li>
            <li>Your adviser uses it only to check your income and spending for your plan.</li>
            <li>It lasts 90 days. You can stop at any time from this page, and it is your choice whether to share.</li>
          </ul>
          <label htmlFor="bk" className="mt-4 block text-sm font-medium">Which bank? (optional)</label>
          <input id="bk" value={bank} maxLength={80} onChange={(e) => setBank(e.target.value)} className={`${field} mt-1`} />
          <label className="mt-4 flex items-start gap-3 text-sm"><input type="checkbox" checked={agree} onChange={(e) => setAgree(e.target.checked)} className="mt-1 h-5 w-5" /><span>I agree to share my bank balances and transactions with my adviser for 90 days.</span></label>
          {err && <p role="alert" className="mt-3 rounded-lg bg-rose-50 p-3 text-sm text-rose-800">{err}</p>}
          <div className="mt-4 flex gap-3">
            <button disabled={busy || !agree} onClick={() => void run(() => portalBankAccept(session, bank))} className="flex items-center gap-2 rounded-lg bg-teal-800 px-5 py-3 font-medium text-white hover:bg-teal-900 disabled:opacity-50">{busy && <Loader2 className="h-4 w-4 animate-spin" />} I agree</button>
            <button onClick={() => setAsking(false)} className="rounded-lg border border-slate-300 px-5 py-3 font-medium hover:bg-slate-50">Not now</button>
          </div>
        </div>
      )}
    </section>
  );
}
