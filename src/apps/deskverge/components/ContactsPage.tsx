import { useState } from "react";
import { Download, Mail, Phone, Building2, Plus, Search, Star, Upload, Users, X } from "lucide-react";
import { EmptyState } from "@/core/ui";
import { downloadCSV } from "@/core/format";
import { PRIORITY_LABEL, eraseContact, exportContact, importContacts, saveContact, useContactDetail, useContacts, type DeskContact } from "../lib/desk-hooks";

export function ContactsPage({ canEdit, canManage, onOpenTickets }: { canEdit: boolean; canManage?: boolean; onOpenTickets: (c: DeskContact) => void }) {
  const [q, setQ] = useState("");
  const { rows, error, reload } = useContacts(q);
  const [editing, setEditing] = useState<Partial<DeskContact> | null>(null);
  const [note, setNote] = useState<string | null>(null);
  const [viewing, setViewing] = useState<DeskContact | null>(null);
  const exportCsv = () => downloadCSV("customers.csv", rows.map((c) => ({ Name: c.name, Email: c.email ?? "", Phone: c.phone ?? "", Company: c.company ?? "", Tickets: c.tickets })));
  const onFile = async (file: File | undefined) => {
    if (!file) return;
    const text = await file.text();
    const lines = text.split(/\r?\n/).filter((l) => l.trim());
    const split = (l: string) => (l.match(/("([^"]|"")*"|[^,]*)(,|$)/g) ?? []).map((c) => c.replace(/,$/, "").replace(/^"|"$/g, "").replace(/""/g, '"').trim());
    if (lines.length < 2) { setNote("The file needs a header row and at least one customer."); return; }
    const head = split(lines[0]).map((h) => h.toLowerCase());
    const idx = (k: string) => head.indexOf(k);
    const out = lines.slice(1).map((l) => { const c = split(l); return { name: c[idx("name")] ?? "", email: c[idx("email")] ?? "", phone: c[idx("phone")] ?? "", company: c[idx("company")] ?? "" }; });
    if (idx("name") < 0 && idx("email") < 0) { setNote("The first row must have headings such as Name, Email, Phone and Company."); return; }
    const r = await importContacts(out.slice(0, 500));
    setNote(r.error ?? `Added ${r.added} customer${r.added === 1 ? "" : "s"}${r.skipped ? `, skipped ${r.skipped} (missing details, bad email or already here)` : ""}.`);
    await reload();
  };

  return (
    <div className="h-full overflow-y-auto p-4 md:p-6">
      <div className="mx-auto max-w-4xl">
        <div className="mb-4 flex flex-wrap items-center gap-2">
          <h2 className="flex-1 text-base font-semibold text-slate-900 dark:text-slate-100">Customers</h2>
          <div className="relative">
            <Search className="pointer-events-none absolute left-3 top-3 h-4 w-4 text-slate-400" />
            <input className="input !w-64 !pl-9" placeholder="Search name, email or company" value={q} onChange={(e) => setQ(e.target.value)} aria-label="Search customers" />
          </div>
          <button className="btn-secondary" onClick={exportCsv} disabled={rows.length === 0}><Download className="h-4 w-4" />Export</button>
          {canEdit && <label className="btn-secondary cursor-pointer"><Upload className="h-4 w-4" />Import<input type="file" accept=".csv,text/csv" className="sr-only" onChange={(e) => { void onFile(e.target.files?.[0]); e.target.value = ""; }} /></label>}
          {canEdit && <button className="btn-primary" onClick={() => setEditing({})}><Plus className="h-4 w-4" />Add customer</button>}
        </div>
        {error && <p className="text-sm text-rose-600">{error}</p>}
        {note && <p className="mb-2 text-sm text-slate-600 dark:text-slate-300" role="status">{note}</p>}
        {rows.length === 0 && !error ? (
          <div className="panel"><EmptyState icon={<Users className="h-5 w-5" />} title="No customers yet" description="Customers are added when a ticket is created, or you can add one here." /></div>
        ) : (
          <div className="panel divide-y divide-slate-100 overflow-hidden !p-0 dark:divide-slate-700">
            {rows.map((c) => (
              <div key={c.id} className="flex flex-wrap items-center gap-3 px-4 py-3">
                <div className="min-w-0 flex-1">
                  <button className="truncate text-left text-sm font-medium text-slate-900 hover:text-blue-600 dark:text-slate-100" onClick={() => setViewing(c)}>{c.name}</button>
                  <p className="truncate text-xs text-slate-500">{[c.email, c.phone, c.company].filter(Boolean).join(" · ") || "No contact details"}</p>
                </div>
                <button className="btn-ghost !py-1" onClick={() => onOpenTickets(c)}>{c.tickets} ticket{c.tickets === 1 ? "" : "s"}</button>
                {canEdit && <button className="btn-secondary !py-1" onClick={() => setEditing(c)}>Edit</button>}
              </div>
            ))}
          </div>
        )}
      </div>
      {viewing && <ContactCard contact={viewing} canEdit={canEdit} canManage={!!canManage} onChanged={() => void reload()} onClose={() => setViewing(null)} onEdit={() => { setEditing(viewing); setViewing(null); }} onOpenTickets={() => { onOpenTickets(viewing); setViewing(null); }} />}
      {editing && <ContactForm initial={editing} onClose={() => setEditing(null)} onSaved={() => { setEditing(null); void reload(); }} />}
    </div>
  );
}

function ContactForm({ initial, onClose, onSaved }: { initial: Partial<DeskContact>; onClose: () => void; onSaved: () => void }) {
  const [f, setF] = useState({ name: initial.name ?? "", email: initial.email ?? "", phone: initial.phone ?? "", company: initial.company ?? "", notes: initial.notes ?? "" });
  const [err, setErr] = useState<string | null>(null);
  const [busy, setBusy] = useState(false);
  const submit = async (e: React.FormEvent) => {
    e.preventDefault(); setBusy(true); setErr(null);
    const r = await saveContact({ id: initial.id, ...f });
    setBusy(false);
    if (r) setErr(r); else onSaved();
  };
  return (
    <div className="fixed inset-0 z-50 flex items-center justify-center bg-slate-900/50 p-4" role="dialog" aria-modal="true" aria-label="Customer">
      <form onSubmit={submit} className="panel w-full max-w-md space-y-3 p-5">
        <h3 className="text-base font-semibold text-slate-900 dark:text-slate-100">{initial.id ? "Edit customer" : "Add customer"}</h3>
        <div><label className="label" htmlFor="c-name">Name</label><input id="c-name" required className="input" value={f.name} onChange={(e) => setF({ ...f, name: e.target.value })} /></div>
        <div><label className="label" htmlFor="c-email">Email</label><input id="c-email" type="email" className="input" value={f.email} onChange={(e) => setF({ ...f, email: e.target.value })} /></div>
        <div className="grid gap-3 sm:grid-cols-2">
          <div><label className="label" htmlFor="c-phone">Phone</label><input id="c-phone" className="input" value={f.phone} onChange={(e) => setF({ ...f, phone: e.target.value })} /></div>
          <div><label className="label" htmlFor="c-co">Company</label><input id="c-co" className="input" value={f.company} onChange={(e) => setF({ ...f, company: e.target.value })} /></div>
        </div>
        <div><label className="label" htmlFor="c-notes">Notes for your team</label><textarea id="c-notes" className="input" rows={3} maxLength={4000} value={f.notes} onChange={(e) => setF({ ...f, notes: e.target.value })} /></div>
        {err && <p className="text-sm text-rose-600" role="alert">{err}</p>}
        <div className="flex justify-end gap-2">
          <button type="button" className="btn-secondary" onClick={onClose}>Cancel</button>
          <button className="btn-primary" disabled={busy}>Save customer</button>
        </div>
      </form>
    </div>
  );
}

function ContactCard({ contact, canEdit, canManage, onChanged, onClose, onEdit, onOpenTickets }: { contact: DeskContact; canEdit: boolean; canManage: boolean; onChanged: () => void; onClose: () => void; onEdit: () => void; onOpenTickets: () => void }) {
  const { data, error } = useContactDetail(contact.id);
  const label = (k: string) => data?.statuses.find((s) => s.key === k)?.label ?? k;
  const [privacyMsg, setPrivacyMsg] = useState<string | null>(null);
  const download = async () => {
    const r = await exportContact(contact.id);
    if (r.error) { setPrivacyMsg(r.error); return; }
    const url = URL.createObjectURL(new Blob([JSON.stringify(r.data, null, 2)], { type: "application/json" }));
    const a = document.createElement("a"); a.href = url; a.download = `customer-data-${contact.name.replace(/[^A-Za-z0-9]+/g, "-").toLowerCase()}.json`; a.click(); URL.revokeObjectURL(url);
    setPrivacyMsg("Downloaded.");
  };
  const erase = async () => {
    if (!window.confirm(`Erase personal details for ${contact.name}? Their name, contact details, ticket subjects and message text are removed for good. Ticket numbers and dates stay for your records.`)) return;
    const e = await eraseContact(contact.id);
    if (e) { setPrivacyMsg(e); return; }
    onChanged(); onClose();
  };
  const rated = data?.tickets.filter((t) => t.csat_score != null) ?? [];
  const avg = rated.length ? rated.reduce((a, t) => a + (t.csat_score ?? 0), 0) / rated.length : null;
  return (
    <div className="fixed inset-0 z-50 flex justify-end bg-slate-900/50" role="dialog" aria-modal="true" aria-label="Customer details" onClick={onClose}>
      <div className="h-full w-full max-w-md overflow-y-auto bg-white p-5 shadow-xl dark:bg-slate-900" onClick={(e) => e.stopPropagation()}>
        <div className="mb-4 flex items-start gap-3">
          <div className="flex h-12 w-12 shrink-0 items-center justify-center rounded-full bg-teal-600 text-lg font-semibold text-white" aria-hidden>{contact.name.trim().charAt(0).toUpperCase()}</div>
          <div className="min-w-0 flex-1">
            <h3 className="truncate text-base font-semibold text-slate-900 dark:text-slate-100">{contact.name}</h3>
            <p className="text-xs text-slate-500">Customer since {new Date(data?.created_at ?? Date.now()).toLocaleDateString("en-GB", { month: "short", year: "numeric" })}</p>
          </div>
          <button className="btn-ghost !p-1" onClick={onClose} aria-label="Close"><X className="h-4 w-4" /></button>
        </div>
        <dl className="mb-4 space-y-1.5 text-sm text-slate-700 dark:text-slate-300">
          {contact.email && <div className="flex items-center gap-2"><Mail className="h-4 w-4 text-slate-400" /><a className="hover:underline" href={`mailto:${contact.email}`}>{contact.email}</a></div>}
          {contact.phone && <div className="flex items-center gap-2"><Phone className="h-4 w-4 text-slate-400" /><a className="hover:underline" href={`tel:${contact.phone}`}>{contact.phone}</a></div>}
          {contact.company && <div className="flex items-center gap-2"><Building2 className="h-4 w-4 text-slate-400" />{contact.company}</div>}
          {avg !== null && <div className="flex items-center gap-2"><Star className="h-4 w-4 text-amber-500" />Rates us {avg.toFixed(1)} out of 5 ({rated.length} rating{rated.length === 1 ? "" : "s"})</div>}
        </dl>
        {data?.notes && <div className="mb-4 rounded-md bg-amber-50 p-3 text-sm text-amber-900 dark:bg-amber-900/20 dark:text-amber-100"><p className="mb-1 text-xs font-medium">Notes for your team</p><p className="whitespace-pre-wrap">{data.notes}</p></div>}
        <div className="mb-3 flex gap-2">
          <button className="btn-primary" onClick={onOpenTickets}>Open in tickets</button>
          {canEdit && <button className="btn-secondary" onClick={onEdit}>Edit</button>}
        </div>
        {canManage && (
          <div className="mb-4 rounded-md border border-slate-200 p-3 text-xs dark:border-slate-700">
            <p className="mb-2 font-medium text-slate-700 dark:text-slate-200">Privacy requests</p>
            <div className="flex flex-wrap gap-2">
              <button className="btn-secondary !py-1" onClick={() => void download()}>Download their data</button>
              <button className="btn-secondary !py-1 !text-rose-600" onClick={() => void erase()}>Erase personal details</button>
            </div>
            {privacyMsg && <p className="mt-2 text-slate-500" role="status">{privacyMsg}</p>}
          </div>
        )}
        <h4 className="mb-2 text-sm font-medium text-slate-900 dark:text-slate-100">History</h4>
        {error && <p className="text-sm text-rose-600">{error}</p>}
        {data && data.tickets.length === 0 && <p className="text-sm text-slate-500">No tickets yet.</p>}
        <ul className="divide-y divide-slate-100 dark:divide-slate-700">
          {data?.tickets.map((t) => (
            <li key={t.id} className="py-2">
              <p className="truncate text-sm text-slate-900 dark:text-slate-100"><span className="text-slate-400">#{t.number}</span> {t.subject}</p>
              <p className="text-xs text-slate-500">{label(t.status_key)} · {PRIORITY_LABEL[t.priority]} priority · {new Date(t.created_at).toLocaleDateString("en-GB", { day: "numeric", month: "short", year: "numeric" })}{t.csat_score != null ? ` · rated ${t.csat_score}/5` : ""}</p>
            </li>
          ))}
        </ul>
      </div>
    </div>
  );
}
