import { useEffect, useMemo, useState } from "react";
import { Inbox, Search, Plus, ChevronLeft, ChevronRight, Lock, Send, Download, Bookmark, GitMerge, AlertCircle, Eye, EyeOff, Link2, BookOpen, Star, ShieldAlert } from "lucide-react";
import { EmptyState, Skeleton } from "@/core/ui";
import { supabase } from "@/core/supabase";
import { useAuth } from "@/core/auth";
import { Attachments } from "./Attachments";
import { DebtClientCard } from "./DebtClientCard";
import { relativeTime, formatDateTime, downloadCSV } from "@/core/format";
import {
  CHANNEL_LABEL, COMPLAINT_LABEL, PRIORITY_CLASS, PRIORITY_LABEL, TONE_CLASS, bulkUpdate, fillReply, followTicket, mergeTickets, replyToTicket, retryMail, saveView, setComplaint, setTicketCc, updateTicket,
  useDeskReplies, useGroups, useSlaDue, useTicket, useTicketMail, useTickets,
  type DeskField, type DeskOverview, type DeskReplyActions, type DeskStatus, type Priority, type TicketFilter, type TicketRow,
} from "../lib/desk-hooks";

export function StatusPill({ status }: { status: DeskStatus | undefined; fallback?: string }) {
  if (!status) return null;
  return <span className={`chip ${TONE_CLASS[status.tone]}`}>{status.label}</span>;
}

export function TicketsPage({ filter, title, overview, onNew, onChanged, onViewSaved, refreshKey, openRequest }: {
  openRequest?: string | null;
  filter: TicketFilter; title: string; overview: DeskOverview; onNew: () => void; onChanged: () => void; onViewSaved: () => void; refreshKey: number;
}) {
  const [q, setQ] = useState("");
  const [extra, setExtra] = useState<TicketFilter>({});
  const [picked, setPicked] = useState<string[]>([]);
  const [note, setNote] = useState<string | null>(null);
  const { groups, people } = useGroups();
  const [page, setPage] = useState(0);
  const [openId, setOpenId] = useState<string | null>(null);
  const [debounced, setDebounced] = useState("");
  useEffect(() => { const t = setTimeout(() => setDebounced(q), 300); return () => clearTimeout(t); }, [q]);
  useEffect(() => { setPage(0); setOpenId(null); setPicked([]); setExtra({}); }, [JSON.stringify(filter)]);
  useEffect(() => { setPage(0); setPicked([]); }, [debounced, JSON.stringify(extra)]);
  useEffect(() => { if (openRequest) setOpenId(openRequest); }, [openRequest]);
  const full = useMemo(() => ({ ...filter, ...extra, q: debounced }), [filter, extra, debounced]);
  const { data, loading, error, reload } = useTickets(full, page);
  useEffect(() => { void reload(); }, [refreshKey, reload]);
  const statuses = data?.statuses ?? overview.statuses;
  const byKey = (k: string) => statuses.find((s) => s.key === k);
  const total = data?.total ?? 0;
  const pages = Math.max(1, Math.ceil(total / 30));
  const due = useSlaDue((data?.rows ?? []).map((t) => t.id));
  const hasExtra = Object.values(extra).some(Boolean);
  const toggle = (id: string) => setPicked((p) => (p.includes(id) ? p.filter((x) => x !== id) : [...p, id]));

  const doBulk = async (patch: Record<string, unknown>) => {
    const r = await bulkUpdate(picked, patch);
    if (r.error) { setNote(r.error); return; }
    setNote(`${r.n} ticket${r.n === 1 ? "" : "s"} updated.`); setPicked([]); await reload(); onChanged();
  };
  const exportCsv = () => {
    if (!data) return;
    downloadCSV(`tickets-page-${page + 1}.csv`, data.rows.map((t) => ({
      Number: t.number, Subject: t.subject, Customer: t.contact.name, Email: t.contact.email ?? "", Status: byKey(t.status_key)?.label ?? t.status_key,
      Priority: PRIORITY_LABEL[t.priority], Assignee: t.assignee ?? "", Team: t.group ?? "", Tags: t.tags.join("; "), Channel: CHANNEL_LABEL[t.channel] ?? t.channel,
      Created: t.created_at, "Last message": t.last_message_at,
    })));
  };
  const saveCurrent = async () => {
    const name = window.prompt("Name this view");
    if (!name) return;
    const f: TicketFilter = { ...filter, ...extra };
    const e = await saveView({ name, filter: f, shared: false });
    setNote(e ?? "View saved. It is in the sidebar."); if (!e) onViewSaved();
  };

  return (
    <div className="flex h-full min-h-0">
      <section className={`flex min-h-0 w-full flex-col border-r border-slate-200 dark:border-slate-700 md:w-[380px] md:shrink-0 ${openId ? "hidden md:flex" : "flex"}`}>
        <div className="flex items-center gap-2 border-b border-slate-200 p-3 dark:border-slate-700">
          <h2 className="flex-1 truncate text-sm font-semibold text-slate-900 dark:text-slate-100">{title}</h2>
          <button className="btn-ghost !px-2" onClick={saveCurrent} title="Save this list as a view" aria-label="Save this list as a view"><Bookmark className="h-4 w-4" /></button>
          <button className="btn-ghost !px-2" onClick={exportCsv} title="Download this page as CSV" aria-label="Download this page as CSV"><Download className="h-4 w-4" /></button>
          {overview.can_edit && <button className="btn-primary !py-1.5" onClick={onNew}><Plus className="h-4 w-4" />New ticket</button>}
        </div>
        <div className="relative border-b border-slate-200 p-3 dark:border-slate-700">
          <Search className="pointer-events-none absolute left-5 top-5 h-4 w-4 text-slate-400" />
          <input className="input !pl-9" placeholder="Search subject, customer, message or #number" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Search tickets" />
        </div>
        <div className="flex flex-wrap gap-2 border-b border-slate-200 px-3 pb-3 dark:border-slate-700">
          <select className="input !w-auto !py-1 text-xs" value={extra.priority ?? ""} onChange={(e) => setExtra({ ...extra, priority: e.target.value as Priority | "" })} aria-label="Filter by priority">
            <option value="">Any priority</option>{(Object.keys(PRIORITY_LABEL) as Priority[]).map((p) => <option key={p} value={p}>{PRIORITY_LABEL[p]}</option>)}
          </select>
          <select className="input !w-auto !py-1 text-xs" value={extra.group_id ?? ""} onChange={(e) => setExtra({ ...extra, group_id: e.target.value })} aria-label="Filter by team">
            <option value="">Any team</option>{groups.map((g) => <option key={g.id} value={g.id}>{g.name}</option>)}
          </select>
          <select className="input !w-auto !py-1 text-xs" value={extra.assignee_id ?? ""} onChange={(e) => setExtra({ ...extra, assignee_id: e.target.value })} aria-label="Filter by agent">
            <option value="">Any agent</option>{people.map((p) => <option key={p.user_id} value={p.user_id}>{p.name ?? p.user_id}</option>)}
          </select>
          {hasExtra && <button className="btn-ghost !px-2 !py-1 text-xs" onClick={() => setExtra({})}>Clear filters</button>}
        </div>
        {picked.length > 0 && overview.can_edit && (
          <div className="flex flex-wrap items-center gap-2 border-b border-blue-200 bg-blue-50 px-3 py-2 text-xs dark:border-blue-900 dark:bg-blue-900/20">
            <span className="font-medium">{picked.length} selected</span>
            <select className="input !w-auto !py-1 text-xs" value="" onChange={(e) => e.target.value && void doBulk({ status_key: e.target.value })} aria-label="Set status for selected">
              <option value="">Set status</option>{statuses.filter((s) => s.is_active).map((s) => <option key={s.key} value={s.key}>{s.label}</option>)}
            </select>
            <select className="input !w-auto !py-1 text-xs" value="" onChange={(e) => e.target.value && void doBulk({ priority: e.target.value })} aria-label="Set priority for selected">
              <option value="">Set priority</option>{(Object.keys(PRIORITY_LABEL) as Priority[]).map((p) => <option key={p} value={p}>{PRIORITY_LABEL[p]}</option>)}
            </select>
            <select className="input !w-auto !py-1 text-xs" value="" onChange={(e) => e.target.value && void doBulk({ assignee_id: e.target.value === "none" ? "" : e.target.value })} aria-label="Assign selected">
              <option value="">Assign to</option><option value="none">Unassigned</option>{people.map((p) => <option key={p.user_id} value={p.user_id}>{p.name ?? p.user_id}</option>)}
            </select>
            <select className="input !w-auto !py-1 text-xs" value="" onChange={(e) => e.target.value && void doBulk({ group_id: e.target.value === "none" ? "" : e.target.value })} aria-label="Move selected to team">
              <option value="">Move to team</option><option value="none">No team</option>{groups.filter((g) => g.is_active).map((g) => <option key={g.id} value={g.id}>{g.name}</option>)}
            </select>
            <button className="btn-ghost !px-2 !py-1 text-xs" onClick={() => setPicked([])}>Clear</button>
          </div>
        )}
        {note && <p className="border-b border-slate-200 px-3 py-1.5 text-xs text-slate-600 dark:border-slate-700 dark:text-slate-300" role="status">{note}</p>}
        <div className="min-h-0 flex-1 overflow-y-auto">
          {error && <p className="p-4 text-sm text-rose-600">{error}</p>}
          {loading && !data && <div className="space-y-2 p-3">{[0, 1, 2, 3].map((i) => <Skeleton key={i} className="h-16" />)}</div>}
          {data && data.rows.length === 0 && (
            <EmptyState icon={<Inbox className="h-5 w-5" />} title={debounced ? "No tickets match your search" : "No tickets here"}
              description={debounced ? "Try a different word or clear the search." : "New requests will appear here as they come in."} />
          )}
          {data?.rows.map((t) => (
            <TicketItem key={t.id} t={t} status={byKey(t.status_key)} active={t.id === openId} onOpen={() => setOpenId(t.id)}
              selectable={overview.can_edit} checked={picked.includes(t.id)} onCheck={() => toggle(t.id)} dueAt={due[t.id] ?? null} />
          ))}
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
          <TicketView key={openId} id={openId} agentName={people.find((p) => p.user_id === overview.me)?.name ?? "Agent"} onBack={() => setOpenId(null)} onChanged={() => { void reload(); onChanged(); }} />
        ) : (
          <div className="m-auto"><EmptyState icon={<Inbox className="h-5 w-5" />} title="Select a ticket" description="Pick a ticket from the list to read and reply." /></div>
        )}
      </section>
    </div>
  );
}

function TicketItem({ t, status, active, onOpen, selectable, checked, onCheck, dueAt }: {
  t: TicketRow; status: DeskStatus | undefined; active: boolean; onOpen: () => void; selectable: boolean; checked: boolean; onCheck: () => void; dueAt: string | null;
}) {
  const overdue = dueAt ? new Date(dueAt).getTime() < Date.now() : false;
  return (
    <div className={`flex items-start border-b border-slate-100 transition-colors hover:bg-slate-50 dark:border-slate-800 dark:hover:bg-slate-800/60 ${active ? "bg-blue-50 dark:bg-slate-800" : ""}`}>
      {selectable && <input type="checkbox" className="ml-3 mt-4" checked={checked} onChange={onCheck} aria-label={`Select ticket ${t.number}`} />}
      <button onClick={onOpen} className="block min-w-0 flex-1 px-3 py-3 text-left">
        <div className="flex items-center gap-2 text-xs text-slate-500">
          <span>#{t.number}</span><span className="truncate">{t.contact.name}</span>
          <span className="ml-auto shrink-0">{relativeTime(t.last_message_at)}</span>
        </div>
        <p className="mt-0.5 truncate text-sm font-medium text-slate-900 dark:text-slate-100">{t.subject}</p>
        {t.preview && <p className="mt-0.5 truncate text-xs text-slate-500">{t.preview}</p>}
        <div className="mt-1.5 flex flex-wrap items-center gap-1.5 text-xs">
          <StatusPill status={status} />
          {(t.priority === "high" || t.priority === "urgent") && <span className={PRIORITY_CLASS[t.priority]}>{PRIORITY_LABEL[t.priority]}</span>}
          {t.complaint && <span className={t.complaint === "unhappy" ? "inline-flex items-center gap-1 rounded-full bg-amber-100 px-2 py-0.5 font-medium text-amber-800 dark:bg-amber-900/40 dark:text-amber-200" : "inline-flex items-center gap-1 rounded-full bg-rose-100 px-2 py-0.5 font-medium text-rose-700 dark:bg-rose-900/40 dark:text-rose-200"}><ShieldAlert className="h-3 w-3" />{COMPLAINT_LABEL[t.complaint]}</span>}
          {overdue && <span className="inline-flex items-center gap-1 text-rose-600"><AlertCircle className="h-3 w-3" />Reply overdue</span>}
          <span className="text-slate-500">{t.assignee ?? "Unassigned"}</span>
          {t.group && <span className="text-slate-400">· {t.group}</span>}
        </div>
      </button>
    </div>
  );
}

function TicketView({ id, agentName, onBack, onChanged }: { id: string; agentName: string; onBack: () => void; onChanged: () => void }) {
  const { data, error, reload } = useTicket(id);
  const { organizationId } = useAuth();
  const { groups, people } = useGroups();
  const { replies } = useDeskReplies();
  const [mergeNo, setMergeNo] = useState("");
  const [merging, setMerging] = useState(false);
  const [mode, setMode] = useState<"reply" | "note">("reply");
  const [body, setBody] = useState("");
  const [nextStatus, setNextStatus] = useState("");
  const [busy, setBusy] = useState(false);
  const [err, setErr] = useState<string | null>(null);
  const [tagText, setTagText] = useState("");
  const [macro, setMacro] = useState<DeskReplyActions | null>(null);
  const [copied, setCopied] = useState(false);
  const mail = useTicketMail(id, data?.ticket.updated_at);
  const [ccText, setCcText] = useState<string | null>(null);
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
    const e = await replyToTicket(id, body, mode, nextStatus || (macro?.status_key && macro.status_key !== ticket.status_key ? macro.status_key : null));
    if (e) { setBusy(false); setErr(e); return; }
    if (macro && (macro.priority || macro.add_tags?.length)) {
      const patch: Record<string, unknown> = {};
      if (macro.priority) patch.priority = macro.priority;
      if (macro.add_tags?.length) patch.tags = Array.from(new Set([...ticket.tags, ...macro.add_tags])).slice(0, 10);
      const e2 = await updateTicket(id, patch);
      if (e2) setErr(e2);
    }
    setBusy(false);
    setBody(""); setNextStatus(""); setMacro(null); await reload(); onChanged();
  };
  const insertReply = (rid: string) => {
    const r = replies.find((x) => x.id === rid);
    if (!r) return;
    const first = contact.name.trim().split(/\s+/)[0] ?? "";
    const text = fillReply(r.body, { customer_name: contact.name, first_name: first, agent_name: agentName, ticket_number: String(ticket.number) });
    setBody((b) => (b ? b + "\n\n" : "") + text);
    setMacro(r.actions && Object.keys(r.actions).length ? r.actions : null);
  };
  const portalBase = typeof window !== "undefined" ? window.location.origin : "";
  const copyLink = async () => {
    try { await navigator.clipboard.writeText(`${portalBase}/ticket/${ticket.token}`); setCopied(true); setTimeout(() => setCopied(false), 2000); } catch { setErr("Could not copy. Select the link and copy it."); }
  };
  const snooze = async (v: string) => {
    if (!v) return;
    if (v === "clear") { await change({ snooze_until: null }); return; }
    const d = new Date();
    if (v === "1h") d.setHours(d.getHours() + 1);
    else if (v === "3h") d.setHours(d.getHours() + 3);
    else if (v === "tomorrow") { d.setDate(d.getDate() + 1); d.setHours(9, 0, 0, 0); }
    else if (v === "3d") { d.setDate(d.getDate() + 3); d.setHours(9, 0, 0, 0); }
    else if (v === "1w") { d.setDate(d.getDate() + 7); d.setHours(9, 0, 0, 0); }
    await change({ snooze_until: d.toISOString() });
  };
  const insertArticle = (a: { title: string; slug: string }) => {
    if (!data?.portal_key) { setErr("Turn on the help centre in Settings to share article links."); return; }
    setBody((b) => (b ? b + "\n\n" : "") + `${a.title}: ${portalBase}/help-centre/${data.portal_key}/a/${a.slug}`);
  };
  const doMerge = async () => {
    const n = mergeNo.replace("#", "").trim();
    if (!/^\d+$/.test(n)) { setErr("Enter the number of the ticket to merge into."); return; }
    setErr(null);
    const found = await findTicketByNumber(n);
    if (!found) { setErr(`No ticket #${n} found.`); return; }
    if (!window.confirm(`Merge ticket #${ticket.number} into #${n}? Its messages move to #${n} and this ticket is marked solved.`)) return;
    const e = await mergeTickets(id, found);
    if (e) setErr(e); else { setMerging(false); setMergeNo(""); await reload(); onChanged(); }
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
        {ticket.complaint && (
          <div className={`flex flex-wrap items-start gap-2 border-b px-4 py-2.5 text-sm ${ticket.complaint.level === "unhappy" ? "border-amber-200 bg-amber-50 text-amber-900 dark:border-amber-900 dark:bg-amber-950/40 dark:text-amber-100" : "border-rose-200 bg-rose-50 text-rose-900 dark:border-rose-900 dark:bg-rose-950/40 dark:text-rose-100"}`} role="status">
            <ShieldAlert className="mt-0.5 h-4 w-4 shrink-0" />
            <div className="min-w-0 flex-1">
              <p className="font-medium">{COMPLAINT_LABEL[ticket.complaint.level]} flagged</p>
              {ticket.complaint.reasons.length > 0 && <p className="text-xs opacity-90">{ticket.complaint.reasons.join(" · ")}</p>}
            </div>
            {can_edit && <button className="btn-secondary !py-1 text-xs" onClick={async () => { const e = await setComplaint(id, false); if (e) setErr(e); else { await reload(); onChanged(); } }}>Not a complaint</button>}
          </div>
        )}
        <div className="min-h-0 flex-1 space-y-3 overflow-y-auto p-4">
          {messages.map((m) => m.kind === "system" ? (
            <p key={m.id} className="text-center text-xs text-slate-400">{m.body} · {relativeTime(m.created_at)}</p>
          ) : (
            <div key={m.id} className={`max-w-[88%] rounded-2xl px-4 py-3 text-sm ${m.kind === "customer" ? "bg-slate-100 dark:bg-slate-800" : m.kind === "note" ? "ml-auto border border-amber-200 bg-amber-50 dark:border-amber-900/50 dark:bg-amber-900/20" : "ml-auto bg-blue-600 text-white"}`}>
              <p className={`mb-1 text-xs ${m.kind === "agent" ? "text-blue-100" : "text-slate-500"}`}>
                {m.kind === "note" && <Lock className="mr-1 inline h-3 w-3" />}{m.author_name || "Customer"}{m.kind === "note" ? " · internal note" : ""} · {relativeTime(m.created_at)}
              </p>
              <p className="whitespace-pre-wrap break-words">{m.body}</p>
              {m.kind === "agent" && <DeliveryNote delivery={m.delivery} onRetry={can_edit ? async () => { const e = await retryMail(id); if (e) setErr(e); else await reload(); } : undefined} />}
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
            {macro && <p className="mb-1 text-xs text-blue-700 dark:text-blue-300">This reply will also {[macro.status_key && `set status to ${macro.status_key}`, macro.priority && `set priority to ${macro.priority}`, macro.add_tags?.length && `add tags ${macro.add_tags.join(", ")}`].filter(Boolean).join(", ")}. <button className="underline" onClick={() => setMacro(null)}>Don't</button></p>}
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
        <DebtClientCard ticketId={id} canEdit={can_edit} flagged={!!ticket.complaint} changedAt={ticket.updated_at} onChanged={() => { void reload(); onChanged(); }} />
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
        {data.fields.length > 0 && (
          <div className="space-y-2">
            <p className="label">Details</p>
            {data.fields.map((f) => <CustomInput key={f.key + ticket.updated_at} f={f} value={ticket.custom[f.key]} disabled={!can_edit} onSave={(v) => change({ custom: { [f.key]: v } })} />)}
          </div>
        )}
        {can_edit && (
          <Field label={ticket.snooze_until ? `Snoozed until ${formatDateTime(ticket.snooze_until)}` : "Snooze"}>
            <select className="input" value="" onChange={(e) => void snooze(e.target.value)} aria-label="Snooze this ticket">
              <option value="">{ticket.snooze_until ? "Change snooze" : "Come back to this later"}</option>
              <option value="1h">In 1 hour</option><option value="3h">In 3 hours</option><option value="tomorrow">Tomorrow at 9am</option>
              <option value="3d">In 3 days</option><option value="1w">In a week</option>
              {ticket.snooze_until && <option value="clear">Remove snooze</option>}
            </select>
          </Field>
        )}
        <button className="btn-secondary !py-1" onClick={async () => { const e = await followTicket(id, !ticket.following); if (e) setErr(e); else await reload(); }}>
          {ticket.following ? <><EyeOff className="h-4 w-4" />Stop following</> : <><Eye className="h-4 w-4" />Follow this ticket</>}
          {ticket.followers > 0 && <span className="text-xs text-slate-400">({ticket.followers})</span>}
        </button>
        {can_edit && !ticket.complaint && (
          <button className="btn-secondary !py-1" onClick={async () => { const e = await setComplaint(id, true); if (e) setErr(e); else { await reload(); onChanged(); } }}>
            <ShieldAlert className="h-4 w-4" />Flag as a complaint
          </button>
        )}
        {mail?.mail_on && (
          <Field label="Also copy on emails">
            <input className="input" placeholder="name@example.com, another@example.com" disabled={!can_edit}
              value={ccText ?? (mail.cc ?? []).join(", ")} onChange={(e) => setCcText(e.target.value)}
              onBlur={async () => { if (ccText === null) return; const list = ccText.split(/[,\s;]+/).map((x) => x.trim()).filter(Boolean); const e = await setTicketCc(id, list); if (e) setErr(e); else { setCcText(null); await reload(); } }} />
          </Field>
        )}
        <Attachments ticketId={id} orgId={organizationId} canEdit={can_edit} onChanged={() => void reload()} />
        {data.portal_key && (
          <div>
            <p className="label">Customer link</p>
            <p className="mb-1 text-xs text-slate-500">The customer can see this conversation, reply and rate your help here.</p>
            <button className="btn-secondary !py-1" onClick={copyLink}><Link2 className="h-4 w-4" />{copied ? "Copied" : "Copy customer link"}</button>
          </div>
        )}
        {ticket.csat_score && (
          <div>
            <p className="label">Customer rating</p>
            <p className="flex items-center gap-0.5 text-amber-500" aria-label={`${ticket.csat_score} out of 5`}>{[1, 2, 3, 4, 5].map((n) => <Star key={n} className={`h-4 w-4 ${n <= (ticket.csat_score ?? 0) ? "fill-current" : "text-slate-300"}`} />)}</p>
            {ticket.csat_comment && <p className="mt-1 text-xs text-slate-600 dark:text-slate-300">"{ticket.csat_comment}"</p>}
          </div>
        )}
        {data.suggested.length > 0 && can_edit && (
          <div>
            <p className="label">Help articles that may fit</p>
            <ul className="space-y-1">
              {data.suggested.map((a) => <li key={a.id}><button className="flex items-start gap-1 text-left text-xs text-blue-600 hover:underline" onClick={() => insertArticle(a)}><BookOpen className="mt-0.5 h-3 w-3 shrink-0" />{a.title}</button></li>)}
            </ul>
          </div>
        )}
        {data.related.length > 0 && (
          <div>
            <p className="label">This customer's other tickets</p>
            <ul className="space-y-1 text-xs">
              {data.related.map((r) => <li key={r.id} className="text-slate-600 dark:text-slate-300">#{r.number} {r.subject} <span className="text-slate-400">· {statuses.find((x) => x.key === r.status_key)?.label ?? r.status_key}</span></li>)}
            </ul>
          </div>
        )}
        {can_edit && (
          <div>
            {merging ? (
              <div className="space-y-2">
                <label className="label" htmlFor="mg-no">Merge into ticket number</label>
                <input id="mg-no" className="input" inputMode="numeric" placeholder="e.g. 12" value={mergeNo} onChange={(e) => setMergeNo(e.target.value)} />
                <div className="flex gap-2"><button className="btn-primary !py-1" onClick={doMerge}>Merge</button><button className="btn-secondary !py-1" onClick={() => { setMerging(false); setErr(null); }}>Cancel</button></div>
              </div>
            ) : <button className="btn-secondary !py-1" onClick={() => setMerging(true)}><GitMerge className="h-4 w-4" />Merge into another ticket</button>}
          </div>
        )}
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

async function findTicketByNumber(n: string): Promise<string | null> {
  const { data } = await supabase.rpc("desk_ticket_list", { p_filter: { q: `#${n}` }, p_limit: 5, p_offset: 0 });
  const rows = ((data as { rows?: { id: string; number: number }[] } | null)?.rows ?? []);
  return rows.find((r) => String(r.number) === n)?.id ?? null;
}

function CustomInput({ f, value, disabled, onSave }: { f: DeskField; value: string | number | boolean | undefined; disabled: boolean; onSave: (v: string | number | boolean | null) => void }) {
  const id = `cf-${f.key}`;
  if (f.kind === "checkbox") {
    return <label className="flex items-center gap-2 text-sm" htmlFor={id}><input id={id} type="checkbox" disabled={disabled} checked={value === true} onChange={(e) => onSave(e.target.checked)} />{f.label}</label>;
  }
  if (f.kind === "select") {
    return <Field label={f.label}><select id={id} className="input" disabled={disabled} value={String(value ?? "")} onChange={(e) => onSave(e.target.value || null)}><option value="">Not set</option>{f.options.map((o) => <option key={o} value={o}>{o}</option>)}</select></Field>;
  }
  return (
    <Field label={f.label}>
      <input id={id} className="input" disabled={disabled} type={f.kind === "number" ? "number" : f.kind === "date" ? "date" : "text"} maxLength={500} defaultValue={value === undefined ? "" : String(value)}
        onBlur={(e) => { const v = e.target.value; if (v === String(value ?? "")) return; onSave(v === "" ? null : f.kind === "number" ? Number(v) : v); }} />
    </Field>
  );
}

function DeliveryNote({ delivery, onRetry }: { delivery: string; onRetry?: () => void }) {
  if (delivery === "sent") return <p className="mt-1 flex items-center gap-1 text-xs text-blue-100"><Send className="h-3 w-3" />Emailed to the customer</p>;
  if (delivery === "queued") return <p className="mt-1 text-xs text-blue-100">Sending by email…</p>;
  if (delivery === "failed") return <p className="mt-1 text-xs text-rose-100">The email could not be sent. {onRetry && <button className="underline" onClick={onRetry}>Try again</button>}</p>;
  return <p className="mt-1 text-xs text-blue-100">Saved on the ticket only (no email address, or email is off).</p>;
}
