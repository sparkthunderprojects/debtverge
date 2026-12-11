import { useCallback, useEffect, useState } from "react";
import { Copy, FileText, Globe, Loader2, Mail, Send, ShieldOff } from "lucide-react";
import { supabase } from "@/core/supabase";
import { queueMessage } from "@/apps/debtverge/lib/outbox-hooks";
import { announceDiaryChanged } from "@/apps/debtverge/lib/appointment-hooks";

interface Status { has_link: boolean; active?: boolean; created_at?: string; expires_at?: string; last_login_at?: string | null; locked?: boolean; has_dob?: boolean }
interface Msg { id: string; direction: "from_client" | "from_adviser"; kind: string; body: string; created_at: string; handled_at: string | null }
interface Upl { id: string; name: string; category: string; uploaded_at: string; reviewed_at: string | null; storage_path: string }
interface Doc { id: string; name: string; storage_path: string; client_visible: boolean }
const KIND: Record<string, string> = { message: "Message", income_change: "Income changed", spending_change: "Spending changed", circumstances: "Change in circumstances", call_me: "Wants a call" };
const CAT: Record<string, string> = { bank_statement: "Bank statement", payslip: "Payslip", benefits: "Benefits letter", bill: "Bill", id: "ID", other: "Other" };
const when = (d: string) => new Date(d).toLocaleString("en-GB", { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" });

async function call<T>(fn: string, args: Record<string, unknown>): Promise<T> {
  const { data, error } = await supabase.rpc(fn, args);
  if (error) throw new Error(error.message);
  return data as T;
}

/** What the adviser sees about this client's portal: their link, what they sent in, and what has been shared with them. */
export function ClientPortalPanel({ caseId, clientName }: { caseId: string; clientName: string }) {
  const [email, setEmail] = useState<string | null>(null);
  const [st, setSt] = useState<Status | null>(null);
  const [msgs, setMsgs] = useState<Msg[]>([]);
  const [uploads, setUploads] = useState<Upl[]>([]);
  const [docs, setDocs] = useState<Doc[]>([]);
  const [link, setLink] = useState<string | null>(null);
  const [reply, setReply] = useState("");
  const [busy, setBusy] = useState<string | null>(null);
  const [err, setErr] = useState<string | null>(null);
  const [ok, setOk] = useState<string | null>(null);

  const load = useCallback(async () => {
    try {
      const [s, m, u, d] = await Promise.all([
        call<Status>("dv_portal_status", { p_case: caseId }),
        call<Msg[]>("dv_portal_messages", { p_case: caseId }),
        call<Upl[]>("dv_portal_uploads", { p_case: caseId }),
        supabase.from("case_documents").select("id,name,storage_path,client_visible,category").eq("case_id", caseId).not("storage_path", "is", null).neq("category", "client_upload").order("created_at", { ascending: false }).limit(50),
      ]);
      const pr = await supabase.from("debt_customer_profiles").select("primary_email").eq("case_id", caseId).maybeSingle();
      setEmail((pr.data as { primary_email: string | null } | null)?.primary_email ?? null);
      setSt(s); setMsgs(m); setUploads(u); setDocs((d.data ?? []) as Doc[]);
    } catch (e) { setErr(e instanceof Error ? e.message : "Could not load the portal"); }
  }, [caseId]);
  useEffect(() => { setLink(null); setErr(null); setOk(null); void load(); }, [load]);

  const run = async (key: string, f: () => Promise<void>) => { setBusy(key); setErr(null); setOk(null); try { await f(); await load(); announceDiaryChanged(); } catch (e) { setErr(e instanceof Error ? e.message : "That did not work"); } setBusy(null); };
  const invite = () => run("invite", async () => { const t = await call<string>("dv_portal_invite", { p_case: caseId }); setLink(`${window.location.origin}/portal/${t}`); });
  const revoke = () => run("revoke", async () => { await call("dv_portal_revoke", { p_case: caseId }); setLink(null); setOk("Portal access switched off."); });
  const copy = async () => { if (link) { await navigator.clipboard.writeText(link); setOk("Link copied."); } };
  const emailLink = () => run("email", async () => {
    if (!link) return;
    await queueMessage(caseId, "email", "Your online account is ready",
      `Hello ${clientName.split(" ")[0]},\n\nYou can now see your payments, your debts and your appointments, and send us documents, in your private online account:\n\n${link}\n\nTo sign in you will be asked for your date of birth. The link is private to you, so please do not share it.\n\nIf you need anything, reply to this email or phone us.`);
    setOk("The email has been queued.");
  });
  const open = async (path: string) => { const { data } = await supabase.storage.from("case-documents").createSignedUrl(path, 120); if (data?.signedUrl) window.open(data.signedUrl, "_blank", "noopener"); else setErr("Could not open that file"); };
  const sendReply = () => run("reply", async () => { await call("dv_portal_reply", { p_case: caseId, p_body: reply }); setReply(""); setOk("Reply sent: the client will see it in their portal."); });

  if (!st) return <div className="panel p-4 text-sm text-slate-500">{err ?? <Loader2 className="h-4 w-4 animate-spin" />}</div>;
  const unhandled = msgs.filter((m) => m.direction === "from_client" && !m.handled_at);
  const unseen = uploads.filter((u) => !u.reviewed_at);

  return (
    <div className="panel space-y-4 p-4">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <h3 className="flex items-center gap-2 text-sm font-semibold"><Globe className="h-4 w-4 text-emerald-600" /> Client portal</h3>
        <span className={`rounded-full px-2.5 py-0.5 text-xs font-medium ${st.active ? "bg-emerald-50 text-emerald-700" : "bg-slate-100 text-slate-600"}`}>{st.active ? "Switched on" : st.has_link ? "Switched off" : "Not set up"}</span>
      </div>
      {err && <p className="rounded-lg bg-rose-50 px-3 py-2 text-sm text-rose-700">{err}</p>}
      {ok && <p className="rounded-lg bg-emerald-50 px-3 py-2 text-sm text-emerald-800">{ok}</p>}

      <div className="text-sm text-slate-600">
        {st.has_link ? <p>{st.active ? `Link valid until ${new Date(st.expires_at!).toLocaleDateString("en-GB")}.` : "The last link is no longer valid."} {st.last_login_at ? `Last signed in ${when(st.last_login_at)}.` : "They have not signed in yet."}{st.locked ? " Locked after wrong tries." : ""}</p>
          : <p>Give {clientName.split(" ")[0]} a private link so they can see their plan, send documents and message you.</p>}
        {!st.has_dob && <p className="mt-1 text-amber-700">Add their date of birth in the Customer Profile first. It is how they sign in.</p>}
      </div>

      <div className="flex flex-wrap gap-2">
        <button onClick={invite} disabled={!!busy || !st.has_dob} className="btn-primary text-sm disabled:opacity-50">{busy === "invite" ? "Creating…" : st.has_link ? "Create a new link" : "Create portal link"}</button>
        {st.active && <button onClick={revoke} disabled={!!busy} className="btn-secondary flex items-center gap-1.5 text-sm"><ShieldOff className="h-4 w-4" /> Switch off</button>}
      </div>
      {link && (
        <div className="space-y-2 rounded-lg border border-emerald-200 bg-emerald-50 p-3">
          <p className="text-xs text-emerald-900">This link is shown once. Anyone with it still needs the client's date of birth.</p>
          <p className="break-all rounded bg-white px-2 py-1.5 font-mono text-xs">{link}</p>
          <div className="flex flex-wrap gap-2">
            <button onClick={copy} className="btn-secondary flex items-center gap-1.5 text-sm"><Copy className="h-4 w-4" /> Copy</button>
            {email && <button onClick={emailLink} disabled={!!busy} className="btn-secondary flex items-center gap-1.5 text-sm"><Mail className="h-4 w-4" /> Email it to {email}</button>}
          </div>
        </div>
      )}

      {(msgs.length > 0) && (
        <div>
          <h4 className="mb-2 text-xs font-semibold uppercase tracking-wide text-slate-500">Messages{unhandled.length ? ` (${unhandled.length} to answer)` : ""}</h4>
          <ul className="max-h-72 space-y-2 overflow-y-auto">
            {msgs.map((m) => (
              <li key={m.id} className={`rounded-lg p-2.5 text-sm ${m.direction === "from_client" ? (m.handled_at ? "bg-slate-100" : "bg-amber-50 ring-1 ring-amber-200") : "bg-emerald-50"}`}>
                <p className="mb-0.5 text-xs text-slate-500">{m.direction === "from_client" ? `${clientName} · ${KIND[m.kind] ?? m.kind}` : "You"} · {when(m.created_at)}</p>
                <p className="whitespace-pre-wrap">{m.body}</p>
                {m.direction === "from_client" && !m.handled_at && <button onClick={() => run("done" + m.id, () => call("dv_portal_message_done", { p_id: m.id }))} className="mt-1 text-xs text-slate-600 underline">Mark as dealt with</button>}
              </li>
            ))}
          </ul>
        </div>
      )}
      <div className="flex gap-2">
        <input value={reply} onChange={(e) => setReply(e.target.value)} placeholder="Reply to the client in their portal" className="input flex-1 text-sm" />
        <button onClick={sendReply} disabled={!!busy || reply.trim().length < 2} className="btn-primary flex items-center gap-1.5 text-sm disabled:opacity-50"><Send className="h-4 w-4" /> Send</button>
      </div>

      <div>
        <h4 className="mb-2 text-xs font-semibold uppercase tracking-wide text-slate-500">Sent in by the client{unseen.length ? ` (${unseen.length} not yet looked at)` : ""}</h4>
        {uploads.length === 0 ? <p className="text-sm text-slate-500">Nothing yet.</p> : (
          <ul className="divide-y divide-slate-100">
            {uploads.map((u) => (
              <li key={u.id} className="flex items-center justify-between gap-2 py-2 text-sm">
                <button onClick={() => void open(u.storage_path)} className="flex min-w-0 items-center gap-2 text-left hover:underline"><FileText className="h-4 w-4 shrink-0 text-slate-400" /><span className="truncate">{u.name}</span><span className="shrink-0 text-xs text-slate-500">{CAT[u.category] ?? u.category} · {when(u.uploaded_at)}</span></button>
                {u.reviewed_at ? <span className="shrink-0 text-xs text-emerald-700">Looked at</span> : <button onClick={() => run("seen" + u.id, () => call("dv_portal_upload_reviewed", { p_id: u.id }))} className="shrink-0 text-xs text-slate-600 underline">Mark as looked at</button>}
              </li>
            ))}
          </ul>
        )}
      </div>

      {docs.length > 0 && (
        <div>
          <h4 className="mb-2 text-xs font-semibold uppercase tracking-wide text-slate-500">Show in the client's portal</h4>
          <ul className="divide-y divide-slate-100">
            {docs.map((d) => (
              <li key={d.id} className="flex items-center justify-between gap-2 py-2 text-sm">
                <span className="truncate">{d.name}</span>
                <label className="flex shrink-0 items-center gap-1.5 text-xs text-slate-600"><input type="checkbox" checked={d.client_visible} onChange={(e) => run("share" + d.id, () => call("dv_portal_share_document", { p_doc: d.id, p_share: e.target.checked }))} /> Shared</label>
              </li>
            ))}
          </ul>
        </div>
      )}
    </div>
  );
}
