import { useEffect, useRef, useState } from "react";
import { BarChart3, BookOpen, CheckCircle2, Clock, Inbox, LogOut, MessageSquareText, Settings, ShieldAlert, UserCircle, Users } from "lucide-react";
import { AppSwitcher } from "@/core/AppSwitcher";
import { Spinner } from "@/core/ui";
import { useAuth } from "@/core/auth";
import { setAgent, useAgents, useDeskOverview, useViews, type DeskContact, type TicketFilter } from "./lib/desk-hooks";
import { TicketsPage } from "./components/TicketsPage";
import { ContactsPage } from "./components/ContactsPage";
import { SettingsPage } from "./components/SettingsPage";
import { ReportsPage } from "./components/ReportsPage";
import { RepliesPage } from "./components/RepliesPage";
import { HelpCentrePage } from "./components/HelpCentrePage";
import { NewTicketModal } from "./components/NewTicketModal";

type Nav = { page: "tickets"; id: string; title: string; filter: TicketFilter } | { page: "contacts" } | { page: "reports" } | { page: "replies" } | { page: "help" } | { page: "settings" };

/** The signed-in DeskVerge app. The shell mounts it after sign-in and the MFA check. */
export default function DeskVergeRoot() {
  // A link from another app (?ticket=<id>) opens that ticket once.
  const [openRequest] = useState<string | null>(() => {
    try {
      const q = new URLSearchParams(window.location.search).get("ticket");
      if (!q || !/^[0-9a-f-]{36}$/i.test(q)) return null;
      const u = new URL(window.location.href);
      u.searchParams.delete("ticket");
      window.history.replaceState(null, "", u.pathname + (u.search || "") + u.hash);
      return q;
    } catch { return null; }
  });
  const { signOut } = useAuth();
  const { data: overview, error, reload } = useDeskOverview();
  // the tab title shows how many tickets need a first look; a desktop alert says when new ones arrive
  const lastNew = useRef<number | null>(null);
  const waiting = overview ? overview.unassigned + overview.mine : null;
  useEffect(() => {
    if (!overview || waiting === null) return;
    document.title = waiting > 0 ? `(${waiting}) DeskVerge` : "DeskVerge";
    if (lastNew.current !== null && overview.unassigned > lastNew.current && typeof Notification !== "undefined" && Notification.permission === "granted") {
      try { new Notification("New ticket", { body: `${overview.unassigned - lastNew.current} new unassigned ticket${overview.unassigned - lastNew.current === 1 ? "" : "s"}` }); } catch { /* not allowed here */ }
    }
    lastNew.current = overview.unassigned;
  }, [overview, waiting]);
  const [alertsAsk, setAlertsAsk] = useState(typeof Notification !== "undefined" && Notification.permission === "default");
  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      const el = e.target as HTMLElement | null;
      if (e.metaKey || e.ctrlKey || e.altKey || (el && /^(INPUT|TEXTAREA|SELECT)$/.test(el.tagName)) || el?.isContentEditable) return;
      if (e.key === "c") { e.preventDefault(); setShowNew(true); }
      if (e.key === "/") { const box = document.querySelector<HTMLInputElement>('input[aria-label="Search tickets"]'); if (box) { e.preventDefault(); box.focus(); } }
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, []);
  useEffect(() => () => { document.title = "DebtVerge — Debt Management Platform"; }, []);
  const { views, reload: reloadViews } = useViews();
  const [nav, setNav] = useState<Nav>({ page: "tickets", id: "open", title: "Open tickets", filter: { category: "open" } });
  const [showNew, setShowNew] = useState(false);
  const [tick, setTick] = useState(0);
  const bump = () => { setTick((t) => t + 1); void reload(); };

  if (error) return <div className="p-8 text-sm text-rose-600">{error}</div>;
  if (!overview) return <div className="flex h-screen items-center justify-center"><Spinner className="h-7 w-7 text-emerald-600" /></div>;

  const items: { id: string; label: string; icon: React.ReactNode; count?: number; title: string; filter: TicketFilter }[] = [
    { id: "mine", label: "Assigned to me", icon: <UserCircle className="h-4 w-4" />, count: overview.mine, title: "Assigned to me", filter: { scope: "mine", category: "" } },
    { id: "unassigned", label: "Unassigned", icon: <Inbox className="h-4 w-4" />, count: overview.unassigned, title: "Unassigned tickets", filter: { scope: "unassigned" } },
    { id: "complaints", label: "Complaints", icon: <ShieldAlert className="h-4 w-4" />, count: overview.complaints ?? 0, title: "Complaints and unhappy customers", filter: { complaint: true, category: "" } },
    { id: "open", label: "Open", icon: <Inbox className="h-4 w-4" />, count: overview.open, title: "Open tickets", filter: { category: "open" } },
    { id: "waiting", label: "Waiting", icon: <Clock className="h-4 w-4" />, count: overview.waiting, title: "Waiting tickets", filter: { category: "waiting" } },
    { id: "solved", label: "Solved", icon: <CheckCircle2 className="h-4 w-4" />, count: overview.solved, title: "Solved tickets", filter: { category: "solved" } },
  ];
  const btn = (active: boolean) => `flex w-full items-center gap-2 rounded-lg px-3 py-2 text-left text-sm ${active ? "bg-blue-600 text-white" : "text-slate-700 hover:bg-slate-100 dark:text-slate-200 dark:hover:bg-slate-800"}`;
  const current = nav.page === "tickets" ? nav.id : nav.page;

  const goContact = (c: DeskContact) => setNav({ page: "tickets", id: `c-${c.id}`, title: `Tickets from ${c.name}`, filter: { contact_id: c.id } });

  return (
    <div className="flex h-screen w-screen flex-col bg-white text-slate-900 dark:bg-slate-900 dark:text-slate-100">
      <header className="flex h-12 shrink-0 items-center gap-2 border-b border-slate-200 px-3 dark:border-slate-700">
        <AppSwitcher currentAppId="deskverge" />
        <span className="mr-auto text-sm font-semibold">DeskVerge</span>
        <Availability />
        {alertsAsk && <button className="btn-ghost !py-1 text-xs" title="Get a desktop alert when a new ticket arrives" onClick={() => void Notification.requestPermission().then(() => setAlertsAsk(false))}>Turn on alerts</button>}
        <button className="btn-ghost !py-1" onClick={() => void signOut()}><LogOut className="h-4 w-4" />Sign out</button>
      </header>
      <div className="flex min-h-0 flex-1 flex-col md:flex-row">
        <nav aria-label="DeskVerge" className="shrink-0 space-y-0.5 overflow-x-auto border-b border-slate-200 p-2 dark:border-slate-700 md:w-56 md:overflow-y-auto md:border-b-0 md:border-r">
          <div className="flex gap-0.5 md:block md:space-y-0.5">
            {items.map((i) => (
              <button key={i.id} className={btn(current === i.id)} onClick={() => setNav({ page: "tickets", id: i.id, title: i.title, filter: i.filter })}>
                {i.icon}<span className="flex-1 whitespace-nowrap">{i.label}</span>
                {typeof i.count === "number" && <span className={`text-xs ${current === i.id ? "text-blue-100" : "text-slate-400"}`}>{i.count}</span>}
              </button>
            ))}
          </div>
          {views.length > 0 && (
            <div className="hidden md:block">
              <p className="px-3 pb-1 pt-3 text-xs font-semibold text-slate-400">Saved views</p>
              {views.map((v) => (
                <button key={v.id} className={btn(current === `v-${v.id}`)} onClick={() => setNav({ page: "tickets", id: `v-${v.id}`, title: v.name, filter: v.filter })}>
                  <span className="truncate">{v.name}</span>
                </button>
              ))}
            </div>
          )}
          <div className="flex gap-0.5 md:mt-3 md:block md:space-y-0.5 md:border-t md:border-slate-200 md:pt-3 dark:md:border-slate-700">
            <button className={btn(current === "contacts")} onClick={() => setNav({ page: "contacts" })}><Users className="h-4 w-4" />Customers</button>
            <button className={btn(current === "reports")} onClick={() => setNav({ page: "reports" })}><BarChart3 className="h-4 w-4" />Reports</button>
            <button className={btn(current === "replies")} onClick={() => setNav({ page: "replies" })}><MessageSquareText className="h-4 w-4" />Saved replies</button>
            <button className={btn(current === "help")} onClick={() => setNav({ page: "help" })}><BookOpen className="h-4 w-4" />Help centre</button>
            {overview.can_manage && <button className={btn(current === "settings")} onClick={() => setNav({ page: "settings" })}><Settings className="h-4 w-4" />Settings</button>}
          </div>
        </nav>
        <main className="min-h-0 min-w-0 flex-1">
          {nav.page === "tickets" && <TicketsPage filter={nav.filter} title={nav.title} overview={overview} onNew={() => setShowNew(true)} onChanged={() => void reload()} onViewSaved={() => void reloadViews()} refreshKey={tick} openRequest={openRequest} />}
          {nav.page === "contacts" && <ContactsPage canEdit={overview.can_edit} canManage={overview.can_manage} onOpenTickets={goContact} />}
          {nav.page === "reports" && <ReportsPage />}
          {nav.page === "replies" && <RepliesPage canEdit={overview.can_edit} canManage={overview.can_manage} />}
          {nav.page === "help" && <HelpCentrePage canEdit={overview.can_edit} canManage={overview.can_manage} />}
          {nav.page === "settings" && overview.can_manage && <SettingsPage />}
        </main>
      </div>
      {showNew && <NewTicketModal onClose={() => setShowNew(false)} onCreated={(id) => { setShowNew(false); bump(); setNav({ page: "tickets", id: "open", title: "Open tickets", filter: { category: "open" } }); void id; }} />}
    </div>
  );
}

/** Lets a person mark themselves available or away, so automatic assignment skips them while they are out. */
function Availability() {
  const { agents, reload } = useAgents();
  const me = agents.find((a) => a.is_me);
  if (!me) return null;
  return (
    <button className={`chip ${me.available ? "bg-emerald-100 text-emerald-700" : "bg-slate-100 text-slate-500"}`} aria-pressed={me.available}
      title="While you are away, new tickets are not shared out to you automatically"
      onClick={async () => { await setAgent(me.user_id, !me.available, null); await reload(); }}>{me.available ? "Available" : "Away"}</button>
  );
}
