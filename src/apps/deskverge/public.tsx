import { useEffect, useState } from "react";

/** The public request form. The form's key in the address is the only thing identifying it. */
async function call(body: Record<string, unknown>): Promise<{ ok: boolean; status: number; data: Record<string, unknown> }> {
  const base = import.meta.env.VITE_SUPABASE_URL as string;
  const key = import.meta.env.VITE_SUPABASE_ANON_KEY as string;
  try {
    const res = await fetch(`${base}/functions/v1/desk-intake`, {
      method: "POST",
      headers: { "Content-Type": "application/json", apikey: key, Authorization: `Bearer ${key}` },
      body: JSON.stringify(body),
    });
    return { ok: res.ok, status: res.status, data: await res.json().catch(() => ({})) };
  } catch {
    return { ok: false, status: 0, data: { error: "We couldn't reach the service. Check your connection and try again." } };
  }
}

export function HelpFormRoute({ token }: { token: string }) {
  const [info, setInfo] = useState<{ name: string; firm: string } | null>(null);
  const [missing, setMissing] = useState(false);
  const [f, setF] = useState({ name: "", email: "", subject: "", message: "", website: "" });
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [done, setDone] = useState<string | null>(null);

  useEffect(() => {
    void call({ action: "info", key: token }).then((r) => { if (r.ok) setInfo(r.data as { name: string; firm: string }); else setMissing(true); });
  }, [token]);

  const submit = async (e: React.FormEvent) => {
    e.preventDefault(); setBusy(true); setErr(null);
    const r = await call({ action: "submit", key: token, ...f });
    setBusy(false);
    if (r.ok) setDone(String(r.data.message ?? "Thank you. We have your message.")); else setErr(String(r.data.error ?? "Something went wrong. Please try again."));
  };

  return (
    <div className="flex min-h-screen items-start justify-center bg-slate-50 p-4 sm:p-8">
      <div className="panel w-full max-w-lg !p-6">
        {missing ? (
          <>
            <h1 className="text-lg font-semibold text-slate-900">This form is not available</h1>
            <p className="mt-2 text-sm text-slate-600">The link may be wrong, or the form has been closed. Please contact the organisation directly.</p>
          </>
        ) : !info ? (
          <p className="text-sm text-slate-500" role="status">Loading</p>
        ) : done ? (
          <>
            <h1 className="text-lg font-semibold text-slate-900">Request sent</h1>
            <p className="mt-2 text-sm text-slate-600">{done}</p>
          </>
        ) : (
          <form onSubmit={submit} className="space-y-3">
            <div>
              <h1 className="text-lg font-semibold text-slate-900">{info.name}</h1>
              <p className="text-sm text-slate-500">{info.firm}</p>
            </div>
            <div><label className="label" htmlFor="h-name">Your name</label><input id="h-name" required maxLength={120} className="input" value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /></div>
            <div><label className="label" htmlFor="h-email">Your email</label><input id="h-email" required type="email" maxLength={254} className="input" value={f.email} onChange={(e) => setF({ ...f, email: e.target.value })} /></div>
            <div><label className="label" htmlFor="h-sub">Subject</label><input id="h-sub" required maxLength={200} className="input" value={f.subject} onChange={(e) => setF({ ...f, subject: e.target.value })} /></div>
            <div><label className="label" htmlFor="h-msg">How can we help</label><textarea id="h-msg" required maxLength={10000} className="input min-h-[140px]" value={f.message} onChange={(e) => setF({ ...f, message: e.target.value })} /></div>
            <div aria-hidden="true" style={{ position: "absolute", left: "-9999px" }}>
              <label>Leave this empty<input tabIndex={-1} autoComplete="off" value={f.website} onChange={(e) => setF({ ...f, website: e.target.value })} /></label>
            </div>
            {err && <p className="text-sm text-rose-600" role="alert">{err}</p>}
            <button className="btn-primary w-full" disabled={busy}>{busy ? "Sending" : "Send request"}</button>
          </form>
        )}
      </div>
    </div>
  );
}
