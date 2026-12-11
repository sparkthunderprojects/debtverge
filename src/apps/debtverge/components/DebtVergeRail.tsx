import { useEffect, useRef, useState, type ReactNode } from "react";
import { Banknote, ChevronUp, ClipboardCheck, Landmark, LayoutDashboard, LogOut, Moon, Phone, Plus, Sun, Users, UsersRound } from "lucide-react";
import { useAuth } from "@/core/auth";
import { useTheme } from "@/core/theme";
import { AppSwitcher } from "@/core/AppSwitcher";
import { ChangeRequestsButton } from "@/apps/debtverge/components/debt/PortalAdviserTools";
import { ReferralsButton } from "@/apps/debtverge/components/debt/EcosystemHandovers";
import { useSoftphone } from "@/apps/debtverge/lib/softphone";

export type RailItem = "home" | "clients" | "payments" | "compliance" | "team";

export interface DebtVergeRailProps {
  appName: string;
  active: RailItem | null;
  showTeam: boolean;
  showCompliance: boolean;
  onHome: () => void;
  onTeam: () => void;
  onScreen: (screen: "clients" | "payments" | "compliance") => void;
  onNewCase: () => void;
  onOpenCase: (caseId: string) => void;
  onReferralAccepted: (caseId: string) => void;
}

const PRESENCE_DOT: Record<string, string> = { available: "bg-emerald-500", busy: "bg-rose-500", on_call: "bg-rose-500", break: "bg-amber-500", offline: "bg-slate-400" };

function Item({ active, icon, label, onClick, badge }: { active: boolean; icon: ReactNode; label: string; onClick: () => void; badge?: number }) {
  return (
    <button
      onClick={onClick}
      title={label}
      aria-label={label}
      aria-current={active ? "page" : undefined}
      className={`relative flex w-full items-center gap-2.5 rounded-lg px-2.5 py-2 text-sm transition-colors ${
        active
          ? "bg-emerald-50 font-semibold text-emerald-800 dark:bg-emerald-500/15 dark:text-emerald-300"
          : "text-slate-700 hover:bg-slate-100 dark:text-slate-300 dark:hover:bg-slate-800"
      }`}
    >
      <span className="shrink-0">{icon}</span>
      <span className="hidden truncate lg:inline">{label}</span>
      {!!badge && <span className="ml-auto hidden rounded-full bg-rose-600 px-1.5 text-[10px] font-bold text-white lg:inline">{badge}</span>}
    </button>
  );
}

/** The left menu: where to go, the phone, and the account. Choosing a client happens on Clients or in the search bar. */
export function DebtVergeRail(p: DebtVergeRailProps) {
  const { user, signOut, canViewAs, viewAs, setViewAs, realDvRole } = useAuth();
  const { theme, toggle } = useTheme();
  const sp = useSoftphone();
  const [menu, setMenu] = useState(false);
  const ref = useRef<HTMLDivElement>(null);
  const name = user?.email?.split("@")[0] ?? "User";
  const dark = theme === "dark";

  useEffect(() => {
    const h = (e: MouseEvent) => { if (ref.current && !ref.current.contains(e.target as Node)) setMenu(false); };
    document.addEventListener("mousedown", h);
    return () => document.removeEventListener("mousedown", h);
  }, []);

  const onCall = !!sp.live && sp.live.stage !== "ended";
  const waiting = sp.pending.length + sp.unmatched.length;
  const dot = sp.phase === "ready" ? PRESENCE_DOT[sp.presence] ?? "bg-emerald-500" : "bg-slate-400";
  const current = viewAs ?? (realDvRole === "admin" ? "advisor" : realDvRole);

  return (
    <aside className="flex w-14 shrink-0 flex-col gap-3 border-r border-slate-200 bg-white px-2 py-3 dark:border-slate-700 dark:bg-slate-900 lg:w-56 lg:px-3" aria-label="Main menu">
      <div className="flex items-center gap-2 px-1">
        <div className="flex h-8 w-8 shrink-0 items-center justify-center rounded-lg bg-gradient-to-br from-emerald-600 to-teal-500 text-white shadow-sm"><Landmark className="h-4 w-4" /></div>
        <span className="hidden truncate text-base font-bold tracking-tight text-slate-900 dark:text-slate-100 lg:inline">{p.appName}</span>
        <span className="ml-auto"><AppSwitcher currentAppId="debtverge" dark={dark} /></span>
      </div>

      <button onClick={p.onNewCase} title="New case" aria-label="New case" className="flex items-center justify-center gap-2 rounded-lg bg-emerald-600 px-2.5 py-2 text-sm font-semibold text-white transition-colors hover:bg-emerald-700">
        <Plus className="h-4 w-4" /><span className="hidden lg:inline">New case</span>
      </button>

      <nav className="flex flex-col gap-0.5" aria-label="Sections">
        <Item active={p.active === "home"} icon={<LayoutDashboard className="h-[18px] w-[18px]" />} label="Today" onClick={p.onHome} />
        <Item active={p.active === "clients"} icon={<Users className="h-[18px] w-[18px]" />} label="Clients" onClick={() => p.onScreen("clients")} />
        <Item active={p.active === "payments"} icon={<Banknote className="h-[18px] w-[18px]" />} label="Payments" onClick={() => p.onScreen("payments")} />
        {p.showCompliance && <Item active={p.active === "compliance"} icon={<ClipboardCheck className="h-[18px] w-[18px]" />} label="Call compliance" onClick={() => p.onScreen("compliance")} />}
        {p.showTeam && <Item active={p.active === "team"} icon={<UsersRound className="h-[18px] w-[18px]" />} label="Team" onClick={p.onTeam} />}
      </nav>

      <div className="flex items-center justify-center gap-2 lg:justify-start lg:px-2.5">
        <span className="hidden text-xs font-medium text-slate-500 dark:text-slate-400 lg:inline">Inbox</span>
        <ChangeRequestsButton onOpenCase={p.onOpenCase} />
        <ReferralsButton onAccepted={async (id) => p.onReferralAccepted(id)} />
      </div>

      <div className="flex-1" />

      {sp.enabled && (
        <button onClick={() => sp.setOpen(true)} title="Open phone" aria-label="Open phone" className="flex items-center gap-2.5 rounded-lg border border-slate-200 px-2.5 py-2 text-sm text-slate-700 transition-colors hover:bg-slate-50 dark:border-slate-700 dark:text-slate-200 dark:hover:bg-slate-800">
          <span className="relative shrink-0"><Phone className="h-[18px] w-[18px]" /><span className={`absolute -right-0.5 -top-0.5 h-2 w-2 rounded-full ring-2 ring-white dark:ring-slate-900 ${dot}`} /></span>
          <span className="hidden truncate lg:inline">{onCall ? "On a call" : "Phone"}</span>
          {waiting > 0 && <span className="ml-auto hidden rounded-full bg-rose-600 px-1.5 text-[10px] font-bold text-white lg:inline">{waiting}</span>}
        </button>
      )}

      <div ref={ref} className="relative">
        {menu && (
          <div className="absolute bottom-full left-0 z-50 mb-2 w-64 rounded-xl border border-slate-200 bg-white p-2 shadow-xl dark:border-slate-700 dark:bg-slate-800">
            <div className="mb-1 rounded-lg bg-slate-50 px-3 py-2 dark:bg-slate-700/50">
              <p className="text-xs font-semibold text-slate-900 dark:text-slate-100">{name}</p>
              <p className="truncate text-[11px] text-slate-500 dark:text-slate-400">{user?.email ?? ""}</p>
            </div>
            {canViewAs && (
              <div className="mb-1 rounded-lg bg-amber-50 p-1.5 dark:bg-amber-500/10" title="Preview what each role sees. Your real permissions still apply in the database.">
                <p className="mb-1 px-1 text-[11px] font-semibold text-amber-800 dark:text-amber-300">View as</p>
                <div className="flex gap-1">
                  {([["advisor", "Advisor"], ["team_manager", "Manager"], ["operations_manager", "Ops"]] as const).map(([r, label]) => (
                    <button key={r} onClick={() => { setViewAs(r); p.onHome(); setMenu(false); }} aria-pressed={current === r}
                      className={`flex-1 rounded-md px-1.5 py-1 text-[11px] font-semibold transition-colors ${current === r ? "bg-amber-600 text-white" : "bg-white/70 text-amber-800 hover:bg-white dark:bg-slate-700 dark:text-amber-200"}`}>{label}</button>
                  ))}
                </div>
              </div>
            )}
            <button onClick={toggle} className="flex w-full items-center gap-2 rounded-lg px-3 py-2 text-xs font-medium text-slate-700 hover:bg-slate-100 dark:text-slate-200 dark:hover:bg-slate-700">
              {dark ? <Sun className="h-3.5 w-3.5" /> : <Moon className="h-3.5 w-3.5" />}{dark ? "Light mode" : "Dark mode"}
            </button>
            <button onClick={() => signOut()} className="flex w-full items-center gap-2 rounded-lg px-3 py-2 text-xs font-medium text-red-600 hover:bg-red-50 dark:hover:bg-red-900/20">
              <LogOut className="h-3.5 w-3.5" /> Sign out
            </button>
          </div>
        )}
        <button onClick={() => setMenu((o) => !o)} aria-expanded={menu} aria-label="Account menu" className="flex w-full items-center gap-2.5 rounded-lg p-1.5 text-left transition-colors hover:bg-slate-100 dark:hover:bg-slate-800">
          <span className="flex h-8 w-8 shrink-0 items-center justify-center rounded-full bg-gradient-to-br from-emerald-600 to-teal-500 text-xs font-bold text-white">{name.slice(0, 2).toUpperCase()}</span>
          <span className="hidden min-w-0 flex-1 lg:block">
            <span className="block truncate text-sm font-semibold text-slate-900 dark:text-slate-100">{name}</span>
            <span className="block truncate text-[11px] text-slate-500 dark:text-slate-400">{canViewAs && viewAs ? `Viewing as ${current}` : "Account"}</span>
          </span>
          <ChevronUp className="hidden h-4 w-4 shrink-0 text-slate-400 lg:block" />
        </button>
      </div>
    </aside>
  );
}
