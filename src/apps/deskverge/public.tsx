import { useEffect, useState } from "react";

/** The public request form. The form's key in the address is the only thing identifying it. */
async function call(body: Record<string, unknown>, fn = "desk-intake"): Promise<{ ok: boolean; status: number; data: Record<string, unknown> }> {
  const base = import.meta.env.VITE_SUPABASE_URL as string;
  const key = import.meta.env.VITE_SUPABASE_ANON_KEY as string;
  try {
    const res = await fetch(`${base}/functions/v1/${fn}`, {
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

// ---------- help centre and customer ticket page ----------
interface PArticle { title: string; slug: string; snippet?: string }
interface PHome { brand: string; color?: string; css?: string; chat?: boolean; intro: string; categories: { id: string; name: string; description: string | null; articles: PArticle[] }[]; uncategorised: PArticle[] }
const portal = (body: Record<string, unknown>) => call(body, "desk-portal");
async function uploadFile(token: string, file: File): Promise<string | null> {
  const fd = new FormData(); fd.append("token", token); fd.append("file", file);
  try {
    const res = await fetch(`${import.meta.env.VITE_SUPABASE_URL as string}/functions/v1/desk-upload`, {
      method: "POST", headers: { apikey: import.meta.env.VITE_SUPABASE_ANON_KEY as string }, body: fd });
    if (res.ok) return null;
    const d = await res.json().catch(() => ({}));
    return String((d as { error?: string }).error ?? "The file could not be sent. Please try again.");
  } catch { return "The file could not be sent. Check your connection and try again."; }
}

function Shell({ brand, color, css, children, wide }: { brand?: string; color?: string; css?: string; children: React.ReactNode; wide?: boolean }) {
  const accent = color && /^#[0-9a-fA-F]{6}$/.test(color) ? color : undefined;
  return (
    <div className="dv-brand min-h-screen bg-slate-50" style={accent ? ({ "--accent": accent } as React.CSSProperties) : undefined}>
      {css ? <style>{css}</style> : null}
      <header className="border-b border-slate-200 bg-white px-4 py-4" style={accent ? { borderTop: `4px solid ${accent}` } : undefined}><div className={`mx-auto ${wide ? "max-w-3xl" : "max-w-xl"}`}><p className="text-base font-semibold text-slate-900">{brand ?? "Help"}</p></div></header>
      <main className={`mx-auto p-4 sm:py-8 ${wide ? "max-w-3xl" : "max-w-xl"}`}>{children}</main>
    </div>
  );
}

function Missing() {
  return <Shell><div className="panel !p-6"><h1 className="text-lg font-semibold text-slate-900">This page is not available</h1><p className="mt-2 text-sm text-slate-600">The link may be wrong, or the help centre has been switched off. Please contact the organisation directly.</p></div></Shell>;
}

export function PortalRoute({ token }: { token: string }) {
  const [key, slug] = token.split("/a/");
  const [home, setHome] = useState<PHome | null>(null);
  const [missing, setMissing] = useState(false);
  const [article, setArticle] = useState<{ title: string; body: string; category: string | null; updated_at: string } | null>(null);
  const [q, setQ] = useState("");
  const [results, setResults] = useState<PArticle[] | null>(null);
  const [rated, setRated] = useState(false);
  const [asking, setAsking] = useState(false);
  const [f, setF] = useState({ name: "", email: "", subject: "", message: "", website: "" });
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [sent, setSent] = useState<{ number: number; token: string } | null>(null);

  useEffect(() => { void portal({ action: "home", key }).then((r) => { if (r.ok) setHome(r.data as unknown as PHome); else setMissing(true); }); }, [key]);
  useEffect(() => {
    if (!home?.chat || document.getElementById("deskverge-chat-script")) return;
    const sc = document.createElement("script");
    sc.id = "deskverge-chat-script"; sc.src = "/deskverge-chat.js"; sc.async = true; sc.setAttribute("data-key", key);
    document.body.appendChild(sc);
  }, [home?.chat, key]);
  useEffect(() => {
    setArticle(null); setRated(false);
    if (slug) void portal({ action: "article", key, slug }).then((r) => { if (r.ok) setArticle(r.data as never); else setMissing(true); });
  }, [key, slug]);
  useEffect(() => {
    if (q.trim().length < 2) { setResults(null); return; }
    const t = setTimeout(() => void portal({ action: "search", key, q }).then((r) => setResults(((r.data as { results?: PArticle[] }).results) ?? [])), 250);
    return () => clearTimeout(t);
  }, [q, key]);

  if (missing) return <Missing />;
  if (!home) return <Shell><p className="text-sm text-slate-500" role="status">Loading</p></Shell>;
  const base = `/help-centre/${key}`;
  const link = (s: string) => `${base}/a/${s}`;

  const submit = async (e: React.FormEvent) => {
    e.preventDefault(); setBusy(true); setErr(null);
    const r = await portal({ action: "new", key, ...f });
    setBusy(false);
    if (r.ok) setSent(r.data as { number: number; token: string }); else setErr(String(r.data.error ?? "Something went wrong. Please try again."));
  };

  if (slug && article) {
    return (
      <Shell brand={home.brand} color={home.color} css={home.css} wide>
        <a className="text-sm text-blue-600 hover:underline" href={base}>All articles</a>
        <article className="panel mt-3 !p-6">
          {article.category && <p className="text-xs text-slate-500">{article.category}</p>}
          <h1 className="text-xl font-semibold text-slate-900">{article.title}</h1>
          <div className="mt-4 whitespace-pre-wrap text-sm leading-relaxed text-slate-700">{article.body}</div>
          <div className="mt-6 border-t border-slate-100 pt-4 text-sm text-slate-600">
            {rated ? <p>Thanks for your feedback.</p> : (
              <div className="flex flex-wrap items-center gap-2"><span>Did this answer your question?</span>
                <button className="btn-secondary !py-1" onClick={() => { setRated(true); void portal({ action: "rate", key, slug, yes: true }); }}>Yes</button>
                <button className="btn-secondary !py-1" onClick={() => { setRated(true); void portal({ action: "rate", key, slug, yes: false }); }}>No</button></div>
            )}
          </div>
        </article>
      </Shell>
    );
  }
  if (slug) return <Shell brand={home.brand} color={home.color} css={home.css}><p className="text-sm text-slate-500" role="status">Loading</p></Shell>;

  return (
    <Shell brand={home.brand} color={home.color} css={home.css} wide>
      <h1 className="text-2xl font-semibold text-slate-900">{home.intro}</h1>
      <div className="mt-4"><label className="sr-only" htmlFor="pq">Search the help centre</label>
        <input id="pq" className="input" placeholder="Search for an answer" value={q} onChange={(e) => setQ(e.target.value)} /></div>
      {results && (
        <div className="panel mt-3 divide-y divide-slate-100 !p-0">
          {results.length === 0 ? <p className="p-4 text-sm text-slate-500">No articles match. You can send us a request below.</p> : results.map((a) => (
            <a key={a.slug} href={link(a.slug)} className="block px-4 py-3 hover:bg-slate-50"><p className="text-sm font-medium text-slate-900">{a.title}</p><p className="line-clamp-1 text-xs text-slate-500">{a.snippet}</p></a>
          ))}
        </div>
      )}
      {!results && (
        <div className="mt-6 grid gap-4 sm:grid-cols-2">
          {home.categories.filter((c) => c.articles.length > 0).map((c) => (
            <section key={c.id} className="panel !p-4"><h2 className="text-sm font-semibold text-slate-900">{c.name}</h2>{c.description && <p className="text-xs text-slate-500">{c.description}</p>}
              <ul className="mt-2 space-y-1">{c.articles.map((a) => <li key={a.slug}><a className="text-sm text-blue-600 hover:underline" href={link(a.slug)}>{a.title}</a></li>)}</ul></section>
          ))}
          {home.uncategorised.length > 0 && (
            <section className="panel !p-4"><h2 className="text-sm font-semibold text-slate-900">More articles</h2>
              <ul className="mt-2 space-y-1">{home.uncategorised.map((a) => <li key={a.slug}><a className="text-sm text-blue-600 hover:underline" href={link(a.slug)}>{a.title}</a></li>)}</ul></section>
          )}
        </div>
      )}
      <section className="panel mt-8 !p-5">
        {sent ? (
          <>
            <h2 className="text-base font-semibold text-slate-900">Request sent</h2>
            <p className="mt-1 text-sm text-slate-600">Your reference is #{sent.number}. {sent.token && <>You can follow the conversation and reply on <a className="text-blue-600 hover:underline" href={`/ticket/${sent.token}`}>your request page</a>. Keep this link private.</>}</p>
          </>
        ) : !asking ? (
          <div className="flex flex-wrap items-center gap-3"><div className="flex-1"><h2 className="text-base font-semibold text-slate-900">Can't find what you need?</h2><p className="text-sm text-slate-600">Send us a request and we will get back to you.</p></div>
            <button className="btn-primary" onClick={() => setAsking(true)}>Send a request</button></div>
        ) : (
          <form onSubmit={submit} className="space-y-3">
            <h2 className="text-base font-semibold text-slate-900">Send us a request</h2>
            <div><label className="label" htmlFor="p-name">Your name</label><input id="p-name" required maxLength={120} className="input" value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /></div>
            <div><label className="label" htmlFor="p-email">Your email</label><input id="p-email" required type="email" maxLength={254} className="input" value={f.email} onChange={(e) => setF({ ...f, email: e.target.value })} /></div>
            <div><label className="label" htmlFor="p-sub">Subject</label><input id="p-sub" required maxLength={200} className="input" value={f.subject} onChange={(e) => setF({ ...f, subject: e.target.value })} /></div>
            <div><label className="label" htmlFor="p-msg">How can we help</label><textarea id="p-msg" required maxLength={10000} className="input min-h-[120px]" value={f.message} onChange={(e) => setF({ ...f, message: e.target.value })} /></div>
            <div aria-hidden="true" style={{ position: "absolute", left: "-9999px" }}><label>Leave this empty<input tabIndex={-1} autoComplete="off" value={f.website} onChange={(e) => setF({ ...f, website: e.target.value })} /></label></div>
            {err && <p className="text-sm text-rose-600" role="alert">{err}</p>}
            <button className="btn-primary" disabled={busy}>{busy ? "Sending" : "Send request"}</button>
          </form>
        )}
      </section>
    </Shell>
  );
}

interface PTicket { color?: string; css?: string; number: number; subject: string; created_at: string; status: string | null; is_solved: boolean; brand: string; can_rate: boolean; rating: number | null;
  messages: { who: "you" | "agent"; name: string; body: string; created_at: string }[] }

export function TicketLinkRoute({ token }: { token: string }) {
  const [t, setT] = useState<PTicket | null>(null);
  const [missing, setMissing] = useState(false);
  const [msg, setMsg] = useState("");
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [score, setScore] = useState(0);
  const [comment, setComment] = useState("");
  const [file, setFile] = useState<File | null>(null);
  const load = async () => { const r = await portal({ action: "ticket", token }); if (r.ok) setT(r.data as unknown as PTicket); else setMissing(true); };
  useEffect(() => { void load(); }, [token]); // eslint-disable-line react-hooks/exhaustive-deps

  if (missing) return <Missing />;
  if (!t) return <Shell><p className="text-sm text-slate-500" role="status">Loading</p></Shell>;
  const reply = async (e: React.FormEvent) => {
    e.preventDefault(); setBusy(true); setErr(null);
    if (file) {
      const fe = await uploadFile(token, file);
      if (fe) { setBusy(false); setErr(fe); return; }
    }
    if (msg.trim()) {
      const r = await portal({ action: "reply", token, message: msg });
      if (!r.ok) { setBusy(false); setErr(String(r.data.error ?? "Something went wrong. Please try again.")); return; }
    }
    setBusy(false); setMsg(""); setFile(null); await load();
  };
  const rate = async () => {
    if (!score) return;
    const r = await portal({ action: "csat", token, score, comment });
    if (r.ok) await load(); else setErr(String(r.data.error ?? "Something went wrong. Please try again."));
  };
  const fmt = (d: string) => new Date(d).toLocaleString("en-GB", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" });
  return (
    <Shell brand={t.brand} color={t.color} css={t.css} wide>
      <div className="panel !p-5">
        <p className="text-xs text-slate-500">Request #{t.number} · {t.status ?? "Open"}</p>
        <h1 className="mt-0.5 text-lg font-semibold text-slate-900">{t.subject}</h1>
      </div>
      <div className="mt-4 space-y-3">
        {t.messages.map((m, i) => (
          <div key={i} className={`max-w-[90%] rounded-2xl px-4 py-3 text-sm ${m.who === "you" ? "ml-auto bg-blue-600 text-white" : "bg-white text-slate-800 shadow-sm"}`}>
            <p className={`mb-1 text-xs ${m.who === "you" ? "text-blue-100" : "text-slate-500"}`}>{m.who === "you" ? "You" : m.name || t.brand} · {fmt(m.created_at)}</p>
            <p className="whitespace-pre-wrap break-words">{m.body}</p>
          </div>
        ))}
      </div>
      {t.can_rate && (
        <div className="panel mt-5 space-y-3 !p-5">
          <h2 className="text-base font-semibold text-slate-900">How did we do?</h2>
          <div className="flex gap-1" role="radiogroup" aria-label="Your rating">
            {[1, 2, 3, 4, 5].map((n) => <button key={n} role="radio" aria-checked={score === n} aria-label={`${n} out of 5`} onClick={() => setScore(n)} className={`h-10 w-10 rounded-lg border text-sm font-medium ${score === n ? "border-blue-600 bg-blue-600 text-white" : "border-slate-200 bg-white text-slate-700"}`}>{n}</button>)}
          </div>
          <textarea className="input" rows={2} maxLength={1000} placeholder="Anything you would like to add (optional)" value={comment} onChange={(e) => setComment(e.target.value)} aria-label="Comment" />
          <button className="btn-primary" disabled={!score} onClick={rate}>Send rating</button>
        </div>
      )}
      {t.rating && <p className="mt-5 text-sm text-slate-600">Thank you, you rated this {t.rating} out of 5.</p>}
      <form onSubmit={reply} className="panel mt-5 space-y-3 !p-5">
        <label className="label" htmlFor="tl-msg">{t.is_solved ? "Need more help? Reply to reopen this request" : "Add a reply"}</label>
        <textarea id="tl-msg" required={!file} className="input min-h-[100px]" maxLength={10000} value={msg} onChange={(e) => setMsg(e.target.value)} />
        <div>
          <label className="label" htmlFor="tl-file">Attach a file (optional, up to 5 MB)</label>
          <input id="tl-file" type="file" className="block w-full text-sm text-slate-600 file:mr-3 file:rounded-lg file:border-0 file:bg-slate-100 file:px-3 file:py-2 file:text-sm file:font-medium" accept=".png,.jpg,.jpeg,.gif,.webp,.pdf,.txt,.csv,.zip,.doc,.docx,.xls,.xlsx" onChange={(e) => setFile(e.target.files?.[0] ?? null)} />
        </div>
        {err && <p className="text-sm text-rose-600" role="alert">{err}</p>}
        <button className="btn-primary" disabled={busy || (!msg.trim() && !file)}>{busy ? "Sending" : "Send reply"}</button>
      </form>
    </Shell>
  );
}
