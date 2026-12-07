import { useEffect, useMemo, useState } from "react";
import { Inbox, Search, Plus, ChevronLeft, ChevronRight, Lock, Send } from "lucide-react";
import { EmptyState, Skeleton } from "@/core/ui";
import { relativeTime, formatDateTime } from "@/core/format";
import {
  CHANNEL_LABEL, PRIORITY_CLASS, PRIORITY_LABEL, TONE_CLASS, replyToTicket, updateTicket, useGroups, useSavedReplies, useTicket, useTickets,
  type DeskOverview, type DeskStatus, type Priority, type TicketFilter, type TicketRow,
} from "../lib/desk-hooks";

export function StatusPill({ status }: { status: DeskStatus | undefined; fallback?: string }) {
  if (!status) return null;
  return <span className={`chip ${TONE_CLASS[status.tone]}`}>{status.label}</span>;
}

export function TicketsPage({ filter, title, overview, onNew, onChanged, refreshKey }: {
  filter: TicketFilter; title: string; overview: DeskOverview; onNew: () => void; onChanged: () => void; refreshKey: number;
}) {
  const [q, setQ] = useState("");
  const [page, setPage] = useState(0);
  const [openId, setOpenId] = useState<string | null>(null);
  const [debounced, setDebounced] = useState("");
  useEffect(() => { const t = setTimeout(() => setDebounced(q), 300); return () => clearTimeout(t); }, [q]);
  useEffect(() => { setPage(0); setOpenId(null); }, [JSON.stringify(filter), debounced]);
  const full = useMemo(() => ({ ...filter, q: debounced }), [filter, debounced]);
  const { data, loading, error, reload } = useTickets(full, page);
  useEffect(() => { void reload(); }, [refreshKey, reload]);
  const statuses = data?.statuses ?? overview.statuses;
  const byKey = (k: string) => statuses.find((s) => s.key === k);
  const total = data?.total ?? 0;
  const pages = Math.max(1, Math.ceil(total / 30));

  return (
    <div className="flex h-full min-h-0">
      <section className={`flex min-h-0 w-full flex-col border-r border-slate-200 dark:border-slate-700 md:w-[380px] md:shrink-0 ${openId ? "hidden md:flex" : "flex"}`}>
        <div className="flex items-center gap-2 border-b border-slate-200 p-3 dark:border-slate-700">
          <h2 className="flex-1 truncate text-sm font-semibold text-slate-900 dark:text-slate-100">{title}</h2>
          {overview.can_edit && <button className="btn-primary !py-1.5" onClick={onNew}><Plus className="h-4 w-4" />New ticket</button>}
        </div>
        <div className="relative border-b border-slate-200 p-3 dark:border-slate-700">
          <Search className="pointer-events-none absolute left-5 top-5 h-4 w-4 text-slate-400" />
          <input className="input !pl-9" placeholder="Search subject, customer, message or #number" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Search tickets" />
        </div>
        <div className="min-h-0 flex-1 overflow-y-auto">
          {error && <p className="p-4 text-sm text-rose-600">{error}</p>}
          {loading && !data && <div className="space-y-2 p-3">{[0, 1, 2, 3].map((i) => <Skeleton key={i} className="h-16" />)}</div>}
          {data && data.rows.length === 0 && (
            <EmptyState icon={<Inbox className="h-5 w-5" />} title={debounced ? "No tickets match your search" : "No tickets here"}
              description={debounced ? "Try a different word or clear the search." : "New requests will appear here as they come in."} />
          )}
          {data?.rows.map((t) => <TicketItem key={t.id} t={t} status={byKey(t.status_key)} active={t.id === openId} onOpen={() => setOpenId(t.id)} />)}
        </div>
        {total > 30 && (
          <div className="flex items-center justify-between border-t border-slate-200 p-2 text-xs text-slate-500 dark:border-slate-700">
            <button className="btn-ghost !px-2 !py-1" disabled={page === 0} onClick={() => setPage((p) => p - 1)} aria-label="Previous page"><ChevronLeft className="h-4 w-4" /></button>
            <span>Page {page + 1} of {pages} · {total} tickets</span>
            <button className="btn-ghost !px-2 !py-1" disabled={page + 1 >= pages} onClick={() => setPage((p) => p + 1)} aria-label="Next page"><ChevronRight className="h-4 w-4" /></button>
          </div>
        )}
      </section>
      <section className={`min-h-0 flex-1 ${openId ? "flex" : "hidden md:flex"}`}>
        {openId ? (
          <TicketView key={openId} id={openId} onBack={() => setOpenId(null)} onChanged={() => { void reload(); onChanged(); }} />
        ) : (
          <div className="m-auto"><EmptyState icon={<Inbox className="h-5 w-5" />} title="Select a ticket" description="Pick a ticket from the list to read and reply." /></div>
        )}
      </section>
    </div>
  );
}

function TicketItem({ t, status, active, onOpen }: { t: TicketRow; status: DeskStatus | undefined; active: boolean; onOpen: () => void }) {
  return (
    <button onClick={onOpen} className={`block w-full border-b border-slate-100 px-4 py-3 text-left transition-colors hover:bg-slate-50 dark:border-slate-800 dark:hover:bg-slate-800/60 ${active ? "bg-blue-50 dark:bg-slate-800" : ""}`}>
      <div className="flex items-center gap-2 text-xs text-slate-500">
        <span>#{t.number}</span><span className="truncate">{t.contact.name}</span>
        <span className="ml-auto shrink-0">{relativeTime(t.last_message_at)}</span>
      </div>
      <p className="mt-0.5 truncate text-sm font-medium text-slate-900 dark:text-slate-100">{t.subject}</p>
      {t.preview && <p className="mt-0.5 truncate text-xs text-slate-500">{t.preview}</p>}
      <div className="mt-1.5 flex flex-wrap items-center gap-1.5 text-xs">
        <StatusPill status={status} />
        {(t.priority === "high" || t.priority === "urgent") && <span className={PRIORITY_CLASS[t.priority]}>{PRIORITY_LABEL[t.priority]}</span>}
        <span className="text-slate-500">{t.assignee ?? "Unassigned"}</span>
        {t.group && <span className="text-slate-400">· {t.group}</span>}
      </div>
    </button>
  );
}

function TicketView({ id, onBack, onChanged }: { id: string; onBack: () => void; onChanged: () => void }) {
  const { data, error, reload } = useTicket(id);
  const { groups, people } = useGroups();
  const { replies } = useSavedReplies();
  const [mode, setMode] = useState<"reply" | "note">("reply");
  const [body, setBody] = useState("");
  const [nextStatus, setNextStatus] = useState("");
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [tagText, setTagText] = useState("");
  useEffect(() => { if (data) setTagText(data.ticket.tags.join(", ")); }, [data?.ticket.updated_at]); // eslint-disable-line react-hooks/exhaustive-deps

  if (error) return <p className="m-4 text-sm text-rose-600">{error}</p>;
  if (!data) return <div className="w-full space-y-3 p-4"><Skeleton className="h-8 w-2/3" /><Skeleton className="h-40" /></div>;
  const { ticket, contact, messages, statuses, can_edit } = data;
  const active = statuses.filter((s) => s.is_active || s.key === ticket.status_key);
  const cur = statuses.find((s) => s.key === ticket.status_key);

  const change = async (patch: Record<string, unknown>) => {
    setErr(null);
    const e = await updateTicket(id, patch);
    if (e) setErr(e); else { await reload(); onChanged(); }
  };
  const send = async () => {
    if (!body.trim()) return;
    setBusy(true); setErr(null);
    const e = await replyToTicket(id, body, mode, nextStatus || null);
    setBusy(false);
    if (e) { setErr(e); return; }
    setBody(""); setNextStatus(""); await reload(); onChanged();
  };
  const insertReply = (rid: string) => {
    const r = replies.find((x) => x.id === rid);
    if (!r) return;
    const first = contact.name.trim().split(/\s+/)[0] ?? "";
    setBody((b) => (b ? b + "\n\n" : "") + r.body.replace(/\{client_name\}/g, contact.name).replace(/\{first_name\}/g, first));
  };

  return (
    <div className="flex min-h-0 w-full flex-col lg:flex-row">
      <div className="flex min-h-0 flex-1 flex-col">
        <div className="flex items-start gap-2 border-b border-slate-200 p-4 dark:border-slate-700">
          <button className="btn-ghost !px-2 md:hidden" onClick={onBack} aria-label="Back to list"><ChevronLeft className="h-4 w-4" /></button>
          <div className="min-w-0 flex-1">
            <p className="text-xs text-slate-500">Ticket #{ticket.number} · {CHANNEL_LABEL[ticket.channel] ?? ticket.channel} · opened {formatDateTime(ticket.created_at)}</p>
            <h2 className="mt-0.5 break-words text-base font-semibold text-slate-900 dark:text-slate-100">{ticket.subject}</h2>
          </div>
          <StatusPill status={cur} />
        </div>
        <div className="min-h-0 flex-1 space-y-3 overflow-y-auto p-4">
          {messages.map((m) => m.kind === "system" ? (
            <p key={m.id} className="text-center text-xs text-slate-400">{m.body} · {relativeTime(m.created_at)}</p>
          ) : (
            <div key={m.id} className={`max-w-[88%] rounded-2xl px-4 py-3 text-sm ${m.kind === "customer" ? "bg-slate-100 dark:bg-slate-800" : m.kind === "note" ? "ml-auto border border-amber-200 bg-amber-50 dark:border-amber-900/50 dark:bg-amber-900/20" : "ml-auto bg-blue-600 text-white"}`}>
              <p className={`mb-1 text-xs ${m.kind === "agent" ? "text-blue-100" : "text-slate-500"}`}>
                {m.kind === "note" && <Lock className="mr-1 inline h-3 w-3" />}{m.author_name || "Customer"}{m.kind === "note" ? " · internal note" : ""} · {relativeTime(m.created_at)}
              </p>
              <p className="whitespace-pre-wrap break-words">{m.body}</p>
              {m.kind === "agent" && <p className="mt-1 text-xs text-blue-100">Saved on the ticket. Not emailed to the customer yet.</p>}
            </div>
          ))}
        </div>
        {can_edit && (
          <div className="border-t border-slate-200 p-3 dark:border-slate-700">
            <div className="mb-2 flex flex-wrap items-center gap-2">
              <div className="inline-flex rounded-lg border border-slate-200 p-0.5 text-xs dark:border-slate-700">
                {(["reply", "note"] as const).map((m) => (
                  <button key={m} onClick={() => setMode(m)} className={`rounded-md px-3 py-1 font-medium ${mode === m ? "bg-blue-600 text-white" : "text-slate-600 dark:text-slate-300"}`}>{m === "reply" ? "Reply" : "Internal note"}</button>
                ))}
              </div>
              {replies.length > 0 && (
                <select className="input !w-auto !py-1 text-xs" value="" onChange={(e) => insertReply(e.target.value)} aria-label="Insert a saved reply">
                  <option value="">Insert saved reply</option>
                  {replies.map((r) => <option key={r.id} value={r.id}>{r.title}</option>)}
                </select>
              )}
            </div>
            <textarea className="input min-h-[96px]" value={body} onChange={(e) => setBody(e.target.value)} placeholder={mode === "reply" ? "Write your reply" : "Write a note only your team can see"} aria-label="Message" />
            {err && <p className="mt-1 text-sm text-rose-600">{err}</p>}
            <div className="mt-2 flex flex-wrap items-center gap-2">
              <select className="input !w-auto !py-1.5 text-sm" value={nextStatus} onChange={(e) => setNextStatus(e.target.value)} aria-label="Set status when sending">
                <option value="">Keep status ({cur?.label ?? ticket.status_key})</option>
                {active.filter((s) => s.key !== ticket.status_key).map((s) => <option key={s.key} value={s.key}>Set to {s.label}</option>)}
              </select>
              <button className="btn-primary ml-auto" disabled={busy || !body.trim()} onClick={send}><Send className="h-4 w-4" />{mode === "reply" ? "Send reply" : "Save note"}</button>
            </div>
          </div>
        )}
      </div>
      <aside className="w-full shrink-0 space-y-4 overflow-y-auto border-t border-slate-200 p-4 text-sm dark:border-slate-700 lg:w-72 lg:border-l lg:border-t-0">
        <div>
          <p className="label">Customer</p>
          <p className="font-medium text-slate-900 dark:text-slate-100">{contact.name}</p>
          {contact.email && <p className="break-all text-slate-500">{contact.email}</p>}
          {contact.phone && <p className="text-slate-500">{contact.phone}</p>}
          {contact.company && <p className="text-slate-500">{contact.company}</p>}
          <p className="mt-1 text-xs text-slate-400">{contact.other_tickets} other ticket{contact.other_tickets === 1 ? "" : "s"}</p>
        </div>
        <Field label="Status">
          <select className="input" disabled={!can_edit} value={ticket.status_key} onChange={(e) => change({ status_key: e.target.value })}>
            {active.map((s) => <option key={s.key} value={s.key}>{s.label}</option>)}
          </select>
        </Field>
        <Field label="Priority">
          <select className="input" disabled={!can_edit} value={ticket.priority} onChange={(e) => change({ priority: e.target.value as Priority })}>
            {(Object.keys(PRIORITY_LABEL) as Priority[]).map((p) => <option key={p} value={p}>{PRIORITY_LABEL[p]}</option>)}
          </select>
        </Field>
        <Field label="Assigned to">
          <select className="input" disabled={!can_edit} value={ticket.assignee_id ?? ""} onChange={(e) => change({ assignee_id: e.target.value })}>
            <option value="">Unassigned</option>
            {people.map((p) => <option key={p.user_id} value={p.user_id}>{p.name ?? p.user_id}</option>)}
          </select>
        </Field>
        <Field label="Team">
          <select className="input" disabled={!can_edit} value={ticket.group_id ?? ""} onChange={(e) => change({ group_id: e.target.value })}>
            <option value="">No team</option>
            {groups.filter((g) => g.is_active || g.id === ticket.group_id).map((g) => <option key={g.id} value={g.id}>{g.name}</option>)}
          </select>
        </Field>
        <Field label="Tags">
          <input className="input" disabled={!can_edit} value={tagText} onChange={(e) => setTagText(e.target.value)} placeholder="billing, vip"
            onBlur={() => { const tags = tagText.split(",").map((x) => x.trim()).filter(Boolean); if (tags.join(",") !== ticket.tags.join(",")) void change({ tags }); }} />
        </Field>
        <div className="text-xs text-slate-400">
          {ticket.first_response_at ? <p>First reply {relativeTime(ticket.first_response_at)}</p> : <p>No reply yet</p>}
          {ticket.solved_at && <p>Solved {relativeTime(ticket.solved_at)}</p>}
        </div>
      </aside>
    </div>
  );
}

function Field({ label, children }: { label: string; children: React.ReactNode }) {
  return <div><label className="label">{label}</label>{children}</div>;
}
