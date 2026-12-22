import { useCallback, useEffect, useMemo, useRef, useState } from "react";
import { CalendarClock, CheckCircle2, FileText, Landmark, Loader2, LogOut, MessageSquare, PhoneCall, ShieldCheck, Upload } from "lucide-react";
import {
  loadSession, portalAppointmentAnswer, portalChangeBank, portalDocumentUrl, portalLogin, portalLogout, portalMessage, portalOverview, portalUpload, saveSession, SessionEnded,
  type PortalOverview,
} from "@/apps/debtverge/lib/client-portal-api";
import { ClientBudget } from "@/apps/debtverge/components/ClientBudget";
import { ClientBank } from "@/apps/debtverge/components/ClientBank";

const gbp = (n = 0) => new Intl.NumberFormat("en-GB", { style: "currency", currency: "GBP" }).format(n);
const day = (d?: string | null) => (d ? new Date(d.length <= 10 ? d + "T12:00:00" : d).toLocaleDateString("en-GB", { weekday: "short", day: "numeric", month: "long" }) : "");
const dayShort = (d?: string | null) => (d ? new Date(d.length <= 10 ? d + "T12:00:00" : d).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" }) : "");
const time = (d: string) => new Date(d).toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit" });
const FREQ: Record<string, string> = { monthly: "month", weekly: "week", fortnightly: "fortnight", four_weekly: "4 weeks" };
const CATS = [["bank_statement", "Bank statement"], ["payslip", "Payslip"], ["benefits", "Benefits letter"], ["bill", "Bill or household cost"], ["id", "Proof of identity"], ["other", "Something else"]] as const;
const TOPICS = [["message", "Ask a question"], ["income_change", "My income has changed"], ["spending_change", "My spending has changed"], ["circumstances", "Something else has changed"], ["call_me", "Please call me"]] as const;
const PAY_STATUS: Record<string, [string, string]> = {
  cleared: ["Paid", "text-emerald-700 bg-emerald-50"], paid: ["Paid", "text-emerald-700 bg-emerald-50"], scheduled: ["Coming up", "text-slate-600 bg-slate-100"],
  pending: ["On its way", "text-sky-700 bg-sky-50"], failed: ["Missed", "text-rose-700 bg-rose-50"], missed: ["Missed", "text-rose-700 bg-rose-50"],
};

/** The client's own page: sign in with their private link and date of birth, then see everything about their plan. */
export function ClientPortal({ token }: { token: string }) {
  const [session, setSession] = useState<string | null>(loadSession());
  const [data, setData] = useState<PortalOverview | null>(null);
  const [notice, setNotice] = useState<string | null>(null);

  const refresh = useCallback(async (s: string) => {
    try { setData(await portalOverview(s)); }
    catch (e) { if (e instanceof SessionEnded) { saveSession(null); setSession(null); setData(null); setNotice("For your security you were signed out. Please sign in again."); } }
  }, []);
  useEffect(() => { if (session) void refresh(session); }, [session, refresh]);

  // Sign the client out after 15 minutes with no activity on the page.
  useEffect(() => {
    if (!session) return;
    let t = window.setTimeout(out, 15 * 60 * 1000);
    function out() { void portalLogout(session!); saveSession(null); setSession(null); setData(null); setNotice("You were signed out because the page was left open. Please sign in again."); }
    const reset = () => { window.clearTimeout(t); t = window.setTimeout(out, 15 * 60 * 1000); };
    const evs = ["click", "keydown", "touchstart", "scroll"];
    evs.forEach((e) => window.addEventListener(e, reset, { passive: true }));
    return () => { window.clearTimeout(t); evs.forEach((e) => window.removeEventListener(e, reset)); };
  }, [session]);

  if (!session) return <SignIn token={token} notice={notice} onDone={(s) => { saveSession(s); setNotice(null); setSession(s); }} />;
  if (!data) return <Shell><div className="flex justify-center py-24"><Loader2 className="h-6 w-6 animate-spin text-teal-700" /></div></Shell>;
  return <Home session={session} data={data} reload={() => refresh(session)} onSignOut={() => { void portalLogout(session); saveSession(null); setSession(null); setData(null); }} />;
}

function Shell({ children, firm }: { children: React.ReactNode; firm?: string | null }) {
  return (
    <div className="min-h-screen bg-[#f4f6f5] text-slate-900">
      <div className="mx-auto max-w-2xl px-4 pb-20 pt-6 sm:pt-10">
        <p className="mb-5 text-sm font-semibold text-teal-800">{firm ?? "Your debt plan"}</p>
        {children}
        <p className="mt-10 flex items-center justify-center gap-1.5 text-center text-xs text-slate-500"><ShieldCheck className="h-3.5 w-3.5" /> Private and encrypted. We will never ask for your full card or bank details here.</p>
      </div>
    </div>
  );
}

function SignIn({ token, onDone, notice }: { token: string; onDone: (s: string) => void; notice: string | null }) {
  const [d, setD] = useState(""); const [m, setM] = useState(""); const [y, setY] = useState("");
  const [err, setErr] = useState<string | null>(null); const [busy, setBusy] = useState(false);
  const mRef = useRef<HTMLInputElement>(null); const yRef = useRef<HTMLInputElement>(null);
  const submit = async (e: React.FormEvent) => {
    e.preventDefault(); setErr(null);
    const dd = d.padStart(2, "0"), mm = m.padStart(2, "0");
    if (y.length !== 4 || !/^\d+$/.test(d + m + y) || +mm < 1 || +mm > 12 || +dd < 1 || +dd > 31) { setErr("Enter your date of birth as day, month and year."); return; }
    setBusy(true);
    try {
      const r = await portalLogin(token, `${y}-${mm}-${dd}`);
      if (r.ok) onDone(r.session);
      else if (r.error === "invalid_link") setErr("This link is no longer valid. Please ask your adviser to send you a new one.");
      else if (r.error === "locked") setErr("Too many wrong tries. For your security this link is locked for 30 minutes.");
      else setErr(`That doesn't match our records. You have ${r.attempts_left} ${r.attempts_left === 1 ? "try" : "tries"} left.`);
    } catch { setErr("We couldn't sign you in. Please try again."); }
    setBusy(false);
  };
  const box = "w-full rounded-lg border border-slate-300 bg-white px-3 py-3 text-center text-lg tabular-nums outline-none focus:border-teal-700 focus:ring-2 focus:ring-teal-700/20";
  return (
    <Shell>
      <form onSubmit={submit} className="rounded-2xl bg-white p-6 shadow-sm ring-1 ring-slate-200">
        <h1 className="text-2xl font-semibold tracking-tight">Sign in to your plan</h1>
        <p className="mt-2 text-sm leading-relaxed text-slate-600">To keep your details safe, please confirm your date of birth.</p>
        {notice && <p className="mt-4 rounded-lg bg-amber-50 p-3 text-sm text-amber-900">{notice}</p>}
        <fieldset className="mt-6">
          <legend className="mb-2 text-sm font-medium">Date of birth</legend>
          <div className="grid grid-cols-[1fr_1fr_1.6fr] gap-3">
            <label className="text-xs text-slate-500">Day<input inputMode="numeric" autoComplete="bday-day" maxLength={2} value={d} onChange={(e) => { setD(e.target.value.replace(/\D/g, "")); if (e.target.value.length === 2) mRef.current?.focus(); }} className={box} placeholder="DD" /></label>
            <label className="text-xs text-slate-500">Month<input ref={mRef} inputMode="numeric" autoComplete="bday-month" maxLength={2} value={m} onChange={(e) => { setM(e.target.value.replace(/\D/g, "")); if (e.target.value.length === 2) yRef.current?.focus(); }} className={box} placeholder="MM" /></label>
            <label className="text-xs text-slate-500">Year<input ref={yRef} inputMode="numeric" autoComplete="bday-year" maxLength={4} value={y} onChange={(e) => setY(e.target.value.replace(/\D/g, ""))} className={box} placeholder="YYYY" /></label>
          </div>
        </fieldset>
        {err && <p role="alert" className="mt-4 rounded-lg bg-rose-50 p-3 text-sm text-rose-800">{err}</p>}
        <button disabled={busy} className="mt-6 flex w-full items-center justify-center gap-2 rounded-lg bg-teal-800 px-4 py-3 font-medium text-white hover:bg-teal-900 disabled:opacity-60">
          {busy && <Loader2 className="h-4 w-4 animate-spin" />} Sign in
        </button>
      </form>
    </Shell>
  );
}

type Tab = "home" | "payments" | "debts" | "budget" | "documents" | "messages";

function Home({ session, data, reload, onSignOut }: { session: string; data: PortalOverview; reload: () => void; onSignOut: () => void }) {
  const [tab, setTab] = useState<Tab>("home");
  const pct = data.total_debt > 0 ? Math.min(100, Math.round((data.paid_to_date / data.total_debt) * 100)) : 0;
  const unread = data.messages.filter((m) => m.direction === "from_adviser").length;
  const tabs: [Tab, string][] = [["home", "Overview"], ["payments", "Payments"], ["debts", "Your debts"], ["budget", "My budget"], ["documents", "Documents"], ["messages", unread ? `Messages (${unread})` : "Messages"]];
  return (
    <Shell firm={data.firm}>
      <div className="flex items-start justify-between gap-3">
        <div>
          <h1 className="text-3xl font-semibold tracking-tight">Hello, {data.first_name}</h1>
          <p className="mt-1 text-sm text-slate-600">Reference {data.reference}{data.adviser_first_name ? ` · Your adviser is ${data.adviser_first_name}` : ""}</p>
        </div>
        <button onClick={onSignOut} className="flex shrink-0 items-center gap-1.5 rounded-lg px-3 py-2 text-sm text-slate-600 hover:bg-white"><LogOut className="h-4 w-4" /> Sign out</button>
      </div>
      <nav className="-mx-4 mt-6 overflow-x-auto px-4" aria-label="Sections">
        <div className="flex gap-1 border-b border-slate-300">
          {tabs.map(([k, l]) => (
            <button key={k} onClick={() => setTab(k)} aria-current={tab === k} className={`whitespace-nowrap border-b-2 px-3 py-2.5 text-sm font-medium ${tab === k ? "border-teal-800 text-teal-900" : "border-transparent text-slate-600 hover:text-slate-900"}`}>{l}</button>
          ))}
        </div>
      </nav>
      <div className="mt-6 space-y-5">
        {tab === "home" && <Overview data={data} pct={pct} go={setTab} session={session} reload={reload} />}
        {tab === "payments" && <Payments data={data} session={session} />}
        {tab === "debts" && <Debts data={data} />}
        {tab === "budget" && <ClientBudget session={session} reload={reload} />}
        {tab === "documents" && <Documents data={data} session={session} reload={reload} />}
        {tab === "messages" && <Messages data={data} session={session} reload={reload} />}
      </div>
    </Shell>
  );
}

const Card = ({ children, className = "" }: { children: React.ReactNode; className?: string }) => <section className={`rounded-2xl bg-white p-5 shadow-sm ring-1 ring-slate-200 ${className}`}>{children}</section>;

function AppointmentAnswer({ appt, session, reload }: { appt: PortalOverview["appointments"][number]; session: string; reload: () => void }) {
  const [asking, setAsking] = useState(false); const [note, setNote] = useState(""); const [busy, setBusy] = useState(false); const [err, setErr] = useState<string | null>(null);
  const send = async (action: "confirm" | "rearrange") => {
    setBusy(true); setErr(null);
    try { await portalAppointmentAnswer(session, appt.id, action, note.trim()); setAsking(false); setNote(""); reload(); }
    catch (e) { if (e instanceof SessionEnded) { reload(); return; } setErr(e instanceof Error ? e.message : "That did not work"); }
    setBusy(false);
  };
  if (appt.response === "confirmed") return <p className="mt-2 text-sm text-teal-800">Thank you, you have confirmed this.</p>;
  if (appt.response === "rearrange") return <p className="mt-2 text-sm text-slate-700">You asked to change this time. We will be in touch to agree a new one.</p>;
  return (
    <div className="mt-3">
      {asking ? (
        <div className="space-y-2">
          <label htmlFor="appt-note" className="block text-sm text-slate-700">What would suit you better? (optional)</label>
          <textarea id="appt-note" value={note} onChange={(e) => setNote(e.target.value)} rows={2} maxLength={500} className="w-full rounded-lg border border-slate-300 px-3 py-2 text-sm" />
          <div className="flex gap-2"><button onClick={() => void send("rearrange")} disabled={busy} className="rounded-lg bg-teal-800 px-4 py-2 text-sm font-medium text-white disabled:opacity-50">Ask to change</button><button onClick={() => setAsking(false)} className="rounded-lg border border-slate-300 px-4 py-2 text-sm">Back</button></div>
        </div>
      ) : (
        <div className="flex flex-wrap gap-2"><button onClick={() => void send("confirm")} disabled={busy} className="rounded-lg bg-teal-800 px-4 py-2 text-sm font-medium text-white disabled:opacity-50">This still suits me</button><button onClick={() => setAsking(true)} className="rounded-lg border border-slate-300 px-4 py-2 text-sm font-medium hover:bg-slate-50">I need a different time</button></div>
      )}
      {err && <p role="alert" className="mt-2 text-sm text-rose-700">{err}</p>}
    </div>
  );
}

function Overview({ data, pct, go, session, reload }: { data: PortalOverview; pct: number; go: (t: Tab) => void; session: string; reload: () => void }) {
  const next = data.appointments[0];
  return (
    <>
      {data.breathing_space && (
        <Card className="!bg-sky-50 !ring-sky-200">
          <p className="font-medium text-sky-900">You have Breathing Space</p>
          <p className="mt-1 text-sm leading-relaxed text-sky-900/80">Your creditors cannot chase you or add interest and charges {data.breathing_space.ends_on ? `until ${day(data.breathing_space.ends_on)}` : "while it lasts"}. Talk to your adviser about what happens when it ends.</p>
        </Card>
      )}
      <Card>
        <p className="text-sm text-slate-600">Paid towards your debts</p>
        <p className="mt-1 text-4xl font-semibold tabular-nums tracking-tight">{gbp(data.paid_to_date)}</p>
        <div className="mt-4 h-3 overflow-hidden rounded-full bg-slate-200" role="progressbar" aria-valuenow={pct} aria-valuemin={0} aria-valuemax={100} aria-label="Progress"><div className="h-full rounded-full bg-teal-700" style={{ width: `${pct}%` }} /></div>
        <div className="mt-2 flex justify-between text-sm text-slate-600"><span>{pct}% of {gbp(data.total_debt)}</span><span>{gbp(data.remaining)} still to pay</span></div>
      </Card>
      <Card>
        <h2 className="text-sm font-medium text-slate-600">Your next payment</h2>
        {data.monthly_payment ? (
          <>
            <p className="mt-1 text-3xl font-semibold tabular-nums">{gbp(data.monthly_payment)}</p>
            <p className="mt-1 text-sm text-slate-600">{data.next_due ? `Due ${day(data.next_due)}` : `Every ${FREQ[data.frequency ?? "monthly"] ?? "month"}`}{data.direct_debit === "active" || data.direct_debit === "submitted" ? " · taken by Direct Debit" : ""}</p>
          </>
        ) : <p className="mt-1 text-sm text-slate-600">Your payment plan is still being set up.</p>}
        <ChangeBank session={session} />
      </Card>
      {(next || data.review_in_progress) && (
        <Card>
          <h2 className="flex items-center gap-2 text-sm font-medium text-slate-600"><CalendarClock className="h-4 w-4" /> Coming up</h2>
          {next && <div className="mt-2"><p className="font-medium">{next.what}</p><p className="text-sm text-slate-600">{day(next.starts_at)} at {time(next.starts_at)}, about {next.minutes} minutes</p><AppointmentAnswer appt={next} session={session} reload={reload} /></div>}
          {data.review_in_progress === "call" && <p className="mt-3 rounded-lg bg-amber-50 p-3 text-sm text-amber-900">Your yearly review shows we may be able to talk about your payment. We will phone you to go through it. Nothing changes until you agree.</p>}
          {data.review_in_progress === "working" && <p className="mt-3 text-sm text-slate-600">Your adviser is going through your yearly review.</p>}
        </Card>
      )}
      <Card>
        <h2 className="text-sm font-medium text-slate-600">Need to tell us something?</h2>
        <div className="mt-3 grid gap-2 sm:grid-cols-3">
          <button onClick={() => go("documents")} className="flex items-center gap-2 rounded-lg border border-slate-300 px-3 py-3 text-left text-sm font-medium hover:bg-slate-50"><Upload className="h-4 w-4 text-teal-800" /> Send a document</button>
          <button onClick={() => go("messages")} className="flex items-center gap-2 rounded-lg border border-slate-300 px-3 py-3 text-left text-sm font-medium hover:bg-slate-50"><MessageSquare className="h-4 w-4 text-teal-800" /> Send a message</button>
          <button onClick={() => go("messages")} className="flex items-center gap-2 rounded-lg border border-slate-300 px-3 py-3 text-left text-sm font-medium hover:bg-slate-50"><PhoneCall className="h-4 w-4 text-teal-800" /> Ask for a call</button>
        </div>
      </Card>
    </>
  );
}

function ChangeBank({ session }: { session: string }) {
  const [busy, setBusy] = useState(false); const [err, setErr] = useState<string | null>(null);
  const go = async () => {
    setBusy(true); setErr(null);
    try { window.location.href = await portalChangeBank(session); }
    catch (e) { setErr(e instanceof Error ? e.message : "Something went wrong"); setBusy(false); }
  };
  return (
    <div className="mt-4 border-t border-slate-200 pt-4">
      <button onClick={go} disabled={busy} className="flex items-center gap-2 text-sm font-medium text-teal-800 hover:underline disabled:opacity-60">{busy ? <Loader2 className="h-4 w-4 animate-spin" /> : <Landmark className="h-4 w-4" />} Change the bank account my payment comes from</button>
      <p className="mt-1 text-xs text-slate-500">You will be taken to your bank's secure page. We never see your bank or card details. To update a debit card, phone us and we will send you a secure link.</p>
      {err && <p role="alert" className="mt-2 text-sm text-rose-700">{err}</p>}
    </div>
  );
}

function Payments({ data }: { data: PortalOverview; session: string }) {
  const rows = data.payments;
  return (
    <Card>
      <h2 className="text-lg font-semibold">Payment history</h2>
      {rows.length === 0 ? <p className="mt-3 text-sm text-slate-600">No payments yet. They will appear here.</p> : (
        <ul className="mt-3 divide-y divide-slate-200">
          {rows.map((p, i) => {
            const [label, cls] = PAY_STATUS[p.status] ?? [p.status, "text-slate-600 bg-slate-100"];
            return (
              <li key={i} className="flex items-center justify-between gap-3 py-3">
                <div><p className="font-medium tabular-nums">{gbp(p.amount_paid > 0 ? p.amount_paid : p.amount_due)}</p><p className="text-sm text-slate-600">{dayShort(p.cleared_date ?? p.due_date)}</p></div>
                <span className={`rounded-full px-2.5 py-1 text-xs font-medium ${cls}`}>{label}</span>
              </li>
            );
          })}
        </ul>
      )}
      <p className="mt-4 text-xs text-slate-500">If a payment looks wrong, send us a message and we will check it.</p>
    </Card>
  );
}

function Debts({ data }: { data: PortalOverview }) {
  const label: Record<string, string> = { active: "Being paid", proposal_sent: "We have written to them", accepted: "Agreed", rejected: "Being discussed", disputed: "Being checked", settled: "Settled" };
  return (
    <Card>
      <h2 className="text-lg font-semibold">Who you owe</h2>
      <p className="mt-1 text-sm text-slate-600">What you owe now and the share of your payment each one gets.</p>
      <ul className="mt-3 divide-y divide-slate-200">
        {data.creditors.map((c, i) => (
          <li key={i} className="py-3">
            <div className="flex items-baseline justify-between gap-3"><p className="font-medium">{c.name}</p><p className="font-semibold tabular-nums">{gbp(c.balance)}</p></div>
            <p className="mt-0.5 text-sm text-slate-600">{label[c.status] ?? "Being paid"}{c.ref_end ? ` · account ending ${c.ref_end}` : ""}{c.monthly_share ? ` · ${gbp(c.monthly_share)} a month` : ""}</p>
            {c.sold_from && <p className="mt-0.5 text-xs text-slate-500">Bought from {c.sold_from}</p>}
          </li>
        ))}
        {data.creditors.length === 0 && <li className="py-3 text-sm text-slate-600">Your debts will be listed here.</li>}
      </ul>
    </Card>
  );
}

function Documents({ data, session, reload }: { data: PortalOverview; session: string; reload: () => void }) {
  const [cat, setCat] = useState<string>("bank_statement"); const [busy, setBusy] = useState(false); const [msg, setMsg] = useState<{ ok: boolean; t: string } | null>(null);
  const inp = useRef<HTMLInputElement>(null);
  const send = async (files: FileList | null) => {
    if (!files?.length) return;
    setBusy(true); setMsg(null);
    let n = 0;
    try { for (const f of Array.from(files)) { await portalUpload(session, cat, f); n++; } setMsg({ ok: true, t: `Thank you. We have received ${n === 1 ? "your file" : `${n} files`} and your adviser will look at ${n === 1 ? "it" : "them"}.` }); reload(); }
    catch (e) { if (e instanceof SessionEnded) { reload(); return; } setMsg({ ok: false, t: (e instanceof Error ? e.message : "That did not work") + (n ? ` (${n} sent before the problem.)` : "") }); }
    setBusy(false); if (inp.current) inp.current.value = "";
  };
  const open = async (id: string) => { try { window.open(await portalDocumentUrl(session, id), "_blank", "noopener"); } catch (e) { if (e instanceof SessionEnded) reload(); else setMsg({ ok: false, t: e instanceof Error ? e.message : "Could not open it" }); } };
  return (
    <>
      <ClientBank session={session} reload={reload} />
      <Card>
        <h2 className="text-lg font-semibold">Send us a document</h2>
        <p className="mt-1 text-sm text-slate-600">For example your latest bank statements or payslips. You can take a photo with your phone.</p>
        <label className="mt-4 block text-sm font-medium" htmlFor="cat">What is it?</label>
        <select id="cat" value={cat} onChange={(e) => setCat(e.target.value)} className="mt-1 w-full rounded-lg border border-slate-300 bg-white px-3 py-3">
          {CATS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}
        </select>
        <input ref={inp} type="file" multiple accept="application/pdf,image/png,image/jpeg,image/webp,text/csv,text/plain" className="sr-only" id="pfile" onChange={(e) => void send(e.target.files)} />
        <label htmlFor="pfile" className={`mt-4 flex cursor-pointer items-center justify-center gap-2 rounded-lg bg-teal-800 px-4 py-3 font-medium text-white hover:bg-teal-900 ${busy ? "pointer-events-none opacity-60" : ""}`}>
          {busy ? <Loader2 className="h-4 w-4 animate-spin" /> : <Upload className="h-4 w-4" />} {busy ? "Sending…" : "Choose files to send"}
        </label>
        <p className="mt-2 text-xs text-slate-500">PDF, JPG, PNG or CSV, up to 8 MB each.</p>
        {msg && <p role="status" className={`mt-3 rounded-lg p-3 text-sm ${msg.ok ? "bg-emerald-50 text-emerald-900" : "bg-rose-50 text-rose-800"}`}>{msg.t}</p>}
        {data.uploads.length > 0 && (
          <ul className="mt-5 divide-y divide-slate-200 border-t border-slate-200">
            {data.uploads.map((u, i) => (
              <li key={i} className="flex items-center justify-between gap-3 py-2.5 text-sm"><span className="min-w-0 truncate">{u.name}<span className="block text-xs text-slate-500">{dayShort(u.uploaded_at)}</span></span>
                <span className={`shrink-0 text-xs ${u.seen ? "text-emerald-700" : "text-slate-500"}`}>{u.seen ? <span className="inline-flex items-center gap-1"><CheckCircle2 className="h-3.5 w-3.5" /> Seen by your adviser</span> : "Received"}</span></li>
            ))}
          </ul>
        )}
      </Card>
      <Card>
        <h2 className="text-lg font-semibold">Letters and documents from us</h2>
        {data.documents.length === 0 ? <p className="mt-3 text-sm text-slate-600">Nothing has been shared with you yet.</p> : (
          <ul className="mt-3 divide-y divide-slate-200">
            {data.documents.map((d) => (
              <li key={d.id}><button onClick={() => void open(d.id)} className="flex w-full items-center gap-3 py-3 text-left hover:text-teal-800"><FileText className="h-5 w-5 shrink-0 text-slate-500" /><span className="min-w-0 flex-1 truncate font-medium">{d.name}</span><span className="text-xs text-slate-500">{dayShort(d.created_at)}</span></button></li>
            ))}
          </ul>
        )}
      </Card>
    </>
  );
}

function Messages({ data, session, reload }: { data: PortalOverview; session: string; reload: () => void }) {
  const [kind, setKind] = useState<string>("message"); const [body, setBody] = useState(""); const [busy, setBusy] = useState(false); const [err, setErr] = useState<string | null>(null); const [sent, setSent] = useState(false);
  const hint = useMemo(() => ({ income_change: "Tell us what changed, and from when.", spending_change: "Tell us what is costing you more or less, and from when.", circumstances: "Tell us what has happened.", call_me: "Tell us the best time to ring and what it is about.", message: "" } as Record<string, string>)[kind], [kind]);
  const submit = async (e: React.FormEvent) => {
    e.preventDefault(); setBusy(true); setErr(null); setSent(false);
    try { await portalMessage(session, kind, body); setBody(""); setSent(true); reload(); }
    catch (x) { if (x instanceof SessionEnded) { reload(); return; } setErr(x instanceof Error ? x.message : "Could not send"); }
    setBusy(false);
  };
  return (
    <>
      <Card>
        <form onSubmit={submit}>
          <h2 className="text-lg font-semibold">Message your adviser</h2>
          <label htmlFor="topic" className="mt-3 block text-sm font-medium">What is it about?</label>
          <select id="topic" value={kind} onChange={(e) => setKind(e.target.value)} className="mt-1 w-full rounded-lg border border-slate-300 bg-white px-3 py-3">{TOPICS.map(([k, l]) => <option key={k} value={k}>{l}</option>)}</select>
          {hint && <p className="mt-2 text-sm text-slate-600">{hint}</p>}
          <label htmlFor="msg" className="sr-only">Your message</label>
          <textarea id="msg" value={body} onChange={(e) => setBody(e.target.value)} rows={4} maxLength={3000} className="mt-2 w-full rounded-lg border border-slate-300 px-3 py-3" placeholder="Write your message here" />
          <p className="mt-1 text-xs text-slate-500">We usually reply within 2 working days. If you are in urgent difficulty, please phone us.</p>
          {err && <p role="alert" className="mt-3 rounded-lg bg-rose-50 p-3 text-sm text-rose-800">{err}</p>}
          {sent && <p role="status" className="mt-3 rounded-lg bg-emerald-50 p-3 text-sm text-emerald-900">Sent. Your adviser has been told.</p>}
          <button disabled={busy || body.trim().length < 2} className="mt-3 flex items-center gap-2 rounded-lg bg-teal-800 px-5 py-3 font-medium text-white hover:bg-teal-900 disabled:opacity-50">{busy && <Loader2 className="h-4 w-4 animate-spin" />} Send message</button>
        </form>
      </Card>
      {data.messages.length > 0 && (
        <Card>
          <h2 className="text-lg font-semibold">Your messages</h2>
          <ul className="mt-3 space-y-3">
            {data.messages.map((m, i) => (
              <li key={i} className={`rounded-xl p-3 text-sm ${m.direction === "from_adviser" ? "bg-teal-50 text-teal-950" : "bg-slate-100"}`}>
                <p className="mb-1 text-xs font-medium text-slate-600">{m.direction === "from_adviser" ? "Your adviser" : "You"} · {dayShort(m.created_at)}</p>
                <p className="whitespace-pre-wrap leading-relaxed">{m.body}</p>
              </li>
            ))}
          </ul>
        </Card>
      )}
    </>
  );
}
