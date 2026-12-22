import { useEffect, useMemo, useState } from "react";
import { CalendarDays, ChevronLeft, ChevronRight, Clock, LogOut, Users } from "lucide-react";
import { useAuth } from "@/core/auth";
import { Spinner } from "@/core/ui";
import { CalendarGrid, colourOf, type Column } from "./components/CalendarGrid";
import { BookPanel, type BookDraft } from "./components/BookPanel";
import { EventPanel } from "./components/EventPanel";
import { HoursModal } from "./components/HoursModal";
import { moveAppointment, NeedsConfirm, useCalendar, useOverdue, useTeam, useToBook, type CalEvent, type Overdue, type ToBook } from "./lib/calendar-api";
import { addDays, dayLabel, fromLondon, mondayOf, timeLabel, todayYmd, ymdOf } from "./lib/london";

type View = "week" | "team";

/** The team calendar (review.debtverge.com): everyone's appointments and annual reviews, working hours, reassigning. */
export default function ReviewRoot() {
  const { signOut } = useAuth();
  const [view, setView] = useState<View>("week");
  const [anchor, setAnchor] = useState(todayYmd());
  const [weekends, setWeekends] = useState(false);
  const [selected, setSelected] = useState<Set<string>>(new Set());
  const [book, setBook] = useState<BookDraft | null>(null);
  const [open, setOpen] = useState<CalEvent | null>(null);
  const [hours, setHours] = useState(false);
  const [toast, setToast] = useState<{ text: string; retry?: () => void } | null>(null);

  const monday = mondayOf(anchor);
  const from = view === "week" ? monday : anchor;
  const to = view === "week" ? addDays(monday, 7) : addDays(anchor, 1);
  const { events, error, reload } = useCalendar(from, to);
  const { team, error: teamErr, reload: reloadTeam } = useTeam();
  const toBook = useToBook();
  const overdue = useOverdue();
  useEffect(() => { document.title = "Reviews calendar · DebtVerge"; }, []);

  const members = useMemo(() => team?.members ?? [], [team]);
  const colours = useMemo(() => new Map(members.map((m, i) => [m.id, colourOf(i)])), [members]);
  const me = members.find((m) => m.id === team?.me);

  const columns = useMemo<Column[]>(() => {
    if (view === "week") {
      return Array.from({ length: weekends ? 7 : 5 }, (_, i) => { const d = addDays(monday, i); return { key: d, ymd: d, adviserId: null, title: dayLabel(d) }; });
    }
    return members.filter((m) => selected.size === 0 || selected.has(m.id)).map((m) => ({ key: m.id, ymd: anchor, adviserId: m.id, title: m.name, sub: m.hours.length ? undefined : "Hours not set" }));
  }, [view, weekends, monday, anchor, members, selected]);

  const step = (n: number) => setAnchor((a) => addDays(a, view === "week" ? 7 * n : n));
  const toggle = (id: string) => setSelected((s) => { const n = new Set(s); if (n.has(id)) n.delete(id); else n.add(id); return n; });
  const refresh = () => { void reload(); void toBook.reload(); void overdue.reload(); void reloadTeam(); };

  const onSlot = (c: Column, minute: number) => setBook({ ymd: c.ymd, minute, adviserId: c.adviserId ?? (selected.size === 1 ? [...selected][0] : team?.me ?? members[0]?.id ?? "") });
  const doMove = async (e: CalEvent, c: Column, minute: number, force: boolean) => {
    try { await moveAppointment(e.id, fromLondon(c.ymd, minute), c.adviserId && c.adviserId !== e.assigned_to ? c.adviserId : null, force); setToast({ text: "Moved." }); refresh(); }
    catch (x) { if (x instanceof NeedsConfirm) setToast({ text: `${x.message}.`, retry: () => void doMove(e, c, minute, true) }); else setToast({ text: x instanceof Error ? x.message : "Could not move it" }); }
  };
  const onDrop = (id: string, c: Column, minute: number) => { const e = events.find((x) => x.id === id); if (e && e.status === "scheduled") void doMove(e, c, minute, false); };
  const bookOverdue = (r: Overdue) => bookReview({ id: r.id, case_id: r.case_id, case_number: r.case_number, client: r.client, due_on: r.due_on, status: r.status, increase_proposed: r.increase_proposed, adviser: r.adviser, adviser_id: r.adviser_id });
  const bookReview = (r: ToBook) => setBook({ ymd: anchor < todayYmd() ? todayYmd() : anchor, minute: 10 * 60, adviserId: r.adviser_id ?? team?.me ?? members[0]?.id ?? "", review: r });

  useEffect(() => { if (!toast || toast.retry) return; const t = setTimeout(() => setToast(null), 4000); return () => clearTimeout(t); }, [toast]);

  if (!team) return <div className="flex min-h-screen items-center justify-center bg-slate-50">{teamErr ? <p className="max-w-sm text-center text-sm text-rose-700">{teamErr}</p> : <Spinner className="h-7 w-7 text-emerald-600" />}</div>;

  const rangeLabel = view === "week" ? `${dayLabel(monday)} to ${dayLabel(addDays(monday, weekends ? 6 : 4))}` : dayLabel(anchor, true);
  return (
    <div className="min-h-screen bg-slate-50 text-slate-900">
      <header className="border-b border-slate-200 bg-white">
        <div className="mx-auto flex max-w-[1500px] flex-wrap items-center gap-3 px-4 py-3">
          <div className="flex items-center gap-2"><CalendarDays className="h-5 w-5 text-emerald-700" /><h1 className="text-lg font-semibold">Reviews calendar</h1></div>
          <div className="ml-2 flex items-center gap-1">
            <button onClick={() => step(-1)} aria-label="Previous" className="rounded-lg border border-slate-300 p-1.5 hover:bg-slate-50"><ChevronLeft className="h-4 w-4" /></button>
            <button onClick={() => setAnchor(todayYmd())} className="rounded-lg border border-slate-300 px-3 py-1.5 text-sm hover:bg-slate-50">Today</button>
            <button onClick={() => step(1)} aria-label="Next" className="rounded-lg border border-slate-300 p-1.5 hover:bg-slate-50"><ChevronRight className="h-4 w-4" /></button>
            <span className="ml-2 text-sm font-medium tabular-nums">{rangeLabel}</span>
          </div>
          <div className="ml-auto flex flex-wrap items-center gap-2">
            <div className="flex rounded-lg border border-slate-300 p-0.5 text-sm" role="group" aria-label="View">
              <button onClick={() => setView("week")} aria-pressed={view === "week"} className={`rounded-md px-3 py-1 ${view === "week" ? "bg-emerald-700 text-white" : "hover:bg-slate-100"}`}>Week</button>
              <button onClick={() => setView("team")} aria-pressed={view === "team"} className={`flex items-center gap-1 rounded-md px-3 py-1 ${view === "team" ? "bg-emerald-700 text-white" : "hover:bg-slate-100"}`}><Users className="h-3.5 w-3.5" /> Team day</button>
            </div>
            {view === "week" && <label className="flex items-center gap-1.5 text-sm text-slate-600"><input type="checkbox" checked={weekends} onChange={(e) => setWeekends(e.target.checked)} /> Weekends</label>}
            <button onClick={() => setHours(true)} className="flex items-center gap-1.5 rounded-lg border border-slate-300 px-3 py-1.5 text-sm hover:bg-slate-50"><Clock className="h-4 w-4" /> Working hours</button>
            <a href="https://app.debtverge.com/app/debtverge" className="px-2 text-sm text-slate-600 underline">DebtVerge</a>
            <button onClick={() => void signOut()} className="flex items-center gap-1 px-2 text-sm text-slate-600 hover:text-slate-900"><LogOut className="h-4 w-4" /> Sign out</button>
          </div>
        </div>
        <div className="mx-auto flex max-w-[1500px] flex-wrap items-center gap-2 px-4 pb-3">
          <span className="text-xs text-slate-500">Show:</span>
          <button onClick={() => setSelected(new Set())} aria-pressed={selected.size === 0} className={`rounded-full border px-3 py-1 text-xs ${selected.size === 0 ? "border-slate-800 bg-slate-800 text-white" : "border-slate-300 hover:bg-slate-50"}`}>Everyone</button>
          {members.map((m) => { const c = colours.get(m.id)!; const on = selected.has(m.id); return (
            <button key={m.id} onClick={() => toggle(m.id)} aria-pressed={on} className={`flex items-center gap-1.5 rounded-full border px-3 py-1 text-xs ${on ? "border-slate-800 bg-white font-medium" : "border-slate-300 hover:bg-slate-50"}`}><span className="h-2.5 w-2.5 rounded-full" style={{ background: c.edge }} />{m.name}{m.id === team.me ? " (you)" : ""}</button>
          ); })}
          <span className="ml-auto flex items-center gap-1.5 text-xs text-slate-500"><span className="inline-block h-3 w-5 rounded-sm border border-slate-200" style={{ background: "repeating-linear-gradient(135deg, #eef0f2 0 4px, #f6f7f8 4px 8px)" }} /> Not working</span>
        </div>
      </header>

      <main className="mx-auto grid max-w-[1500px] gap-4 px-4 py-4 lg:grid-cols-[1fr_300px]">
        <div>
          {me && me.hours.length === 0 && <p className="mb-3 rounded-lg bg-amber-50 px-4 py-2.5 text-sm text-amber-900">Your working hours are not set, so none of your time is blocked out. <button onClick={() => setHours(true)} className="font-medium underline">Set them now</button></p>}
          {overdue.rows.length > 0 && (
            <p className="mb-3 rounded-lg bg-rose-50 px-4 py-2.5 text-sm text-rose-900">
              {overdue.rows.length} annual review{overdue.rows.length === 1 ? " is" : "s are"} past the due date{overdue.rows.filter((r) => !r.call_at && ["due", "call_needed"].includes(r.status)).length > 0 ? `, ${overdue.rows.filter((r) => !r.call_at && ["due", "call_needed"].includes(r.status)).length} with no call booked` : ""}.{" "}
              <button onClick={() => document.getElementById("overdue")?.scrollIntoView({ behavior: "smooth", block: "start" })} className="font-medium underline">See the list</button>
            </p>
          )}
          {error && <p role="alert" className="mb-3 rounded-lg bg-rose-50 px-4 py-2.5 text-sm text-rose-800">{error}</p>}
          {columns.length === 0 ? <p className="rounded-xl border border-slate-200 bg-white p-8 text-center text-sm text-slate-600">No advisers to show.</p> :
            <CalendarGrid columns={columns} events={events} members={members} selected={selected} colours={colours} onSlot={onSlot} onEvent={setOpen} onDropEvent={onDrop} />}
          <p className="mt-2 text-xs text-slate-500">Click a free slot to book. Drag an appointment to move it{view === "team" ? " or to hand it to another adviser" : ""}. Times are UK time.</p>
        </div>
        <div className="space-y-4">
        {overdue.rows.length > 0 && (
          <aside id="overdue" aria-label="Overdue reviews" className="h-fit rounded-xl border border-rose-200 bg-white p-4">
            <h2 className="font-semibold text-rose-900">Overdue reviews</h2>
            <p className="mt-0.5 text-xs text-slate-500">Past their due date and not yet completed.</p>
            <ul className="mt-3 divide-y divide-slate-100">
              {overdue.rows.map((r) => (
                <li key={r.id} className="py-2.5">
                  <span className="block text-sm font-medium">{r.client}</span>
                  <span className="block text-xs text-slate-500">{r.case_number} · {r.days_overdue} day{r.days_overdue === 1 ? "" : "s"} overdue{r.adviser ? ` · ${r.adviser}` : ""}</span>
                  {r.call_at ? <button onClick={() => setAnchor(ymdOf(new Date(r.call_at!)))} className="mt-1 text-xs text-emerald-800 underline">Call booked {dayLabel(ymdOf(new Date(r.call_at)))} at {timeLabel(new Date(r.call_at))}</button>
                    : ["due", "call_needed"].includes(r.status) ? <button onClick={() => bookOverdue(r)} className="mt-1 rounded-lg bg-emerald-700 px-2.5 py-1 text-xs font-medium text-white hover:bg-emerald-800">Book a call</button>
                    : <span className="mt-1 inline-block text-xs text-slate-600">Ready to complete on the case</span>}
                </li>
              ))}
            </ul>
          </aside>
        )}
        <aside aria-label="Reviews waiting for a call" className="h-fit rounded-xl border border-slate-200 bg-white p-4">
          <h2 className="font-semibold">Reviews waiting for a call</h2>
          <p className="mt-0.5 text-xs text-slate-500">Click one to book it.</p>
          {toBook.rows.length === 0 ? <p className="mt-3 text-sm text-slate-500">Nothing waiting.</p> : (
            <ul className="mt-3 divide-y divide-slate-100">
              {toBook.rows.map((r) => (
                <li key={r.id}><button onClick={() => bookReview(r)} className="w-full py-2.5 text-left hover:bg-slate-50">
                  <span className="block text-sm font-medium">{r.client}</span>
                  <span className={`block text-xs ${r.due_on < todayYmd() ? "font-medium text-rose-700" : "text-slate-500"}`}>{r.case_number} · {r.due_on < todayYmd() ? "was due" : "due"} {dayLabel(r.due_on)}{r.adviser ? ` · ${r.adviser}` : ""}</span>
                  {r.increase_proposed && <span className="mt-1 inline-block rounded-full bg-amber-100 px-2 py-0.5 text-xs text-amber-900">Payment may go up: call needed</span>}
                </button></li>
              ))}
            </ul>
          )}
        </aside>
        </div>
      </main>

      {book && <BookPanel draft={book} members={members} events={events} onClose={() => setBook(null)} onBooked={() => { setBook(null); setToast({ text: "Booked." }); refresh(); }} />}
      {open && <EventPanel ev={open} members={members} events={events} onClose={() => setOpen(null)} onRefresh={refresh} onChanged={(m) => { setOpen(null); refresh(); if (m) setToast({ text: m }); }} />}
      {hours && <HoursModal team={team} startUser={team.me} onClose={() => setHours(false)} onSaved={() => { void reloadTeam(); }} />}
      {toast && (
        <div role="status" className="fixed bottom-4 left-1/2 z-50 flex -translate-x-1/2 items-center gap-3 rounded-lg bg-slate-900 px-4 py-2.5 text-sm text-white shadow-lg">
          <span>{toast.text}</span>
          {toast.retry && <button onClick={() => { const r = toast.retry; setToast(null); r?.(); }} className="rounded bg-amber-500 px-2.5 py-1 font-medium text-slate-900">Do it anyway</button>}
          <button onClick={() => setToast(null)} className="text-slate-300 hover:text-white">Dismiss</button>
        </div>
      )}
    </div>
  );
}
