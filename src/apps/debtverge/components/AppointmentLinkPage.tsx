import { useEffect, useState } from "react";
import { CalendarClock, CheckCircle2, Loader2 } from "lucide-react";
import { appointmentLinkRespond, appointmentLinkView, type AppointmentLinkView } from "@/apps/debtverge/lib/client-portal-api";

const fmtDay = (d: string) => new Date(d).toLocaleDateString("en-GB", { weekday: "long", day: "numeric", month: "long", timeZone: "Europe/London" });
const fmtTime = (d: string) => new Date(d).toLocaleTimeString("en-GB", { hour: "2-digit", minute: "2-digit", timeZone: "Europe/London" });

/** Opened from the reminder email or text. The client confirms the time or asks to change it. No sign-in: the private link is the key. */
export function AppointmentLinkPage({ token }: { token: string }) {
  const [v, setV] = useState<AppointmentLinkView | null>(null); const [err, setErr] = useState<string | null>(null);
  const [asking, setAsking] = useState(false); const [note, setNote] = useState(""); const [busy, setBusy] = useState(false);
  const [done, setDone] = useState<null | "confirm" | "rearrange">(null);
  useEffect(() => { document.title = "Your appointment"; appointmentLinkView(token).then(setV).catch(() => setErr("We could not load this page. Please try again, or call us.")); }, [token]);
  const send = async (action: "confirm" | "rearrange") => {
    setBusy(true); setErr(null);
    try { await appointmentLinkRespond(token, action, note.trim()); setDone(action); }
    catch (e) { setErr(e instanceof Error ? e.message : "That did not work. Please call us."); }
    setBusy(false);
  };
  return (
    <div className="min-h-screen bg-[#f4f6f5] px-4 py-10 text-slate-900">
      <main className="mx-auto max-w-md">
        {!v && !err && <div className="flex justify-center py-24"><Loader2 className="h-6 w-6 animate-spin text-teal-700" /></div>}
        {err && <p role="alert" className="rounded-xl bg-rose-50 p-4 text-sm text-rose-800">{err}</p>}
        {v?.state === "gone" && <section className="rounded-2xl bg-white p-6 shadow-sm ring-1 ring-slate-200"><h1 className="text-xl font-semibold">This link is no longer in use</h1><p className="mt-2 text-sm text-slate-600">The appointment may have passed or been changed. Please call us if you need anything.</p></section>}
        {v?.state === "ok" && v.starts_at && (
          <section className="rounded-2xl bg-white p-6 shadow-sm ring-1 ring-slate-200">
            <p className="text-sm font-semibold text-teal-800">{v.firm ?? "Your adviser"}</p>
            <h1 className="mt-3 flex items-center gap-2 text-xl font-semibold"><CalendarClock className="h-5 w-5 text-teal-800" /> Your {v.visit ? "visit" : "phone call"}</h1>
            <p className="mt-3 text-2xl font-semibold tracking-tight">{fmtDay(v.starts_at)}</p>
            <p className="text-lg">{fmtTime(v.starts_at)}, about {v.minutes} minutes</p>
            {v.adviser_first_name && <p className="mt-1 text-sm text-slate-600">With {v.adviser_first_name}</p>}
            {done === "confirm" || (!done && v.response === "confirmed") ? (
              <p className="mt-5 flex items-center gap-2 rounded-lg bg-teal-50 p-3 text-sm text-teal-900"><CheckCircle2 className="h-4 w-4" /> Thank you, we will speak to you then.</p>
            ) : done === "rearrange" || (!done && v.response === "rearrange") ? (
              <p className="mt-5 rounded-lg bg-slate-100 p-3 text-sm text-slate-700">Thank you. We have your request and will be in touch to agree a new time.</p>
            ) : asking ? (
              <div className="mt-5 space-y-2">
                <label htmlFor="n" className="block text-sm text-slate-700">What would suit you better? (optional)</label>
                <textarea id="n" value={note} onChange={(e) => setNote(e.target.value)} rows={3} maxLength={500} className="w-full rounded-lg border border-slate-300 px-3 py-2 text-sm" />
                <div className="flex gap-2"><button onClick={() => void send("rearrange")} disabled={busy} className="rounded-lg bg-teal-800 px-4 py-2 text-sm font-medium text-white disabled:opacity-50">Ask to change</button><button onClick={() => setAsking(false)} className="rounded-lg border border-slate-300 px-4 py-2 text-sm">Back</button></div>
              </div>
            ) : (
              <div className="mt-5 flex flex-wrap gap-2"><button onClick={() => void send("confirm")} disabled={busy} className="rounded-lg bg-teal-800 px-4 py-2.5 text-sm font-medium text-white disabled:opacity-50">This still suits me</button><button onClick={() => setAsking(true)} className="rounded-lg border border-slate-300 px-4 py-2.5 text-sm font-medium hover:bg-slate-50">I need a different time</button></div>
            )}
          </section>
        )}
        <p className="mt-8 text-center text-xs text-slate-500">If you cannot use this page, just call us.</p>
      </main>
    </div>
  );
}
